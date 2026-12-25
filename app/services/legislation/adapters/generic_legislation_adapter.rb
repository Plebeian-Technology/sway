# frozen_string_literal: true

require "digest"
require "faraday"
require "json"
require "fileutils"
require "uri"
require "zlib"
require "nokogiri"

# @lat: [[legislation-pipeline#Upstream jurisdiction adapters]]
module Legislation
  module Adapters
    class GenericLegislationAdapter
      attr_reader :config, :engine, :retrieval, :parsing, :base_url, :endpoints, :metadata_mapping, :connection, :service

      DEFAULT_MATTER_TYPE = "Ordinance"
      PAGE_SIZE = 1000
      READER_NAME_PATTERN = /\b(\d+)(?:st|nd|rd|th)\s+reader\b/i
      FALLBACK_CLASSIFICATION_PREFERENCE = %i[bill_text undecided procedural ambiguous_bill_text testimony].freeze

      def initialize(config_or_locale = {}, connection: nil, service: nil)
        @config = extract_config(config_or_locale)
        raw_engine = @config[:engine].presence
        raw_retrieval = @config[:retrieval].presence || @config[:retrieval_strategy].presence
        raw_parsing = @config[:parsing].presence || @config[:parser_format].presence
        @engine = (raw_engine || raw_retrieval || :generic_rest).to_sym
        @retrieval = (raw_retrieval || @engine).to_sym
        @parsing = (raw_parsing || @engine).to_sym
        @base_url = @config[:base_url]
        @endpoints = (@config[:endpoints] || {}).deep_symbolize_keys
        @metadata_mapping = (@config[:metadata_mapping] || {}).deep_symbolize_keys
        @connection = connection
        @service = service
      end

      def legistar_client(sway_locale = nil)
        target_locale = sway_locale || (@service.respond_to?(:sway_locale) ? @service.sway_locale : nil)
        leg_rules = target_locale&.jurisdiction_rules&.legislation_rules
        client_name = (leg_rules&.[](:client) || leg_rules&.[]("client")).presence ||
          (leg_rules&.[](:jurisdiction) || leg_rules&.[]("jurisdiction")).presence ||
          leg_rules&.dig(:params, :client).presence ||
          leg_rules&.dig("params", "client").presence ||
          @config[:client].presence ||
          @config["client"].presence ||
          @config[:jurisdiction].presence ||
          @config["jurisdiction"].presence ||
          @config.dig(:params, :client).presence ||
          @config.dig("params", "client").presence
        raise ArgumentError, "No client configured for Legistar legislation adapter" if client_name.blank?

        @legistar_clients ||= {}
        @legistar_clients[client_name.to_s] ||= Legistar::Client.new(
          client: client_name.to_s,
          connection: @connection || default_connection
        )
      end

      def accepted_matter_types(sway_locale = nil)
        types = @config[:accepted_matter_types] || sway_locale&.jurisdiction_rules&.accepted_matter_types
        types.presence || [DEFAULT_MATTER_TYPE]
      end

      def detail_url_resolver
        @detail_url_resolver ||= begin
          client = @config[:docket_city_client]
          host = client ? DocketCity.gateway_host(client) : Legistar::DetailUrlResolver::DEFAULT_HOST
          Legistar::DetailUrlResolver.new(host: host)
        end
      end

      def resolve_detail_url(matter_id)
        return nil if matter_id.blank?

        detail_url_resolver.resolve(matter_id)
      rescue => e
        SwayLogging.warn("[GenericLegislationAdapter] detail URL resolution failed for matter #{matter_id}: #{e.class.name}: #{e.message.to_s[0, 200]}")
        nil
      end

      def map_status(raw_status)
        return nil unless raw_status.is_a?(String)
        return raw_status if Bill::STATUSES.include?(raw_status)

        case @parsing
        when :legistar
          # @lat: [[legistar-matter-status-mapping#Ingestion pipeline status boundary]]
          Legistar::StatusMapper.map(raw_status)
        else
          if @config[:status_mapping].is_a?(Hash)
            cleaned = raw_status.strip.downcase
            mapped = @config[:status_mapping][cleaned] || @config[:status_mapping][cleaned.to_sym]
            return mapped.to_s if mapped.present?
          end
          raw_status
        end
      end

      # @lat: [[import-bill-by-external-id#Legistar one-matter lookup]]
      def legistar_metadata_for(external_id, sway_locale:, allow_fallback: false, require_attachments: false)
        return nil unless @retrieval == :legistar

        segment = Legislation::Paths.external_id_segment(external_id)
        return nil if segment.nil?
        return docket_city_metadata(sway_locale, external_id: segment).first if Legislation::DocketCity.direct?(@config)

        rows = begin
          legistar_matters(sway_locale, filter: "MatterFile eq '#{segment}'", top: 1)
        rescue Legistar::Client::Error => e
          raise unless allow_fallback

          return docket_city_metadata(sway_locale, external_id: segment, error: e).first
        end

        matter = with_stored_file_numbers(rows.grep(::Hash), sway_locale, target_id: segment).first
        return nil if matter.nil?

        build_legistar_metadata(matter, sway_locale, cache_discovery: sway_locale.name == LegistarBillCache::LOCALE,
          require_attachments: require_attachments)
      end

      # @lat: [[legislation-fetch-time-budgets#Why repair_missing_metadata asks by name instead of re-running discovery]]
      def repair_missing_metadata(external_id, sway_locale, connection = nil, force: false)
        return false unless @retrieval == :legistar
        return false if Legislation::DocketCity.direct?(@config)

        metadata = legistar_metadata_for(external_id, sway_locale: sway_locale)
        return false if metadata.nil?

        external_id = metadata.fetch(:external_id)
        locale_name = sway_locale&.name
        dir = Legislation::Paths.bill_artifact_dir(external_id, sway_locale: locale_name)
        saved_pdf = Legislation::Paths.preferred_bill_pdf(external_id, sway_locale: locale_name)
        if saved_pdf
          saved_metadata = Legislation::Paths.read_bill_metadata(dir) || {}
          cache_key = saved_metadata[:pdf_cache_key] || LegistarBillCache.pdf_key(saved_metadata)
          metadata = metadata.except(:legistar_discovery, :public_legistar_pdf).merge(pdf_filename: saved_pdf.basename.to_s, pdf_url: saved_metadata[:pdf_url])
          metadata[:pdf_cache_key] = cache_key if cache_key
        end
        FileUtils.mkdir_p(dir)
        Legislation::AtomicWrite.write(dir.join("metadata.json")) { |tmp| File.write(tmp, JSON.pretty_generate(metadata)) }

        pdf_url = metadata[:pdf_url].to_s
        pdf_filename = metadata[:pdf_filename].presence || "#{external_id.downcase}.pdf"
        if !saved_pdf && pdf_url.present?
          conn = connection || @connection || default_connection
          download_pdf(dir, pdf_url, pdf_filename, connection: conn, cache_key: BillPdfCache.key(metadata, @retrieval),
            force: force, public_legistar_pdf: metadata[:public_legistar_pdf] == true)
        end

        !Legislation::BillMetadata.matter_id(external_id, sway_locale: locale_name).nil?
      rescue Faraday::Error, Legistar::Client::Error
        false
      end

      def build_metadata(matter, sway_locale = nil, _conn = nil)
        build_legistar_metadata(matter, sway_locale)
      end

      def fetch_all_matters(sway_locale = nil, conn = nil)
        fetch_all_legistar_matters(conn || @connection || default_connection, sway_locale)
      end

      def fetch_attachments(matter_id, sway_locale = nil)
        legistar_attachments(matter_id, sway_locale) || []
      end

      def select_primary_attachment(attachments, sway_locale = nil)
        pdfs = attachments.select { |a| pdf_attachment?(a) }
        return nil if pdfs.empty?

        candidates = []
        pdfs.each do |a|
          match = READER_NAME_PATTERN.match(a["MatterAttachmentName"].to_s)
          next unless match

          candidates << {
            attachment: a,
            reading: match[1].to_s.to_i,
            modified: a["MatterAttachmentLastModifiedUtc"].to_s
          }
        end
        best_candidate = candidates.max_by { |c| [c[:reading], c[:modified]] }
        return best_candidate[:attachment] if best_candidate

        best_non_testimony_pdf(pdfs, sway_locale)
      end

      def pdf_attachment?(attachment)
        Legislation::Paths.upstream_file_name(attachment["MatterAttachmentFileName"])
          .to_s.downcase.end_with?(".pdf")
      end

      def best_non_testimony_pdf(pdfs, sway_locale = nil)
        locale_name = if sway_locale.is_a?(String)
          sway_locale
        elsif sway_locale.respond_to?(:name)
          sway_locale.name
        end
        locale_name ||= (@service.respond_to?(:sway_locale_name) ? @service.send(:sway_locale_name) : nil)
        by_label = pdfs.group_by { |a| ::Testimony::NameRules.classify(a["MatterAttachmentName"].to_s, sway_locale: locale_name) }
        FALLBACK_CLASSIFICATION_PREFERENCE.each do |label|
          tier = by_label[label]
          return tier.max_by { |a| a["MatterAttachmentLastModifiedUtc"].to_s } if tier
        end
        pdfs.max_by { |a| a["MatterAttachmentLastModifiedUtc"].to_s }
      end

      def discover(sway_locale:, start_time: nil, budget_seconds: nil, run_bill: nil, service: nil)
        return [] if @retrieval != :legistar && budget_exceeded?(start_time, budget_seconds)
        return [] if @retrieval == :unavailable

        svc = service || @service
        conn = @connection || (svc.respond_to?(:conn, true) ? svc.send(:conn) : nil) || default_connection

        case @retrieval
        when :congress_dot_gov, :congress
          discover_congress_bills(conn, sway_locale, start_time: start_time, budget_seconds: budget_seconds, run_bill: run_bill)
        when :generic_rest
          discover_rest_bills(conn, sway_locale, start_time: start_time, budget_seconds: budget_seconds, run_bill: run_bill)
        when :legistar
          discover_legistar(conn, sway_locale, start_time: start_time, budget_seconds: budget_seconds, run_bill: run_bill, svc: svc)
        when :generic_html
          discover_html_bills(conn, sway_locale, start_time: start_time, budget_seconds: budget_seconds, run_bill: run_bill)
        else
          raise BillProcessingError, "fetch_bills: unsupported legislation retrieval #{@retrieval.inspect}"
        end
      end

      def backfill_bill(bill, ready: nil, undiscovered: nil, service: nil, force: false)
        return if Legislation::DocketCity.direct?(@config)

        svc = service || @service
        locale_name = bill.sway_locale&.name
        dir = Legislation::Paths.bill_artifact_dir(bill.external_id, sway_locale: locale_name)
        meta_file = Legislation::Paths.bill_metadata_file(bill.external_id, sway_locale: locale_name)

        if @retrieval == :legistar
          meta_file = Legislation::Paths.bill_metadata_file(bill.external_id, sway_locale: locale_name)
          if !meta_file.exist?
            undiscovered << [bill.external_id, locale_name] if undiscovered
            return
          end

          metadata = load_metadata(meta_file, bill, locale_name)
          if metadata.nil? || metadata[:source] == "docket_city"
            undiscovered << [bill.external_id, locale_name] if undiscovered
            return
          end

          matter_id = metadata[:matter_id] || Legislation::BillMetadata.matter_id(bill.external_id, sway_locale: locale_name)
          if matter_id.nil?
            undiscovered << [bill.external_id, locale_name] if undiscovered
            return
          end

          ready << [bill.external_id, locale_name, matter_id] if ready

          if metadata[:pdf_url].blank? && matter_id.present?
            attachments = fetch_attachments(matter_id, bill.sway_locale)
            primary = select_primary_attachment(attachments, bill.sway_locale)
            if primary
              metadata[:pdf_url] = primary["MatterAttachmentHyperlink"]
              metadata[:pdf_filename] = Legislation::Paths.upstream_file_name(primary["MatterAttachmentFileName"])
              metadata[:public_legistar_pdf] = Legistar::AttachmentUrl.public_pdf_attachment?(primary, tenant: Legistar::Client::DEFAULT_CLIENT)
              discovery = metadata[:legistar_discovery]
              discovery[:attachment] = LegistarBillCache.fingerprint(primary) if discovery.is_a?(Hash)
              Legislation::AtomicWrite.write(meta_file) { |tmp| File.write(tmp, JSON.pretty_generate(metadata)) }
            end
          end

          pdf_url = metadata[:pdf_url].to_s
          pdf_filename = metadata[:pdf_filename].presence || "#{bill.external_id.downcase}.pdf"
          conn = @connection || (svc.respond_to?(:conn, true) ? svc.send(:conn) : nil) || default_connection
          cache_key = BillPdfCache.key(metadata, @retrieval)
          download_pdf(dir, pdf_url, pdf_filename, connection: conn, cache_key: cache_key, force: force,
            public_legistar_pdf: metadata[:public_legistar_pdf] == true)
          return
        end

        metadata = load_metadata(meta_file, bill, locale_name)
        if (metadata.nil? || metadata[:pdf_url].blank?) && @retrieval == :generic_html
          base = require_base_url!
          session = determine_session(bill.sway_locale)
          if session.blank?
            undiscovered << [bill.external_id, locale_name] if undiscovered
            return nil
          end

          slug = bill.external_id.to_s.strip.downcase
          chamber = slug[0..1]
          pdf_filename = "#{slug}f.pdf"
          pdf_url = "#{base}/#{session}/bills/#{chamber}/#{pdf_filename}"
          matter_id = metadata&.[](:matter_id) || self.class.matter_id_for(bill.external_id)
          metadata = (metadata || {}).merge(
            external_id: bill.external_id,
            matter_id: matter_id,
            title: bill.title,
            pdf_url: pdf_url,
            pdf_filename: pdf_filename
          )
        end
        unless metadata.is_a?(Hash)
          undiscovered << [bill.external_id, locale_name] if undiscovered
          return nil
        end

        FileUtils.mkdir_p(dir)
        cache_key = BillPdfCache.key(metadata, @retrieval)
        if @retrieval == :generic_html && metadata[:pdf_cache_key] != cache_key
          metadata[:pdf_cache_key] = cache_key
          Legislation::AtomicWrite.write(meta_file) { |tmp| File.write(tmp, JSON.pretty_generate(metadata)) }
        elsif !meta_file.exist?
          Legislation::AtomicWrite.write(meta_file) { |tmp| File.write(tmp, JSON.pretty_generate(metadata)) }
        end

        conn = @connection || (svc.respond_to?(:conn, true) ? svc.send(:conn) : nil) || Sway::FaradayStack.plain
        pdf_url = metadata[:pdf_url].to_s
        pdf_filename = metadata[:pdf_filename].presence || "#{bill.external_id.downcase}.pdf"

        begin
          download_pdf(dir, pdf_url, pdf_filename, connection: conn, cache_key: cache_key, force: force)
        rescue BillProcessingError => e
          SwayLogging.warn(
            "fetch_bills.backfill_bill_processing_error",
            bill_external_id: bill.external_id,
            sway_locale: locale_name,
            error: "#{e.class.name}: #{e.message.to_s[0, 200]}"
          )
          Sentry.capture_exception(
            e,
            extra: {
              bill_external_id: bill.external_id,
              sway_locale: locale_name
            }
          )
        end

        sanitized_filename = Legislation::Paths.upstream_file_name(pdf_filename)
        pdf_path = sanitized_filename ? dir.join(sanitized_filename) : nil
        matter_id = metadata[:matter_id] || self.class.matter_id_for(bill.external_id)

        if @retrieval == :generic_html && cache_key
          pdf_path = Legislation::Paths.preferred_bill_pdf(bill.external_id, sway_locale: locale_name)
        end
        if pdf_path&.exist? && pdf_path.size > 0
          ready << [bill.external_id, locale_name, matter_id] if ready
        elsif undiscovered
          undiscovered << [bill.external_id, locale_name]
        end
      end

      # @lat: [[legislation-fetch-time-budgets#Verified reuse of bill PDFs#Sharing verified upstream PDFs]]
      def download_pdf(dir, pdf_url, pdf_filename, connection: nil, cache_key: nil, force: false, public_legistar_pdf: false)
        sanitized_name = Legislation::Paths.upstream_file_name(pdf_filename)
        return nil if sanitized_name.nil?

        FileUtils.mkdir_p(dir)
        path = dir.join(sanitized_name)
        conn = connection || @connection || Sway::FaradayStack.plain
        chosen_url = pdf_url
        bytes, status, provider, checked_at = fetch_pdf_candidate(conn, pdf_url, cache_key: cache_key, force: force,
          public_legistar_pdf: public_legistar_pdf)

        unless bytes
          match = dir.basename.to_s.match(/\A(\d+)-([a-zA-Z]+)-(\d+)\z/) ||
            sanitized_name.match(/\A(\d+)-([a-zA-Z]+)-(\d+)\.pdf\z/)
          if match
            congress = match[1].to_s.downcase
            type = match[2].to_s.downcase
            number = match[3].to_s.downcase
            external_id = "#{congress}-#{type}-#{number}"
            candidates = published_pdf_urls(conn, congress, type, number)
            candidates << self.class.introduced_pdf_url(congress, type, number)
            candidates.uniq.reject { |u| u == pdf_url }.each do |url|
              bytes, _, provider, checked_at = fetch_pdf_candidate(conn, url, cache_key: nil, force: force)
              next unless bytes

              chosen_url = url
              break
            end

            unless bytes
              reason = status ? "HTTP #{status} without usable PDF bytes" : "network request failed"
              raise BillProcessingError, "fetch_bills: no usable Congress PDF for #{external_id} (#{reason})"
            end
          end
        end

        return nil unless bytes

        congress_pdf = %i[congress_dot_gov congress].include?(@retrieval)
        receipt_key = cache_key if chosen_url == pdf_url && !congress_pdf
        receipt_key ||= Digest::SHA256.hexdigest(chosen_url) if provider && chosen_url
        stat = nil #: File::Stat?
        Legislation::AtomicWrite.write(path) do |tmp|
          tmp.binwrite(bytes)
          stat = tmp.lstat if receipt_key
        end
        if receipt_key && stat.is_a?(File::Stat)
          BillPdfCache.record(dir, receipt_key, bytes, stat, checked_at: checked_at, public_provider: provider)
        end

        update_metadata_pdf_url(dir, chosen_url) if chosen_url && chosen_url != pdf_url
        bytes.bytesize
      end

      def fetch_pdf_candidate(conn, url, cache_key:, force:, public_legistar_pdf: false)
        return [nil, nil, nil, Time.current.to_i] if url.nil?

        provider = public_pdf_provider(url) if @retrieval != :legistar || public_legistar_pdf
        key = (@retrieval == :legistar) ? cache_key : Digest::SHA256.hexdigest(url) if provider
        response = nil #: Faraday::Response?
        if provider && key
          checked_at = nil #: Integer?
          bytes = SharedBillAssets.fetch(
            kind: "pdf", key: (public_legistar_pdf ? "public/#{key}" : key), ttl: BillPdfCache::MAX_AGE.to_i, provider: provider,
            max_bytes: BillPdfCache::MAX_SHARED_PDF_BYTES,
            validate: ->(body) { BillPdfCache.shareable?(body) }, force: force,
            on_hit: ->(timestamp) { checked_at = timestamp }
          ) do
            response = request_pdf(conn, url)
            if response && pdf_response?(response) && public_pdf_provider(response.env.url.to_s) == provider && BillPdfCache.shareable?(response.body.to_s)
              response.body.to_s
            end
          end
          return [bytes, nil, provider, checked_at || Time.current.to_i] if bytes
        else
          response = request_pdf(conn, url)
        end

        local_bytes = response.body.to_s if response && pdf_response?(response)
        [local_bytes, response&.status, nil, Time.current.to_i]
      end

      def request_pdf(conn, url)
        if @retrieval == :legistar
          Legistar::AttachmentFetch.new(connection: conn).call(url)
        elsif url.present?
          conn.get(url)
        end
      rescue Faraday::Error, Legistar::AttachmentFetch::Rejected => e
        SwayLogging.warn("[GenericLegislationAdapter] refusing bill PDF download: #{e.message}")
        nil
      end

      def public_pdf_provider(url)
        if @retrieval == :legistar
          return "legistar" if Legistar::AttachmentUrl.public_pdf?(url, tenant: Legistar::Client::DEFAULT_CLIENT)

          return nil
        end

        uri = URI.parse(url)
        return unless uri.is_a?(URI::HTTPS) && uri.port == 443 && uri.userinfo.nil? && uri.fragment.nil?

        host = uri.host.to_s.downcase
        path = uri.path
        return unless path

        return unless uri.query.nil?

        case @retrieval
        when :generic_html
          host if host == "mgaleg.maryland.gov" && path.match?(%r{\A/[a-z0-9]+/bills/[a-z]{2}/[a-z0-9]+\.pdf\z}i)
        when :congress_dot_gov, :congress
          if host == "www.govinfo.gov" && path.match?(%r{\A/content/pkg/(BILLS-[a-z0-9]+)/pdf/\1\.pdf\z}i)
            host
          elsif host == "www.congress.gov" && path.match?(%r{\A/\d+/bills/[a-z0-9]+/BILLS-[a-z0-9]+\.pdf\z}i)
            host
          end
        end
      rescue URI::Error
        nil
      end
      private :fetch_pdf_candidate, :request_pdf, :public_pdf_provider

      def fresh_congress_fallback(dir, metadata)
        external_id = metadata[:external_id]
        parts = /\A(\d+)-(hr|s|[hs](?:j|con)?res)-(\d+)\z/.match(external_id)
        return unless parts

        congress, type, number = parts[1].to_s, parts[2].to_s, parts[3].to_s
        filename = "#{external_id}.pdf"
        return unless metadata[:pdf_filename] == filename && metadata[:pdf_url] == introduced_pdf_url(congress, type, number)

        saved = Paths.read_bill_metadata(dir)
        return unless saved && saved[:external_id] == external_id && saved[:pdf_filename] == filename

        url = saved[:pdf_url]
        return unless url.is_a?(String) && url != metadata[:pdf_url] && public_pdf_provider(url)

        path = URI.parse(url).path.to_s
        return unless path.match?(%r{/BILLS-#{congress}#{type}#{number}[a-z][a-z0-9]*\.pdf\z}i)
        return unless path.start_with?("/content/pkg/", "/#{congress}/bills/#{type}#{number}/")

        checked_at = BillPdfCache.verified_at(dir, filename, Digest::SHA256.hexdigest(url))
        [url, checked_at] if checked_at && BillPdfCache.fresh?(checked_at)
      end

      def pdf_response?(response)
        return false if response.nil?

        response.status.between?(200, 299) && response.body.to_s.start_with?(FetchBillsService::PDF_MAGIC_BYTES)
      end

      def update_metadata_pdf_url(dir, url)
        file = dir.join("metadata.json")
        return unless file.file?

        metadata = JSON.parse(file.read)
        raise BillProcessingError, "fetch_bills: Congress PDF metadata is not an object" unless metadata.is_a?(Hash)

        metadata["pdf_url"] = url
        Legislation::AtomicWrite.write(file) { |tmp| File.write(tmp, JSON.pretty_generate(metadata)) }
      rescue JSON::ParserError
        raise BillProcessingError, "fetch_bills: Congress PDF metadata is not valid JSON"
      end

      def published_pdf_urls(conn, congress, type, number)
        params = {format: "json"}
        secret_name = @config[:api_key_secret]
        if secret_name.present?
          key = EnvSecret.read(secret_name.to_s)
          params[:api_key] = key if key.present?
        end

        response = conn.get("bill/#{congress}/#{type}/#{number}/text", params)
        return [] unless response.status.between?(200, 299)

        data = JSON.parse(response.body)
        return [] unless data.is_a?(Hash) && data["textVersions"].is_a?(Array)

        data["textVersions"].flat_map do |version|
          next [] unless version.is_a?(Hash) && version["formats"].is_a?(Array)

          version["formats"].filter_map do |format|
            next unless format.is_a?(Hash) && format["type"] == "PDF"

            url = format["url"]
            url if url.is_a?(String) && url.present?
          end
        end.uniq
      rescue Faraday::Error, JSON::ParserError
        []
      end

      def self.matter_id_for(external_id)
        str = external_id.to_s.strip
        if str =~ /\A([A-Za-z]+)0*(\d+)\z/
          prefix = Regexp.last_match(1).to_s.upcase
          num = Regexp.last_match(2).to_i
          offset = (prefix == "HB") ? 100_000 : 200_000
          offset + num
        elsif str =~ /\A(\d+)-([a-zA-Z]+)-(\d+)\z/
          match = Regexp.last_match
          congress = match ? match[1].to_i : 0
          type_str = match ? match[2].to_s.downcase : ""
          type_code = if type_str == "hr"
            1
          else
            ((type_str == "s") ? 2 : 3)
          end
          num = match ? match[3].to_i : 0
          (congress * 1_000_000) + (type_code * 100_000) + num
        else
          (Zlib.crc32(str) % (2**30)) + 1
        end
      end

      def self.introduced_pdf_url(congress, type, number)
        normalized_type = type.to_s.downcase
        version = case normalized_type
        when "hr", "hjres", "hconres", "hres" then "ih"
        when "s", "sjres", "sconres", "sres" then "is"
        else
          raise BillProcessingError, "fetch_bills: unrecognized Congress bill type #{type.inspect}"
        end
        package = "BILLS-#{congress}#{normalized_type}#{number}#{version}"
        "https://www.govinfo.gov/content/pkg/#{package}/pdf/#{package}.pdf"
      end

      delegate :matter_id_for, :introduced_pdf_url, to: :class

      private

      def extract_config(input)
        return input.deep_symbolize_keys if input.is_a?(Hash)

        rules = if input.is_a?(SwayLocale)
          input.jurisdiction_rules
        elsif input.is_a?(SwayLocale::JurisdictionRules)
          input
        elsif input.respond_to?(:jurisdiction_rules)
          input.jurisdiction_rules
        elsif input.respond_to?(:legislation_rules)
          input
        end

        leg_rules = rules.try(:legislation_rules) if rules
        return leg_rules.deep_symbolize_keys if leg_rules.is_a?(Hash) && leg_rules.any?

        {}
      end

      def default_connection
        Sway::FaradayStack.plain(base_url: @base_url)
      end

      def budget_exceeded?(start_time, budget_seconds)
        return false if start_time.nil? || budget_seconds.nil?
        elapsed = Time.current.to_f - start_time.to_f
        elapsed >= budget_seconds.to_f
      end

      def discover_rest_bills(conn, sway_locale, start_time: nil, budget_seconds: nil, run_bill: nil)
        return [] if @base_url.blank?

        initial_endpoint = @endpoints[:bills] || "/bills"
        interpolated_path = interpolate_endpoint(initial_endpoint, sway_locale, run_bill)
        page_param = @config[:page_param] || :page
        offset_param = @config[:offset_param] || :offset
        max_pages = (@config[:max_pages] || 50).to_i

        results = []
        current_path = interpolated_path
        page = 1
        offset = 0

        loop do
          break if budget_exceeded?(start_time, budget_seconds)
          break if page > max_pages

          response =
            begin
              conn.get(current_path)
            rescue Faraday::Error => e
              raise BillProcessingError, "fetch_bills: network error: #{e.message.to_s[0, 500]}"
            end

          unless response.status.between?(200, 299)
            raise BillProcessingError, "fetch_bills: HTTP #{response.status}"
          end

          parsed = begin
            JSON.parse(response.body)
          rescue
            {}
          end

          raw_items = extract_raw_bill_items(parsed)
          break if raw_items.empty?

          page_results = process_bill_items(raw_items, sway_locale, run_bill)
          results.concat(page_results)

          break if run_bill && page_results.any?

          next_link = extract_next_link(parsed, response)
          if next_link.present?
            current_path = next_link
            page += 1
          elsif parsed.is_a?(Hash) && (parsed["pagination"].is_a?(Hash) || parsed[:pagination].is_a?(Hash))
            pag = parsed["pagination"] || parsed[:pagination]
            total = (pag["count"] || pag["total"] || pag[:count] || pag[:total]).to_i
            max_page = (pag["max_page"] || pag[:max_page]).to_i

            if max_page > 0
              break if page >= max_page
              page += 1
              current_path = update_query_param(interpolated_path, page_param, page)
            elsif total > 0
              offset += raw_items.size
              break if offset >= total
              page += 1
              current_path = update_query_param(interpolated_path, offset_param, offset)
            else
              break
            end
          elsif @config[:paginate] == true
            page += 1
            current_path = update_query_param(interpolated_path, page_param, page)
          else
            break
          end
        end

        Legislation::BillOrdering.sort_metadatas_newest_first(results)
      end

      def discover_legistar(conn, sway_locale, start_time: nil, budget_seconds: nil, run_bill: nil, svc: nil)
        target_id = if run_bill.respond_to?(:external_id)
          run_bill.external_id.to_s.strip
        elsif run_bill.respond_to?(:bill_external_id)
          run_bill.bill_external_id.to_s.strip
        elsif run_bill
          run_bill.to_s.strip
        end

        if Legislation::DocketCity.direct?(@config)
          return docket_city_metadata(sway_locale, external_id: target_id, start_time: start_time, budget_seconds: budget_seconds)
        end

        metadatas = begin
          bulk = target_id.nil?
          shared = bulk && SharedBillAssets.enabled?
          shared_observations = {} #: Hash[Integer, Integer]
          matters = fetch_all_legistar_matters(conn, sway_locale, shared: shared, shared_observations: shared_observations)
          matters = with_stored_file_numbers(matters, sway_locale, target_id: target_id)
          ordered = Legislation::BillOrdering.sort_legistar_matters_newest_first(matters)
          build_legistar_metadatas_within_budget(ordered, sway_locale, start_time, budget_seconds, bulk: bulk,
            shared: shared, shared_observations: shared_observations)
        rescue Legistar::Client::Error => e
          docket_city_metadata(sway_locale, error: e, external_id: target_id, start_time: start_time, budget_seconds: budget_seconds)
        end
        if svc.respond_to?(:scope_to_run_bill, true)
          svc.send(:scope_to_run_bill, metadatas)
        elsif target_id
          metadatas.select { |m| m[:external_id].to_s.casecmp?(target_id) }
        else
          metadatas
        end
      rescue Faraday::Error, Legistar::Client::Error => e
        raise BillProcessingError, "fetch_bills: #{e.class.name}: #{e.message.to_s[0, 500]}"
      end

      # @lat: [[fetch-bills-service-overview#Baltimore discovery during outages]]
      def docket_city_metadata(locale, error: nil, external_id: nil, start_time: nil, budget_seconds: nil)
        raise error if error && @config[:discovery_fallback] != "docket_city"
        if error.is_a?(Legistar::Client::HttpError)
          raise error unless [401, 403, 408, 429].include?(error.status) || error.status.between?(500, 599)
        end

        client = Legislation::DocketCity.new(
          jurisdiction: @config.fetch(:docket_city_jurisdiction),
          client: @config.fetch(:docket_city_client)
        )
        rows = client.matters do
          raise Legislation::DocketCity::Error, "discovery budget exhausted" if budget_exceeded?(start_time, budget_seconds)
        end
        year = Time.current.year
        selected = if external_id
          rows
        else
          rows.select { |row| row["MatterIntroDate"].to_s[0, 4].to_i.between?(year - 1, year) }
        end
        metadata = with_stored_file_numbers(selected, locale, target_id: external_id).filter_map do |matter|
          build_legistar_metadata(matter, locale, source: "docket_city")
        end
        return metadata unless error
        raise Legislation::DocketCity::Error, "no matching bills" if metadata.empty?

        SwayLogging.warn("fetch_bills.discovery_fallback", source: "docket_city", reason: error.message[0, 160],
          newest_introduction: rows.map { |row| row["MatterIntroDate"].to_s }.max, bills: metadata.length)
        metadata
      rescue Legislation::DocketCity::Error => e
        reason = "#{error.class.name}: #{error.message[0, 220]} / " if error
        raise BillProcessingError, "fetch_bills: #{reason}DocketCity: #{e.message[0, 180]}"
      end

      # @lat: [[fetch-bills-service-overview#Direct municipal discovery]]
      def with_stored_file_numbers(matters, locale, target_id: nil)
        matters = target_matters(matters, target_id) if target_id
        return matters if matters.empty? || !locale

        counts = matters.map { |row| row["MatterFile"].to_s.strip.upcase(:ascii) }.tally
        stored = Bill.unscoped.where(sway_locale: locale).where("UPPER(external_id) IN (?)", counts.keys)
          .pluck(:external_id).group_by { |id| id.upcase(:ascii) }
        matters.filter_map do |row|
          upstream = row["MatterFile"].to_s.strip
          normalized = upstream.upcase(:ascii)
          candidates = stored.fetch(normalized, [])
          preferred = target_id || upstream
          if candidates.include?(preferred)
            row.merge("MatterFile" => preferred)
          elsif counts.fetch(normalized) == 1 && candidates.size <= 1
            row.merge("MatterFile" => candidates.first || upstream)
          end
        end
      end

      def target_matters(matters, target_id)
        matches = matters.select { |row| row["MatterFile"].to_s.strip.casecmp?(target_id) }
        exact = matches.select { |row| row["MatterFile"].to_s.strip == target_id }
        selected = exact.empty? ? matches : exact
        selected.one? ? selected : []
      end

      def legistar_matters(sway_locale, shared: false, on_shared_hit: nil, **options)
        client = legistar_client(sway_locale)
        rows = shared ? client.matters(shared: true, on_shared_hit: on_shared_hit, **options) : client.get("Matters", **options)
        return rows if rows.is_a?(Array)

        raise Legistar::Client::ParseError, "Expected a Legistar Matters array"
      end

      def fetch_all_legistar_matters(conn, sway_locale, shared: false, shared_observations: {})
        years = [Time.current.year - 1, Time.current.year]
        min_year = years.min
        max_year = years.max + 1
        types = accepted_matter_types(sway_locale)
        type_filter = if types.length == 1
          "MatterTypeName eq '#{types.first}'"
        else
          "(" + types.map { |t| "MatterTypeName eq '#{t}'" }.join(" or ") + ")"
        end
        filter_str = "MatterIntroDate ge datetime'#{min_year}-01-01T00:00:00'" \
                     " and MatterIntroDate lt datetime'#{max_year}-01-01T00:00:00'" \
                     " and #{type_filter}"

        matters = []
        last_id = nil #: Integer?
        loop do
          page_filter = last_id ? "MatterId lt #{last_id} and #{filter_str}" : filter_str
          observed_at = nil #: Integer?
          page = legistar_matters(sway_locale, shared: shared, filter: page_filter, orderby: "MatterId desc", top: PAGE_SIZE,
            on_shared_hit: ->(timestamp) { observed_at = timestamp })
          break if page.empty?

          rows = page.select { |row| row.is_a?(Hash) }
          rows.each do |row|
            id = row["MatterId"]
            shared_observations[id] = observed_at if id.is_a?(Integer) && observed_at
          end
          matters.concat(rows)
          last_id_value = rows.last&.[]("MatterId")
          break unless last_id_value.is_a?(Integer) && last_id_value.positive?
          break if last_id && last_id_value >= last_id

          last_id = last_id_value
          break if page.size < PAGE_SIZE
        end
        matters
      end

      def build_legistar_metadatas_within_budget(matters, sway_locale, start_time, budget_seconds, bulk:, shared: false, shared_observations: {})
        budget_spent = false
        live_observed_at = Time.current.to_f
        baltimore = sway_locale&.name == Legislation::LegistarBillCache::LOCALE
        reconcile = baltimore && bulk
        oldest_replay = shared_observations.values.min
        recent_bills = if sway_locale && oldest_replay
          Bill.where(sway_locale: sway_locale).where("updated_at >= ?", Time.at(oldest_replay).utc).index_by(&:external_id)
        else
          {}
        end
        entries = matters.map.with_index do |matter, index|
          previous = LegistarBillCache.previous_metadata(matter, sway_locale: sway_locale.name) if sway_locale && (baltimore || shared)
          checked_at = LegistarBillCache.attachment_checked_at(matter, previous) if reconcile
          [matter, index, previous, checked_at]
        end
        entries.sort_by! { |_, index, _, checked_at| [checked_at || 0, index] } if reconcile

        results = Array.new(matters.length) #: Array[Hash[Symbol, untyped]?]
        entries.each_with_index do |(matter, index, previous, checked_at), processed|
          shared_observed_at = shared_observations[matter["MatterId"]]
          previous_observed_at = previous&.[](:legistar_matter_observed_at)
          observed_at = shared_observed_at || live_observed_at
          share_attachments = shared && (baltimore || previous.nil?)
          newer_observed_at = previous_observed_at if shared_observed_at && previous_observed_at.is_a?(Float) && previous_observed_at > shared_observed_at
          if shared_observed_at && sway_locale && (bill = recent_bills[matter["MatterFile"]]) && bill.updated_at.to_f > shared_observed_at &&
              replay_conflicts_with_bill?(matter, bill, newer_observed_at ? previous : nil)
            unless budget_exceeded?(start_time, budget_seconds)
              begin
                results[index] = legistar_metadata_for(bill.external_id, sway_locale: sway_locale, require_attachments: true)
              rescue Legistar::Client::Error => error
                SwayLogging.warn("fetch_bills.shared_matter_recheck_failed", external_id: bill.external_id, error: error.class.name)
              end
            end
            next
          end
          if newer_observed_at
            observed_at = newer_observed_at
            share_attachments = false
            changed = previous&.[](:legistar_matter_fingerprint) != LegistarBillCache.matter_fingerprint(matter)
            if changed
              results[index] = previous
              next
            end
          end
          if previous && Legislation::LegistarBillCache.reusable_attachments?(checked_at)
            if previous[:link].blank? && !budget_exceeded?(start_time, budget_seconds)
              link = resolve_detail_url(matter["MatterId"])
              previous = previous.merge(link: link) if link
            end
            results[index] = previous
            next
          end

          if budget_exceeded?(start_time, budget_seconds)
            unless budget_spent
              SwayLogging.warn(
                "[GenericLegislationAdapter] discovery budget of #{budget_seconds}s used up after " \
                "#{processed} of #{matters.length} matters; uncached matters are left for the next run"
              )
              budget_spent = true
            end
            next
          end

          results[index] = build_legistar_metadata(matter, sway_locale, cache_discovery: baltimore,
            share_attachments: share_attachments, previous: baltimore ? previous : nil, matter_observed_at: observed_at)
        end
        results.compact
      end

      def replay_conflicts_with_bill?(matter, bill, previous)
        title = previous ? previous[:title] : matter["MatterTitle"]
        status = previous ? previous[:status] : Legistar::StatusMapper.map(matter["MatterStatusName"])
        raw = previous ? previous[:introduction_date] : matter["MatterIntroDate"]
        introduced = FetchBillsService.coerce_introduction_date(bill.external_id, raw)
        title != bill.title || (status.present? && status != bill.status) ||
          (!introduced.nil? && Time.iso8601(introduced) != bill.introduced_date_time_utc)
      end

      def legistar_attachments(matter_id, sway_locale, matter_fingerprint: nil, &on_shared_hit)
        client = legistar_client(sway_locale)
        parsed = if matter_fingerprint
          client.matter_attachments(matter_id, matter_fingerprint: matter_fingerprint, on_shared_hit: on_shared_hit)
        else
          client.matter_attachments(matter_id)
        end
        return unless parsed.is_a?(Array)

        attachments = parsed.select { |raw| raw.is_a?(::Hash) }
        attachments if parsed.empty? || attachments.any?
      rescue Faraday::Error, Legistar::Client::Error => e
        SwayLogging.warn("[GenericLegislationAdapter] attachments fetch failed for matter #{matter_id}: #{e.class.name}: #{e.message.to_s[0, 200]}")
        nil
      end

      def build_legistar_metadata(matter, sway_locale, source: nil, cache_discovery: false, share_attachments: false, previous: nil, matter_observed_at: Time.current.to_f, require_attachments: false)
        matter_type = matter["MatterTypeName"].to_s
        types = accepted_matter_types(sway_locale)
        return nil if types.present? && !types.include?(matter_type)

        external_id_raw = matter["MatterFile"]
        matter_id_raw = matter["MatterId"]
        external_id = Legislation::Paths.external_id_segment(external_id_raw.to_s)
        return nil if external_id.nil?
        return nil unless matter_id_raw.is_a?(Integer)

        shared_checked_at = nil #: Integer?
        unless source
          fingerprint = LegistarBillCache.matter_fingerprint(matter) if share_attachments
          attachments = legistar_attachments(matter_id_raw, sway_locale, matter_fingerprint: fingerprint) do |checked_at|
            shared_checked_at = checked_at
          end
        end
        return nil if require_attachments && attachments.nil?

        primary = select_primary_attachment(attachments || [], sway_locale)

        pdf_url_raw = attachments ? primary&.[]("MatterAttachmentHyperlink") : previous&.[](:pdf_url)
        pdf_filename_raw = attachments ? primary&.[]("MatterAttachmentFileName") : previous&.[](:pdf_filename)
        pdf_url = pdf_url_raw.is_a?(String) ? pdf_url_raw : nil
        pdf_filename = Legislation::Paths.upstream_file_name(pdf_filename_raw)
        intro_date_raw = matter["MatterIntroDate"]
        status = Legistar::StatusMapper.map(matter["MatterStatusName"])
        link = resolve_detail_url(matter_id_raw) unless source
        previous_link = previous&.[](:link)
        link ||= previous_link if previous_link.is_a?(String) && previous_link.include?("/LegislationDetail.aspx?")

        metadata = {
          external_id: external_id,
          matter_id: matter_id_raw,
          title: matter["MatterTitle"].to_s,
          introduction_date: intro_date_raw,
          bill_number: external_id,
          matter_type: matter_type,
          pdf_url: pdf_url,
          pdf_filename: pdf_filename,
          status: status,
          link: link,
          **(source ? {source: source} : {})
        }
        passed_date = matter["DocketCityPassedDate"]
        metadata[:docket_city_passed_date] = passed_date if source == "docket_city" && passed_date.is_a?(String)
        unless source
          metadata[:legistar_matter_observed_at] = matter_observed_at.to_f
          metadata[:legistar_matter_fingerprint] = LegistarBillCache.matter_fingerprint(matter)
        end
        if primary
          metadata[:public_legistar_pdf] = Legistar::AttachmentUrl.public_pdf_attachment?(primary, tenant: Legistar::Client::DEFAULT_CLIENT)
        elsif attachments.nil? && previous&.[](:public_legistar_pdf) == true
          metadata[:public_legistar_pdf] = true
        end
        if cache_discovery && attachments
          discovery = Legislation::LegistarBillCache.discovery(matter, primary)
          discovery[:checked_at] = shared_checked_at if shared_checked_at
          metadata[:legistar_discovery] = discovery
        elsif attachments.nil? && previous&.[](:legistar_discovery)
          metadata[:legistar_discovery] = previous[:legistar_discovery]
        end
        metadata
      end

      def discover_html_bills(conn, sway_locale, start_time: nil, budget_seconds: nil, run_bill: nil)
        require_base_url!
        session = determine_session(sway_locale).to_s
        raise BillProcessingError, "No active session found for HTML legislation discovery" if session.blank?

        if run_bill
          discover_single_html_bill(conn, run_bill, session: session)
        else
          discover_all_html_bills(conn, session: session, start_time: start_time, budget_seconds: budget_seconds)
        end
      rescue Faraday::Error => e
        raise BillProcessingError, "fetch_bills: network error: #{e.message.to_s[0, 500]}"
      end

      def determine_session(locale)
        config_session = @config[:session] || @config["session"] || @config[:current_session] || @config["current_session"]
        return config_session.to_s if config_session.present?

        active_session = (locale&.current_legislative_session unless locale.is_a?(String))
        if active_session
          return active_session.upstream_name.to_s if active_session.respond_to?(:upstream_name) && active_session.upstream_name.present?
          return active_session.name.to_s if active_session.name.present?
        end

        nil
      end

      def discover_single_html_bill(conn, run_bill, session:)
        ext_id = if run_bill.respond_to?(:bill_external_id)
          run_bill.bill_external_id
        elsif run_bill.respond_to?(:external_id)
          run_bill.external_id
        else
          run_bill
        end.to_s.strip

        details_endpoint = @endpoints[:details] || "/mgawebsite/Legislation/Details/:external_id?ys=:session"
        url = details_endpoint.gsub(":external_id", ext_id.downcase).gsub(":session", session)
        response = conn.get(url)
        return [] unless response.status.between?(200, 299)

        doc = Nokogiri::HTML(response.body)
        meta = parse_html_details_page(doc, ext_id, session)
        meta ? [meta] : []
      end

      def discover_all_html_bills(conn, session:, start_time:, budget_seconds:)
        index_endpoint = @endpoints[:index] || "/mgawebsite/Legislation/Index?ys=:session"
        url = index_endpoint.gsub(":session", session)
        response = conn.get(url)
        return [] unless response.status.between?(200, 299)

        doc = Nokogiri::HTML(response.body)
        table = doc.at_css("table#billIndex")
        return [] if table.nil?

        metadatas = []
        table.css("tbody tr").reverse_each do |row|
          break if budget_exceeded?(start_time, budget_seconds)

          meta = parse_html_index_row(row, session)
          metadatas << meta if meta
        end
        Legislation::BillOrdering.sort_metadatas_newest_first(metadatas)
      end

      def parse_html_index_row(row, session)
        link = row.at_css("td:first-child a")
        return nil if link.nil?

        raw_id = link.text.strip
        return nil if raw_id.empty?

        ext_id = raw_id.upcase
        title_td = row.css("td")[1]
        title = title_td&.text&.strip.presence || "Legislation #{ext_id}"

        slug = ext_id.downcase
        chamber = slug[0..1]
        pdf_filename = "#{slug}f.pdf"
        base = require_base_url!
        pdf_url = "#{base}/#{session}/bills/#{chamber}/#{pdf_filename}"

        {
          external_id: ext_id,
          matter_id: self.class.matter_id_for(ext_id),
          title: title,
          introduction_date: "#{/^[0-9]{4}/.match?(session.to_s) ? session.to_s[0..3] : Time.current.year}-01-14",
          bill_number: format_bill_number(ext_id),
          matter_type: "Bill",
          pdf_url: pdf_url,
          pdf_filename: pdf_filename
        }
      end

      def parse_html_details_page(doc, ext_id, session)
        pdf_link = doc.at_css("a[href*='.pdf']")
        return nil if pdf_link.nil? && doc.at_css(".bill-title").nil?

        title_el = doc.at_css(".bill-title, h1, h2")
        title = title_el&.text&.strip.presence || "Legislation #{ext_id}"
        slug = ext_id.downcase
        chamber = slug[0..1]
        pdf_filename = "#{slug}f.pdf"
        base = require_base_url!
        pdf_url = if pdf_link
          raw_href = pdf_link["href"].to_s
          raw_href.start_with?("http") ? raw_href : URI.join(base, raw_href).to_s
        else
          "#{base}/#{session}/bills/#{chamber}/#{pdf_filename}"
        end

        {
          external_id: ext_id.upcase,
          matter_id: self.class.matter_id_for(ext_id),
          title: title,
          introduction_date: "#{/^[0-9]{4}/.match?(session.to_s) ? session.to_s[0..3] : Time.current.year}-01-14",
          bill_number: format_bill_number(ext_id),
          matter_type: "Bill",
          pdf_url: pdf_url,
          pdf_filename: pdf_filename
        }
      end

      def format_bill_number(external_id)
        if external_id =~ /\A([A-Za-z]+)0*(\d+)\z/
          "#{Regexp.last_match(1)} #{Regexp.last_match(2)}"
        else
          external_id
        end
      end

      def discover_congress_bills(conn, sway_locale, start_time: nil, budget_seconds: nil, run_bill: nil)
        if run_bill
          ext_id = if run_bill.respond_to?(:bill_external_id)
            run_bill.bill_external_id
          elsif run_bill.respond_to?(:external_id)
            run_bill.external_id
          else
            run_bill
          end.to_s
          match = ext_id.match(/\A(\d+)-([a-zA-Z]+)-(\d+)\z/)
          return [] unless match

          congress = Regexp.last_match(1).to_s
          type = Regexp.last_match(2).to_s.downcase
          number = Regexp.last_match(3).to_s

          detail = fetch_congress_bill_detail(conn, congress, type, number)
          meta = normalize_congress_bill_data(detail, congress: congress, type: type, number: number)
          meta ? [meta] : []
        else
          congress_num = current_congress(sway_locale)
          response = conn.get(
            "bill/#{congress_num}",
            api_params.merge(limit: 250, sort: "introducedDate desc")
          )
          unless response.status.between?(200, 299)
            raise StageError, "fetch_bills: Congress.gov HTTP #{response.status}"
          end

          data = JSON.parse(response.body)
          bills = Legislation::BillOrdering.sort_congress_entries_newest_first(data["bills"] || [])
          metadatas = []
          transport_failure = nil #: Faraday::Error?
          detail_arrived = false

          bills.each do |b|
            break if budget_exceeded?(start_time, budget_seconds)
            next unless b.is_a?(Hash) && b["congress"] && b["type"] && b["number"]

            # @lat: [[legislation-pipeline#The legislation pipeline#Congress API paths and discovery failures]]
            begin
              detail = fetch_congress_bill_detail(conn, b["congress"].to_s, b["type"].to_s.downcase, b["number"].to_s)
            rescue ProviderGate::Deferred => e
              transport_failure ||= e
              break
            rescue Faraday::TimeoutError, Faraday::ConnectionFailed => e
              transport_failure = e
              SwayLogging.warn(
                "fetch_bills.congress_detail_transport_error",
                external_id: "#{b["congress"]}-#{b["type"].to_s.downcase}-#{b["number"]}",
                error_class: e.class.name,
                sway_locale: sway_locale.name
              )
              next
            end
            detail_arrived = true
            text_versions = detail.is_a?(Hash) ? detail["textVersions"] : nil
            unless text_versions.is_a?(Hash) && text_versions["count"].to_i.positive?
              SwayLogging.info(
                "fetch_bills.congress_skip_unpublished_text",
                external_id: "#{b["congress"]}-#{b["type"].to_s.downcase}-#{b["number"]}",
                sway_locale: sway_locale.name
              )
              next
            end

            meta = normalize_congress_bill_data(b.merge(detail))
            metadatas << meta if meta
          end
          raise transport_failure if transport_failure && !detail_arrived
          Legislation::BillOrdering.sort_metadatas_newest_first(metadatas)
        end
      end

      def fetch_congress_bill_detail(conn, congress, type, number)
        response = conn.get("bill/#{congress}/#{type}/#{number}", api_params)
        if response.status == 404 || response.status == 400
          raise BillNotFoundError, "fetch_bills: Congress.gov HTTP #{response.status}"
        end
        unless response.status.between?(200, 299)
          raise BillProcessingError, "fetch_bills: Congress.gov HTTP #{response.status}"
        end
        data = JSON.parse(response.body)
        data["bill"] || data
      end

      def current_congress(sway_locale)
        locale = sway_locale || raise(BillProcessingError, "fetch_bills: Congress locale is missing")
        ((TermWindow.cycle_start_year(locale, Date.current) - 1789) / 2) + 1
      end

      def api_params
        params = {format: "json"}
        secret_name = @config[:api_key_secret]
        if secret_name.present?
          key = EnvSecret.read(secret_name.to_s)
          params[:api_key] = key if key.present?
        end
        params
      end

      def normalize_congress_bill_data(b, congress: nil, type: nil, number: nil)
        congress ||= b["congress"]&.to_s
        type ||= b["type"]&.to_s&.downcase
        number ||= b["number"]&.to_s
        return nil if congress.nil? || type.nil? || number.nil?

        external_id = "#{congress}-#{type}-#{number}"
        sponsor_id = b.dig("sponsors", 0, "bioguideId").to_s.presence
        unless sponsor_id
          raise BillProcessingError, "fetch_bills: Congress bill #{external_id} has no published sponsor identifier"
        end
        chamber = b["originChamber"].to_s.downcase.presence
        unless %w[house senate].include?(chamber)
          raise BillProcessingError, "fetch_bills: Congress bill #{external_id} has no recognized origin chamber"
        end
        title = b["title"].to_s.presence || "Congress Bill #{external_id}"
        intro_date = b["introducedDate"] || b.dig("latestAction", "actionDate")

        pdf_filename = "#{external_id}.pdf"
        pdf_url = self.class.introduced_pdf_url(congress, type, number)

        {
          external_id: external_id,
          matter_id: self.class.matter_id_for(external_id),
          title: title,
          introduction_date: intro_date,
          bill_number: "#{type.upcase} #{number}",
          matter_type: "Bill",
          legislator_external_id: sponsor_id,
          chamber: chamber,
          pdf_url: pdf_url,
          pdf_filename: pdf_filename
        }
      end

      def load_metadata(meta_file, bill, locale_name)
        if meta_file.exist?
          begin
            parsed = JSON.parse(meta_file.read, symbolize_names: true)
            parsed.is_a?(Hash) ? parsed : nil
          rescue JSON::ParserError
            nil
          end
        else
          matter_id = Legislation::BillMetadata.matter_id(bill.external_id, sway_locale: locale_name) ||
            self.class.matter_id_for(bill.external_id)
          meta = {
            external_id: bill.external_id,
            matter_id: matter_id,
            title: bill.title.to_s,
            introduction_date: bill.introduced_date_time_utc&.iso8601,
            bill_number: bill.external_id,
            matter_type: "Bill",
            legislator_external_id: bill.sponsor&.external_id,
            chamber: bill.chamber,
            pdf_url: nil,
            pdf_filename: "#{bill.external_id.downcase}.pdf"
          }
          if (m = bill.external_id.match(/\A(\d+)-([a-zA-Z]+)-(\d+)\z/))
            meta[:pdf_url] = self.class.introduced_pdf_url(m[1].to_s, m[2].to_s, m[3].to_s)
          end
          meta
        end
      end

      def extract_field(record, path_expr)
        return nil if record.nil? || path_expr.blank?

        clean = path_expr.to_s.sub(/\A\$\.?/, "")
        tokens = clean.scan(/[^.\[\]]+|\[\d+\]/).map do |tok|
          if tok =~ /\A\[(\d+)\]\z/
            Regexp.last_match(1).to_i
          else
            tok
          end
        end

        val = record
        tokens.each do |tok|
          if tok.is_a?(Integer)
            return nil unless val.is_a?(Array)
            val = val[tok]
          elsif val.is_a?(Hash)
            val = val[tok] || val[tok.to_sym]
          else
            return nil
          end
        end
        val
      end

      def interpolate_endpoint(template, sway_locale, run_bill = nil)
        path = template.to_s.dup
        ext_id = (run_bill.respond_to?(:external_id) ? run_bill.external_id : run_bill).to_s.strip
        year = (@config[:year] || Date.current.year).to_s
        session = (@config[:session] || @config[:current_session] || year).to_s
        chamber = (@config[:chamber] || "both").to_s
        locale_name = sway_locale&.name.to_s
        locale_slug = (sway_locale.respond_to?(:slug) ? sway_locale.slug : nil).to_s.presence || locale_name
        jurisdiction = (sway_locale&.region_code || locale_name).to_s

        replacements = {
          ":external_id" => ext_id,
          ":year" => year,
          ":session" => session,
          ":chamber" => chamber,
          ":locale" => locale_slug,
          ":jurisdiction" => jurisdiction
        }
        @config.each do |k, v|
          replacements[":#{k}"] = v.to_s if v.is_a?(String) || v.is_a?(Numeric)
        end

        replacements.each do |token, val|
          path.gsub!(token, val)
        end
        path
      end

      def extract_raw_bill_items(parsed)
        return [] if parsed.blank?

        if parsed.is_a?(Array)
          parsed
        elsif parsed.is_a?(Hash)
          list = parsed["bills"] || parsed[:bills] ||
            parsed["results"] || parsed[:results] ||
            parsed["data"] || parsed[:data] ||
            parsed["items"] || parsed[:items]
          if list.is_a?(Array)
            list
          elsif single_bill_item?(parsed)
            [parsed]
          else
            []
          end
        else
          []
        end
      end

      def single_bill_item?(hash)
        return false unless hash.is_a?(Hash)

        (hash["external_id"] || hash[:external_id] ||
         hash["number"] || hash[:number] ||
         hash["bill_number"] || hash[:bill_number] ||
         hash["title"] || hash[:title] ||
         extract_field(hash, @metadata_mapping[:external_id])).present?
      end

      def process_bill_items(raw_items, sway_locale, run_bill = nil)
        results = []
        raw_items.each do |item|
          next unless item.is_a?(Hash)

          ext_id = extract_field(item, @metadata_mapping[:external_id] || "number") ||
            item["external_id"] || item[:external_id] ||
            item["number"] || item[:number]
          next if ext_id.blank?

          if run_bill
            target_id = run_bill.respond_to?(:external_id) ? run_bill.external_id : run_bill.to_s
            next unless ext_id.to_s.casecmp?(target_id.to_s)
          end

          title = extract_field(item, @metadata_mapping[:title] || "title") || item["title"] || item[:title] || ""
          chamber = extract_field(item, @metadata_mapping[:chamber] || "chamber") || item["chamber"] || item[:chamber]
          intro_date = extract_field(item, @metadata_mapping[:introduction_date] || "introduction_date") ||
            item["introduction_date"] || item[:introduction_date]
          matter_id = (extract_field(item, @metadata_mapping[:matter_id]) || self.class.matter_id_for(ext_id)).to_i

          results << {
            external_id: ext_id.to_s,
            matter_id: matter_id,
            title: title.to_s,
            introduction_date: intro_date,
            bill_number: ext_id.to_s,
            matter_type: extract_field(item, @metadata_mapping[:matter_type]) || "Bill",
            pdf_url: extract_field(item, @metadata_mapping[:pdf_url]),
            pdf_filename: extract_field(item, @metadata_mapping[:pdf_filename]),
            chamber: chamber&.to_s,
            status: (raw_st = extract_field(item, @metadata_mapping[:status])&.to_s).present? ? map_status(raw_st) : nil,
            link: extract_field(item, @metadata_mapping[:link])&.to_s
          }
        end
        results
      end

      def extract_next_link(parsed, response)
        if parsed.is_a?(Hash)
          next_url = parsed["next"] || parsed[:next] ||
            parsed.dig("pagination", "next") || parsed.dig(:pagination, :next)
          return next_url.to_s if next_url.present?
        end

        link_header = response.headers["link"] || response.headers["Link"]
        if link_header.present? && link_header =~ /<([^>]+)>;\s*rel="?next"?/i
          return Regexp.last_match(1)
        end

        nil
      end

      def update_query_param(path, key, value)
        uri = URI.parse(path)
        query_params = URI.decode_www_form(uri.query || "")
        query_params.reject! { |(k, _)| k == key.to_s }
        query_params << [key.to_s, value.to_s]
        uri.query = URI.encode_www_form(query_params)
        uri.to_s
      rescue URI::InvalidURIError
        sep = path.include?("?") ? "&" : "?"
        "#{path}#{sep}#{key}=#{value}"
      end

      def require_base_url!
        @base_url.presence || raise(BillProcessingError, "fetch_bills: base_url is required for legislation engine #{@retrieval.to_sym.inspect}")
      end
    end
  end
end

GenericLegislationAdapter = Legislation::Adapters::GenericLegislationAdapter
