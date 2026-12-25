# frozen_string_literal: true

require "faraday"
require "fileutils"
require "json"
require "tempfile"

# @lat: [[bill-external-id-validation#Bill external ID validation]]
# @lat: [[legislation-path-root-resolution#Where the root comes from]]
class FetchBillsService
  PAGE_SIZE = 1000
  PDF_MAGIC_BYTES = "%PDF".b
  READER_NAME_PATTERN = Legislation::Adapters::GenericLegislationAdapter::READER_NAME_PATTERN

  # @lat: [[legislation-fetch-time-budgets#The two unbounded loops]]
  DISCOVERY_BUDGET_SECONDS = 15 * 60
  private_constant :DISCOVERY_BUDGET_SECONDS

  DOWNLOAD_BUDGET_SECONDS = 30 * 60
  private_constant :DOWNLOAD_BUDGET_SECONDS

  # @lat: [[import-bill-by-external-id#Import one bill without a pipeline run]]
  def self.import_bill(external_id:, sway_locale:, faraday_conn: nil, exchange: nil, revision: nil)
    if exchange && revision
      number = external_id.to_s.strip
      return nil unless Legislation::Paths.external_id_segment(number)

      covered = exchange.covered_bill(sway_locale, number, revision)
      return covered if covered
    end

    new(sway_locale: sway_locale, faraday_conn: faraday_conn).import_bill(external_id)
  end

  # @lat: [[fetch-bills-introduction-date-coercion#Coercing Legistar's MatterIntroDate]]
  def self.coerce_introduction_date(external_id, raw)
    case raw
    when nil
      nil
    when String
      begin
        Time.zone.parse(raw)&.iso8601 || warn_intro_date(external_id, raw, "unparseable string")
      rescue ArgumentError => e
        warn_intro_date(external_id, raw, "unparseable string: #{e.message[0, 80]}")
      end
    when Integer
      begin
        Time.zone.at(raw).iso8601
      rescue RangeError, ArgumentError => e
        warn_intro_date(external_id, raw, "out-of-range epoch: #{e.message.to_s[0, 80]}")
      end
    else
      warn_intro_date(external_id, raw, "unexpected type #{raw.class}")
      nil
    end
  end

  def self.warn_intro_date(external_id, raw, reason)
    SwayLogging.warn(
      "[FetchBillsService] introduction_date for bill " \
        "#{external_id} dropped (#{reason}): #{raw.inspect[0, 80]}"
    )
    nil
  end
  private_class_method :warn_intro_date

  # @lat: [[fetch-bills-service-overview#Why bill_run: stays on the constructor even though this stage never uses it]]
  def initialize(run: nil, sway_locale: nil, bill_run: nil, mode: :discover, faraday_conn: nil, detail_url_resolver: nil)
    @run = run
    @sway_locale = sway_locale
    @bill_run = bill_run
    @mode = mode
    @conn = faraday_conn
    @detail_url_resolver = detail_url_resolver
  end

  def import_bill(external_id)
    sway_locale = resolve_sway_locale
    requested_id = external_id.to_s.strip
    return nil if Legislation::Paths.external_id_segment(requested_id).nil?

    adapter = adapter_for(sway_locale)
    metadatas = if legistar_retrieval?(sway_locale, adapter)
      looked_up = adapter.legistar_metadata_for(requested_id, sway_locale: sway_locale, allow_fallback: true)
      looked_up ? [looked_up] : []
    else
      adapter.discover(sway_locale: sway_locale, run_bill: requested_id)
    end
    matched = metadatas.find { |m| m[:external_id].to_s.casecmp?(requested_id) } #: untyped
    return nil unless matched

    metadata = matched #: metadata
    ingestion = LegislationIngestionService.new(run: @run)
    upsert_metadata_bill(ingestion, metadata, sway_locale)
  rescue BillNotFoundError
    nil
  rescue Legistar::Client::Error => e
    raise BillProcessingError, "fetch_bills: #{e.class.name}: #{e.message.to_s[0, 500]}"
  end

  # @lat: [[fetch-bills-service-overview#Why call writes database rows as part of what looks like a file-fetch stage]]
  # @lat: [[bill-artifact-write-ordering#Bill artifact write ordering]]
  def call
    case @mode
    when :discover
      call_discover
    when :repair_metadata
      bill = @run&.bill
      locale = resolve_sway_locale
      unless bill && adapter_for(locale).repair_missing_metadata(bill.external_id, locale, force: true)
        raise EmptyStageError, "fetch_bills: could not verify the official matter ID for pending hearings"
      end
      nil
    when :backfill_missing
      call_backfill_missing
    else
      raise StageError, "FetchBillsService: unknown mode #{@mode.inspect}"
    end
  end

  # @lat: [[fetch-bills-seed-from-disk#Why the disk sweep is scoped to this service's own jurisdiction]]
  def seed_from_disk(include_locale_bills: false)
    disk_metadatas = scope_to_run_bill(read_disk_metadatas)
    sway_locale = resolve_sway_locale
    unless include_locale_bills
      return 0 if disk_metadatas.empty?

      seed_ar_rows(disk_metadatas, sway_locale)
      return disk_metadatas.length
    end

    seed_disk_and_locale_bills(disk_metadatas, sway_locale)
  end

  private

  def adapter_for(locale = nil)
    target = resolve_target_locale(locale)
    rules = target&.jurisdiction_rules
    leg_rules = rules&.legislation_rules
    Legislation::Adapters::GenericLegislationAdapter.new(
      leg_rules || rules || {},
      connection: conn,
      service: self
    )
  end

  def call_discover
    sway_locale = resolve_sway_locale
    adapter = adapter_for(sway_locale)
    metadatas = adapter.discover(
      sway_locale: sway_locale,
      start_time: Time.current.to_f,
      budget_seconds: DISCOVERY_BUDGET_SECONDS,
      run_bill: @run&.bill,
      service: self
    ) #: untyped
    # @lat: [[legislation-pipeline#Empty discovery is a stage failure]]
    if metadatas.empty?
      raise EmptyStageError, "fetch_bills: no bills were discovered for #{sway_locale.name}"
    end
    # @lat: [[legislation-pipeline#The legislation pipeline#Newest bills are fetched first]]
    metadatas = Legislation::BillOrdering.sort_metadatas_newest_first(
      metadatas,
      prefer_matter_id: legistar_retrieval?(sway_locale, adapter)
    )
    # @lat: [[legislation-pipeline#Upstream jurisdiction adapters]]
    seed_ar_rows(metadatas, sway_locale)
    persist_within_budget(metadatas)
    metadatas
  rescue Faraday::Error, BillProcessingError => e
    if e.is_a?(Faraday::Error) || e.message.include?("transport error") || e.message.include?("network error") || e.message.include?("Faraday::")
      # @lat: [[legislation-pipeline#Upstream jurisdiction adapters]]
      raise BillProcessingError, "fetch_bills network error: #{e.message.to_s[0, 500]}"
    else
      raise e
    end
  end

  # @lat: [[legislation-pipeline#Upstream jurisdiction adapters]]
  def call_backfill_missing
    run = @run #: LegislationPipelineRun
    run_locale_id = run.effective_sway_locale&.id || run.sway_locale_id || run.bill&.sway_locale_id
    repair_hearing_metadata = repair_hearing_metadata?(run)
    ready = [] #: Array[[String, String?, Integer | String]]
    undiscovered = [] #: Array[[String, String?]]

    stage = running_fetch_stage
    total = run.pipeline_run_bills.count
    processed = 0
    advance = lambda do
      processed += 1
      record_fetch_progress(stage, processed, total)
    end

    run.each_pipeline_run_bill do |bill_run|
      pending_repairs = undiscovered.size
      bill = Legislation::PipelineBillLookup.find(bill_run.bill_external_id, sway_locale_id: run_locale_id)
      check_backfill_bill(run, bill, repair_hearing_metadata, ready, undiscovered) if bill
      advance.call if pending_repairs == undiscovered.size
    end

    unrepaired = undiscovered.reject do |external_id, locale_name|
      locale = resolve_target_locale(locale_name)
      repaired = adapter_for(locale).repair_missing_metadata(external_id, locale, force: run.bill_id.present?)
      advance.call
      repaired
    end
    refuse_when_nothing_was_produced(ready, undiscovered, unrepaired)
    nil
  rescue Faraday::Error, BillProcessingError => e
    if e.is_a?(Faraday::Error) || e.message.include?("transport error") || e.message.include?("network error") || e.message.include?("Faraday::")
      raise BillProcessingError, "fetch_bills (backfill) network error: #{e.message.to_s[0, 500]}"
    else
      raise e
    end
  rescue SystemCallError, IOError => e
    # @lat: [[fetch-bills-backfill-missing-mode#Why the write-failure rescue is kept apart from the network rescue]]
    raise BillProcessingError,
      "fetch_bills (backfill) write failed: #{e.class.name.demodulize}: #{e.message.to_s[0, 300]}"
  rescue Legislation::Paths::UnsafeExternalIdError => e
    SwayLogging.warn("[FetchBillsService] backfill skipped unusable external_id: #{e.message}")
  end

  def check_backfill_bill(run, bill, repair_hearing_metadata, ready, undiscovered)
    pdf_present = Pipeline::ArtifactPresence.present?("fetch-bills", bill: bill)
    if repair_hearing_metadata && Legislation::BillMetadata.matter_id(bill.external_id, sway_locale: bill.sway_locale&.name).nil? &&
        (run.stages.include?("fetch-hearings") || !Pipeline::ArtifactPresence.present?("fetch-hearings", bill: bill))
      if pdf_present
        adapter_for(bill.sway_locale).repair_missing_metadata(bill.external_id, bill.sway_locale, force: run.bill_id.present?)
      else
        undiscovered << [bill.external_id, bill.sway_locale&.name]
      end
    elsif !pdf_present
      adapter_for(bill.sway_locale).backfill_bill(bill, ready: ready, undiscovered: undiscovered, service: self, force: run.bill_id.present?)
    end
  end

  # @lat: [[legislation-fetch-time-budgets#Why repair_missing_metadata asks by name instead of re-running discovery]]
  def repair_hearing_metadata?(run)
    return false unless Sway::Settings.legislation.legistar_enabled

    rules = run.effective_sway_locale&.declared_jurisdiction_rules
    rules&.legislation_rules&.dig(:docket_city_jurisdiction).present? &&
      rules&.hearings_retrieval == "legistar" &&
      Pipeline::StageDeps.transitive_closure(run.stages.map(&:to_s)).include?("fetch-hearings")
  end

  # @lat: [[legislation-pipeline#Runs, resume and restart#A stage that produced nothing is not a success]]
  def refuse_when_nothing_was_produced(ready, undiscovered, unrepaired)
    return nil if unrepaired.empty?

    if ready.any? || unrepaired.length < undiscovered.length
      msg = "[FetchBillsService] no bill text for #{bill_id_list(unrepaired)}; those bills end the " \
        "run with no PDF and later stages skip them"
      SwayLogging.warn(msg)
      return nil
    end

    raise EmptyStageError,
      "fetch_bills (backfill): could not acquire bill text for #{bill_id_list(unrepaired)} by name, " \
      "so this run has no bill text to work from."
  end

  # @lat: [[fetch-bills-backfill-missing-mode#Why bill_id_list caps its output]]
  def bill_id_list(pairs, limit: 5)
    names = pairs.first(limit).map { |external_id, _locale_name| external_id }
    names << "and #{pairs.length - limit} more" if pairs.length > limit
    names.join(", ")
  end

  def conn
    @conn ||= default_faraday_conn
  end

  def resolve_target_locale(target_locale = nil)
    if target_locale.is_a?(String)
      SwayLocale.resolve_by_computed_name(target_locale) || resolve_sway_locale
    elsif target_locale.is_a?(SwayLocale) || target_locale.respond_to?(:jurisdiction_rules)
      target_locale
    else
      resolve_sway_locale
    end
  end

  # @lat: [[fetch-bills-service-overview#Why single-bill runs filter the fetched matter list down to one]]
  def scope_to_run_bill(metadatas)
    run = @run #: LegislationPipelineRun
    target = run.bill&.external_id.to_s.strip
    return metadatas if target.empty?

    metadatas.select { |m| m[:external_id].to_s == target }
  end

  # @lat: [[fetch-bills-seed-from-disk#Why the disk sweep is scoped to this service's own jurisdiction]]
  def read_disk_metadatas
    sway_locale = resolve_sway_locale
    paths = Pathname.glob(
      artifact_root.join(sway_locale.name, "*", "metadata.json").to_s
    )
    adapter = nil #: Legislation::Adapters::GenericLegislationAdapter?
    rows = paths.filter_map do |path|
      raw = JSON.parse(path.read)
      next unless raw.is_a?(Hash)

      # @lat: [[bill-external-id-validation#Validation at discovery and disk intake]]
      external_id = Legislation::Paths.external_id_segment(raw["external_id"].to_s)
      matter_id = raw["matter_id"]
      if external_id.nil?
        SwayLogging.warn(
          "[FetchBillsService] skipping metadata.json at #{path}: unusable external_id " \
          "#{raw["external_id"].to_s[0, 120].inspect}"
        )
        next
      end
      next unless matter_id.is_a?(Integer)

      adapter ||= adapter_for(sway_locale)
      # @type var adapter: Legislation::Adapters::GenericLegislationAdapter
      intro = raw["introduction_date"]
      raw_status = raw["status"]
      status = adapter.map_status(raw_status)
      raw_link = raw["link"]
      link = if raw_link.is_a?(String) && !raw_link.include?("LegislationSearch.aspx")
        raw_link.presence
      end
      metadata = {
        external_id: external_id,
        matter_id: matter_id,
        title: raw["title"].to_s,
        introduction_date: intro.is_a?(String) ? intro : nil,
        bill_number: raw["bill_number"].to_s,
        matter_type: raw["matter_type"].to_s,
        pdf_url: raw["pdf_url"].is_a?(String) ? raw["pdf_url"] : nil,
        pdf_filename: raw["pdf_filename"].is_a?(String) ? raw["pdf_filename"] : nil,
        status: status,
        legislator_external_id: raw["legislator_external_id"].is_a?(String) ? raw["legislator_external_id"] : nil,
        chamber: raw["chamber"].is_a?(String) ? raw["chamber"] : nil,
        link: link
      } #: metadata
      if raw["source"] == "docket_city"
        metadata[:source] = "docket_city"
        passed_date = raw["docket_city_passed_date"]
        metadata[:docket_city_passed_date] = passed_date if passed_date.is_a?(String)
      end
      metadata
    rescue JSON::ParserError => e
      SwayLogging.warn("[FetchBillsService] skipping unparseable metadata.json at #{path}: #{e.message}")
      next
    rescue SystemCallError, IOError => e
      # @lat: [[fetch-bills-seed-from-disk#Why read_disk_metadatas copies each field across by hand]]
      SwayLogging.warn(
        "[FetchBillsService] skipping unreadable metadata.json at #{path}: #{e.class.name}: #{e.message}"
      )
      next
    end
    return [] if rows.empty?

    Legislation::BillOrdering.sort_metadatas_newest_first(
      rows,
      prefer_matter_id: legistar_retrieval?(sway_locale, adapter)
    )
  end

  # @lat: [[legislation-fetch-time-budgets#The two unbounded loops]]
  def persist_within_budget(metadatas)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + DOWNLOAD_BUDGET_SECONDS
    budget_spent = false

    # @lat: [[legislation-fetch-time-budgets#Fetch progress during persistence]]
    stage = running_fetch_stage
    download_order(metadatas).each_with_index do |(metadata, checked_at), index|
      if !budget_spent && Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
        budget_spent = true
        SwayLogging.warn(
          "[FetchBillsService] download budget of #{DOWNLOAD_BUDGET_SECONDS}s used up after " \
          "#{index} of #{metadatas.length} bills; the rest keep their metadata.json and can be " \
          "backfilled"
        )
      end

      # @lat: [[legislation-fetch-time-budgets#Why the download loop keeps writing metadata.json after its budget is spent]]
      persist(metadata, download: !budget_spent, pdf_checked_at: checked_at)
      record_fetch_progress(stage, index + 1, metadatas.size)
    end
  end

  def running_fetch_stage
    @run&.pipeline_run_stages&.find_by(stage_name: "fetch_bills", status: "running")
  end

  def record_fetch_progress(stage, processed, total)
    return unless stage

    PipelineRunStage.where(id: stage.id, status: "running").update_all([
      "output_summary = json_set(coalesce(output_summary, '{}'), '$.fetch_progress', json_object('processed', ?, 'total', ?))",
      processed, total
    ])
  rescue ActiveRecord::ActiveRecordError => e
    SwayLogging.warn("pipeline.fetch_progress_write_failed", error: e.class.name)
  end

  # @lat: [[legislation-fetch-time-budgets#Maryland bill PDF download order]]
  def download_order(metadatas)
    adapter = adapter_for(resolve_sway_locale)
    return metadatas.map { |metadata| [metadata, nil] } unless adapter.respond_to?(:retrieval) && adapter.retrieval == :generic_html

    entries = metadatas.map do |metadata|
      segment = Legislation::Paths.external_id_segment(metadata[:external_id])
      filename = Legislation::Paths.upstream_file_name(metadata[:pdf_filename])
      checked_at = if segment && filename
        dir = Legislation::Paths.bill_artifact_dir(segment, sway_locale: sway_locale_name)
        key = Legislation::BillPdfCache.key(metadata, :generic_html)
        Legislation::BillPdfCache.verified_at(dir, filename, key)
      end
      [metadata, checked_at]
    end #: Array[[metadata, Integer?]]
    entries.each_with_index.sort_by { |(_, checked_at), index| [checked_at || 0, index] }.map(&:first)
  end

  def select_primary_attachment(attachments, locale: nil)
    target = locale || sway_locale_name
    adapter_for(target).select_primary_attachment(attachments, target)
  end

  def build_metadata(matter, locale: nil)
    target = locale || sway_locale_name
    adapter_for(target).build_metadata(matter, resolve_target_locale(target), conn)
  end

  def fetch_all_matters(locale: nil)
    target = locale || sway_locale_name
    adapter_for(target).fetch_all_matters(resolve_target_locale(target), conn)
  end

  # @lat: [[legislation-path-root-resolution#Where the root comes from]]
  def artifact_root
    Legislation::Paths.bills_raw
  end

  # @lat: [[bill-external-id-validation#Validating external bill identifiers]]
  # @lat: [[bill-artifact-write-ordering#Persist protects the guarantee at the write itself]]
  def persist(metadata, download: true, pdf_checked_at: nil)
    segment = Legislation::Paths.external_id_segment(metadata[:external_id])
    if segment.nil?
      SwayLogging.warn(
        "[FetchBillsService] persist skipped for bill: unusable external_id #{metadata[:external_id].inspect} " \
        "(not a safe path segment)"
      )
      return nil
    end

    dir = Legislation::Paths.bill_artifact_dir(segment, sway_locale: sway_locale_name)
    FileUtils.mkdir_p(dir)
    if metadata[:source] == "docket_city"
      return publish_fallback_metadata(dir, metadata)
    end

    persist_artifacts(dir, metadata, download: download, checked_at: pdf_checked_at)
  rescue BillProcessingError => e
    SwayLogging.warn(
      "fetch_bills.persist_bill_processing_error",
      run_id: @run&.id,
      bill_external_id: metadata[:external_id],
      sway_locale: sway_locale_name,
      backfillable: true,
      note: "bill is backfillable; remaining bills continue",
      error: "#{e.class.name}: #{e.message.to_s[0, 200]}"
    )
    Sentry.capture_exception(
      e,
      extra: {
        run_id: @run&.id,
        bill_external_id: metadata[:external_id],
        sway_locale: sway_locale_name
      }
    )
    nil
  rescue Faraday::Error, SystemCallError, IOError, Legislation::Paths::UnsafeExternalIdError => e
    SwayLogging.warn(
      "[FetchBillsService] persist failed for bill #{metadata[:external_id]} " \
        "(backfillable — AR row is seeded; re-run fetch_bills or let " \
        "mode: :backfill_missing pick it up): #{e.class.name}: #{e.message.to_s[0, 200]}"
    )
    nil
  end

  # @lat: [[fetch-bills-service-overview#Baltimore discovery during outages]]
  def publish_fallback_metadata(dir, metadata)
    Tempfile.create("metadata", dir.to_s) do |file|
      file.write(JSON.pretty_generate(metadata))
      file.close
      File.link(file.path, dir.join("metadata.json"))
    rescue Errno::EEXIST
      nil
    end
  end

  # @lat: [[legislation-fetch-time-budgets#Verified reuse of bill PDFs]]
  def persist_artifacts(dir, metadata, download:, checked_at:)
    adapter = adapter_for(resolve_sway_locale)
    retrieval = adapter.respond_to?(:retrieval) ? adapter.retrieval : :legistar
    explicit_bill = @run&.bill_id.present?
    congress = %i[congress_dot_gov congress].include?(retrieval)
    if congress && !explicit_bill && (fallback = adapter.fresh_congress_fallback(dir, metadata))
      url, checked_at = fallback
      metadata = metadata.merge(pdf_url: url)
    end
    cache_key = Legislation::BillPdfCache.key(metadata, retrieval)
    published = (retrieval == :generic_html) ? metadata.merge(pdf_cache_key: cache_key) : metadata
    Legislation::AtomicWrite.write(dir.join("metadata.json")) { |tmp| tmp.write(JSON.pretty_generate(published)) }

    pdf_url = metadata[:pdf_url]
    filename = Legislation::Paths.upstream_file_name(metadata[:pdf_filename])
    return unless pdf_url.is_a?(String) && pdf_url.present? && filename

    force_refresh = explicit_bill && (congress ||
      (retrieval == :legistar && sway_locale_name == Legislation::LegistarBillCache::LOCALE))
    checked_at ||= Legislation::BillPdfCache.verified_at(dir, filename, cache_key) unless force_refresh
    if !force_refresh && Legislation::BillPdfCache.fresh?(checked_at)
      host = (retrieval == :legistar) ? "legistar" : URI.parse(pdf_url).host
      Legislation::Traffic.cache_hit(host) if host
      return
    end

    if download
      adapter.download_pdf(dir, pdf_url, filename, connection: conn, cache_key: cache_key, force: explicit_bill,
        public_legistar_pdf: metadata[:public_legistar_pdf] == true)
    else
      host = URI.parse(pdf_url).host
      Legislation::Traffic.defer_download(host) if host
    end
  rescue URI::Error
    nil
  end

  def default_faraday_conn
    sway_locale = resolve_sway_locale
    rules = begin
      sway_locale&.jurisdiction_rules
    rescue
      nil
    end
    leg_rules = rules&.legislation_rules

    if rules.nil? || leg_rules.nil?
      locale_name = sway_locale&.name || "nil"
      raise StageError, "fetch_bills: connection rules lack a valid retrieval strategy or base_url for #{locale_name}"
    end

    base_url = leg_rules&.dig(:base_url) || leg_rules&.dig("base_url")
    retrieval = leg_rules&.dig(:retrieval) || leg_rules&.dig("retrieval") ||
      leg_rules&.dig(:retrieval_strategy) || leg_rules&.dig("retrieval_strategy") ||
      leg_rules&.dig(:engine) || leg_rules&.dig("engine")

    if retrieval.to_s.in?(%w[congress_dot_gov congress])
      Sway::FaradayStack.congress_gov
    elsif retrieval.to_s == "legistar"
      Sway::FaradayStack.legistar
    elsif base_url.present?
      Sway::FaradayStack.build(legislation: true, base_url: base_url)
    else
      locale_name = sway_locale&.name || "nil"
      raise StageError, "fetch_bills: connection rules lack a valid retrieval strategy or base_url for #{locale_name}"
    end
  end

  # @lat: [[legislation-pipeline#How a stage resolves its SwayLocale]]
  def resolve_sway_locale
    @sway_locale ||= @run&.effective_sway_locale || resolve_default_sway_locale
  end

  # @lat: [[legislation-pipeline#How a stage resolves its SwayLocale]]
  def resolve_default_sway_locale
    sway_locale = SwayLocale.resolve_by_computed_name(LegislationIngestionService::DEFAULT_LOCALE_NAME)
    sway_locale || raise(StageError, "fetch_bills: no default SwayLocale found")
  end

  # @lat: [[legislation-pipeline#How a stage resolves its SwayLocale]]
  def sway_locale_name
    @sway_locale_name ||= resolve_sway_locale.name
  end

  # @lat: [[bill-session-archiving#Bill session archiving#Ingestion and pending work]]
  def seed_ar_rows(metadatas, sway_locale)
    ingestion = LegislationIngestionService.new(run: @run)
    ::ActiveRecord::Base.transaction do
      metadatas.each_with_index do |metadata, idx|
        bill = upsert_metadata_bill(ingestion, metadata, sway_locale)
        next unless bill

        create_pipeline_run_bill(metadata[:external_id].to_s, idx)
      end
    end
  end

  def seed_disk_and_locale_bills(disk_metadatas, sway_locale)
    ingestion = LegislationIngestionService.new(run: @run)
    unified_by_external_id = {} #: Hash[String, metadata | Bill]

    ::ActiveRecord::Base.transaction do
      disk_metadatas.each do |metadata|
        bill = upsert_metadata_bill(ingestion, metadata, sway_locale)
        next unless bill

        unified_by_external_id[bill.external_id] = metadata
      end

      live_bills_for_run(sway_locale).find_each do |bill|
        next if unified_by_external_id.key?(bill.external_id)

        unified_by_external_id[bill.external_id] = bill
      end

      if unified_by_external_id.empty?
        0
      else
        ordered_items = Legislation::BillOrdering.sort_metadatas_newest_first(
          unified_by_external_id.values,
          prefer_matter_id: legistar_retrieval?(sway_locale)
        )
        ordered_items.each_with_index do |item, idx|
          external_id = item.is_a?(Bill) ? item.external_id : item[:external_id].to_s
          create_pipeline_run_bill(external_id, idx)
        end
        ordered_items.length
      end
    end
  end

  def upsert_metadata_bill(ingestion, metadata, sway_locale)
    if Legislation::Paths.external_id_segment(metadata[:external_id]).nil?
      SwayLogging.warn(
        "[FetchBillsService] skipping bill seed: unusable external_id #{metadata[:external_id].inspect}"
      )
      return nil
    end

    bill_payload = bill_data_from_metadata(metadata, sway_locale)
    bill_payload["source"] = "docket_city" if metadata[:source] == "docket_city"
    ingestion.upsert_bill_payload(bill_payload)
  end

  def create_pipeline_run_bill(external_id, sort_order)
    # @lat: [[legislation-pipeline#Runs, resume and restart#One walk decides the per-bill order]]
    PipelineRunBill.find_or_create_by!(
      legislation_pipeline_run: @run,
      bill_external_id: external_id
    ) do |prb|
      prb.sort_order = sort_order
      prb.status = "pending"
    end
  end

  def live_bills_for_run(sway_locale)
    scope = Bill.where(sway_locale: sway_locale)
    run = @run #: LegislationPipelineRun
    target = run.bill&.external_id.to_s.strip
    target.empty? ? scope : scope.where(external_id: target)
  end

  def legistar_retrieval?(sway_locale, adapter = nil)
    return adapter.retrieval == :legistar if adapter&.respond_to?(:retrieval)
    return false if sway_locale.nil?

    rules = if sway_locale.respond_to?(:declared_jurisdiction_rules)
      sway_locale.declared_jurisdiction_rules
    else
      sway_locale.jurisdiction_rules
    end
    return false if rules.nil?

    leg_rules = rules.legislation_rules
    Legislation::Adapters::GenericLegislationAdapter.new(leg_rules || rules || {}).retrieval == :legistar
  rescue SwayLocale::JurisdictionRules::Undeclared
    false
  end

  # @lat: [[legislation-ingestion#Published sponsor metadata]]
  def bill_data_from_metadata(metadata, sway_locale)
    {
      "external_id" => metadata[:external_id].to_s,
      "title" => metadata[:title].to_s,
      "introduced_date_time_utc" =>
        self.class.coerce_introduction_date(metadata[:external_id], metadata[:introduction_date]),
      "sway_locale_external_id" => sway_locale.name,
      "legislator_external_id" => metadata[:legislator_external_id].presence,
      "chamber" => metadata[:chamber].presence,
      "status" => metadata[:status].presence,
      "link" => metadata[:link].presence
    }
  end
end
