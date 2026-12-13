# frozen_string_literal: true

require "rails_helper"

module MunicipalResumeSpecHelpers
  def resume_hearings(stages:, auto:)
    parent = create(:legislation_pipeline_run, bill: bill, sway_locale: locale,
      stages: stages, download_missing_assets: auto, status: "failed")
    %w[fetch_bills fetch_hearings].each do |stage|
      create(:pipeline_run_stage, legislation_pipeline_run: parent, stage_name: stage, status: "succeeded")
    end
    create(:pipeline_run_bill, legislation_pipeline_run: parent, bill_external_id: bill.external_id,
      stage_results: {"fetch_hearings" => {"status" => "deferred", "reason" => "docket_city_incomplete"}})
    resumed = LegislationPipelineRunService.new.resume(parent, skip_enqueue: true)
    RunLegislationPipelineJob.perform_now(resumed.id, origin: "resume")
    resumed.reload
  end
end

RSpec.describe "Municipal source selection" do
  it "defaults to direct catalogs and hearing evidence for each declared municipality" do
    with_env("LEGISTAR_ENABLED" => nil) do
      with_app_config(:legislation) do
        expect(Sway::Settings.legislation.legistar_enabled).to be(false)
        {"annapolis" => "annapolismd", "baltimore" => "baltimore"}.each do |city, client|
          rules = SwayLocale::JurisdictionRulesRegistry.fetch("#{city}-maryland-united_states")
          [rules.legislation_rules, rules.hearings_rules].each do |config|
            expect(config).to include(docket_city_jurisdiction: "md/#{city}", docket_city_client: client)
            expect(Legislation::DocketCity.direct?(config || {})).to be(true)
          end
        end
        expect(Legislation::DocketCity.direct?({retrieval: "congress_dot_gov"})).to be(false)
      end
    end
  end

  it "finishes a municipal run with meeting evidence and a visible testimony gap" do
    locale = create(:sway_locale, :baltimore)
    bill = create(:bill, sway_locale: locale, external_id: "26-0231")
    run = create(:legislation_pipeline_run, bill: bill, sway_locale: locale,
      stages: %w[fetch-bills fetch-hearings clean-testimony], download_missing_assets: true)
    row = {file_no: bill.external_id, title: "Proposed ordinance", type: "Ordinance",
           status: "In Committee", intro_date: Date.current.iso8601, slug: "26-0231",
           source_url: "https://baltimore.legistar.com/Gateway.aspx?M=L&ID=1223"}
    stub_request(:get, "https://www.docketcity.com/api/v1/jurisdictions/md/baltimore/legislation?limit=200&page=1")
      .to_return(body: {results: [row]}.to_json)
    stub_request(:get, "https://www.docketcity.com/md/baltimore/legislation/26-0231").to_return(body: <<~HTML)
      <main><div class="mono">26-0231</div><h2>Where it was heard</h2>
        <a class="row" href="/md/baltimore/meeting/321">
          <span class="row-title">Council &amp;  <strong>Budget</strong> #{"x" * 150}</span><span class="row-meta"><span>Dec 1, 2026</span></span>
        </a>
        <a class="row" href="/md/baltimore/meeting/123">
          <span class="row-title">Committee</span><span class="row-meta"><span>Nov 9, 2026</span></span>
        </a>
      </main>
    HTML
    Dir.mktmpdir do |root|
      with_app_config(:legislation, legistar_enabled: false, legislation_root: root) do
        RunLegislationPipelineJob.perform_now(run.id)
        expect(run.reload.status).to eq("partial")
        expect(run.error_message).to include("found 2 meetings", "2026-12-01", "Council & Budget", "Testimony could not be refreshed")
        expect(run.error_message).not_to include("<strong>", "x" * 120)
        expect(run.pipeline_run_bills.sole.error_message).to eq(run.error_message)
        path = Legislation::Paths.hearings_file(bill.external_id, sway_locale: locale.name)
        expect(JSON.parse(path.dirname.join("docket_city", path.basename).read).fetch("events").first)
          .to include("EventBodyName" => "Council &  Budget #{"x" * 150}")
        expect(Legislation::Traffic.rows(run).pluck(:provider).uniq).to eq(["docket_city"])
      end
    end
  end

  it "counts only bills with recorded meetings in the current bulk run" do
    locale = create(:sway_locale, :baltimore)
    run = create(:legislation_pipeline_run, sway_locale: locale, stages: %w[fetch-hearings])
    file_numbers = %w[26-0231 26-0232 26-0233]
    rows = file_numbers.map.with_index do |file_number, index|
      create(:bill, sway_locale: locale, external_id: file_number)
      create(:pipeline_run_bill, legislation_pipeline_run: run, bill_external_id: file_number, sort_order: index)
      {file_no: file_number, title: "Proposed ordinance", type: "Ordinance", status: "In Committee",
       intro_date: Date.current.iso8601, slug: file_number,
       source_url: "https://baltimore.legistar.com/Gateway.aspx?M=L&ID=#{1223 + index}"}
    end
    stub_request(:get, "https://www.docketcity.com/api/v1/jurisdictions/md/baltimore/legislation?limit=200&page=1")
      .to_return(body: {results: rows}.to_json)
    stub_request(:get, "https://www.docketcity.com/md/baltimore/legislation/26-0231").to_return(body: <<~HTML)
      <main><div class="mono">26-0231</div>
        <a class="row" href="/md/baltimore/meeting/321">
          <span class="row-title">Council</span><span class="row-meta"><span>Dec 1, 2026</span></span>
        </a>
      </main>
    HTML
    stub_request(:get, "https://www.docketcity.com/md/baltimore/legislation/26-0232")
      .to_return(body: '<main><div class="mono">26-0232</div></main>')
    stub_request(:get, "https://www.docketcity.com/md/baltimore/legislation/26-0233").to_return(status: 503)

    Dir.mktmpdir do |root|
      with_app_config(:legislation, legistar_enabled: false, legislation_root: root) do
        stale_paths = file_numbers.drop(1).map do |file_number|
          path = Legislation::Paths.docket_city_hearings_file(file_number, sway_locale: locale.name)
          path.dirname.mkpath
          path.write({events: [{"EventDate" => "2026-11-09", "EventBodyName" => "Prior meeting"}]}.to_json)
          path
        end
        RunLegislationPipelineJob.perform_now(run.id)

        expect(run.reload.status).to eq("partial")
        expect(run.error_message).to include("1 of 3 bills", "Testimony could not be refreshed")
        bill_messages = run.pipeline_run_bills.pluck(:bill_external_id, :error_message).to_h
        expect(bill_messages.fetch("26-0231")).to include("found 1 meeting", "2026-12-01", "Council")
        expect(bill_messages.values_at("26-0232", "26-0233")).to all(include("No DocketCity meetings were recorded"))
        stale_paths.each { |path| expect(path.read).to include("Prior meeting") }
      end
    end
  end

  it "reports a partial single-bill run when DocketCity has no PDF or saved text" do
    locale = create(:sway_locale, :baltimore)
    bill = create(:bill, sway_locale: locale, external_id: "26-0231", extracted_text: nil)
    run = LegislationPipelineRunService.new(bill: bill, stages: %w[extract-text]).call(skip_enqueue: true)
    allow(MupdfExtractor).to receive(:preflight!)
    expect(MupdfExtractor).not_to receive(:new)

    Dir.mktmpdir do |root|
      with_app_config(:legislation, legistar_enabled: false, legislation_root: root) do
        RunLegislationPipelineJob.perform_now(run.id)
      end
    end

    expect(run.reload.status).to eq("partial")
    expect(run.error_message).to include("DocketCity", "PDF", "text")
    expect(run.pipeline_run_bills.sole.stage_results.fetch("extract_text")).to include(
      "status" => "skipped", "error" => "no_pdf_uploaded"
    )
  end

  describe "resuming a missing DocketCity PDF" do
    # @type self: MunicipalResumeSpecContext
    let(:locale) { create(:sway_locale, :baltimore) }
    let(:bill) { create(:bill, sway_locale: locale, external_id: "26-0231", extracted_text: nil) }
    let(:resume_run) do
      parent = create(:legislation_pipeline_run, bill: bill, sway_locale: locale, status: "failed",
        stages: %w[fetch-bills extract-text parse-sections generate-diffs fetch-hearings], download_missing_assets: false)
      %w[fetch_bills extract_text parse_sections generate_diffs].each do |stage|
        create(:pipeline_run_stage, legislation_pipeline_run: parent, stage_name: stage, status: "succeeded")
      end
      skipped = {"status" => "skipped", "error" => "no_pdf_uploaded"}
      create(:pipeline_run_bill, legislation_pipeline_run: parent, bill_external_id: bill.external_id, stage_results: {
        "extract_text" => skipped.merge("reason" => "docket_city_no_pdf"),
        "parse_sections" => skipped, "generate_diffs" => skipped
      })
      LegislationPipelineRunService.new.resume(parent, skip_enqueue: true)
    end

    before do
      allow(MupdfExtractor).to receive(:preflight!)
      allow(FetchHearingsService).to receive(:new).and_return(instance_double(FetchHearingsService, call: nil))
    end

    it "still reports the missing text after the other failure clears" do
      Dir.mktmpdir do |root|
        with_app_config(:legislation, legistar_enabled: false, legislation_root: root) do
          RunLegislationPipelineJob.perform_now(resume_run.id, origin: "resume")
        end
      end
      expect(resume_run.reload.status).to eq("partial")
      expect(resume_run.error_message).to include("missing bill text")
    end

    it "backfills by exact number after restoration and keeps an unresolved gap visible" do
      Dir.mktmpdir do |root|
        with_app_config(:legislation, legistar_enabled: true, legislation_root: root) do
          lookup = stub_request(:get, "https://webapi.legistar.com/v1/baltimore/Matters")
            .with(query: {"$filter" => "MatterFile eq '26-0231'", "$top" => "1"})
            .to_return(body: [{MatterId: 501, MatterFile: "26-0231", MatterTypeName: "Ordinance"}].to_json)
          stub_request(:get, "https://webapi.legistar.com/v1/baltimore/Matters/501/Attachments").to_return(body: "[]")
          stub_request(:head, "https://baltimore.legistar.com/Gateway.aspx?M=L&ID=501").to_return(status: 404)
          RunLegislationPipelineJob.perform_now(resume_run.id, origin: "resume")
          expect(lookup).to have_been_requested.once
        end
      end
      expect(resume_run.reload.status).to eq("partial")
      expect(resume_run.error_message).to include("missing bill text")
    end

    it "extracts an uploaded PDF and runs the dependent stages" do
      Dir.mktmpdir do |root|
        with_app_config(:legislation, legistar_enabled: false, legislation_root: root) do
          dir = Legislation::Paths.bill_artifact_dir(bill.external_id, sway_locale: locale.name)
          dir.mkpath
          dir.join("upload.pdf").write("%PDF-upload")
          allow(MupdfExtractor).to receive(:new).and_return(instance_double(MupdfExtractor, call: "Uploaded text"))
          allow(ParseSectionsService).to receive(:new).and_return(instance_double(ParseSectionsService, call: nil))
          allow(GenerateDiffsService).to receive(:new).and_return(instance_double(GenerateDiffsService, call: nil))
          RunLegislationPipelineJob.perform_now(resume_run.id, origin: "resume")
        end
      end
      expect(bill.reload.extracted_text).to eq("Uploaded text")
      expect(resume_run.reload.status).to eq("succeeded")
      expect(resume_run.pipeline_run_bills.sole.stage_results.keys).to include("parse_sections", "generate_diffs")
    end
  end

  describe "resuming a single bill after restoring Legistar" do
    # @type self: MunicipalResumeSpecContext
    include MunicipalResumeSpecHelpers

    let(:locale) { create(:sway_locale, :baltimore) }
    let(:bill) { create(:bill, sway_locale: locale, external_id: "24-0001a") }
    let(:metadata_path) { Legislation::Paths.bill_metadata_file(bill.external_id, sway_locale: locale.name) }

    around do |example|
      Dir.mktmpdir do |root|
        with_app_config(:legislation, legistar_enabled: true, legislation_root: root) { example.run }
      end
    end

    before do
      metadata_path.dirname.mkpath
      metadata_path.write({external_id: bill.external_id, matter_id: 999, source: "docket_city"}.to_json)
      stub_request(:get, "https://webapi.legistar.com/v1/baltimore/Matters")
        .with(query: {"$filter" => "MatterFile eq '24-0001a'", "$top" => "1"})
        .to_return(body: [{MatterId: 501, MatterFile: "24-0001A", MatterTypeName: "Ordinance"}].to_json)
      stub_request(:head, "https://baltimore.legistar.com/Gateway.aspx?M=L&ID=501").to_return(status: 404)
      stub_request(:get, "https://webapi.legistar.com/v1/baltimore/Matters/501/Attachments").to_return(body: "[]")
      stub_request(:get, "https://webapi.legistar.com/v1/baltimore/Matters/501/Histories").to_return(body: "[]")
      stub_request(:get, "https://webapi.legistar.com/v1/baltimore/Matters/501").to_return(body: {MatterId: 501}.to_json)
    end

    it "replaces a provisional ID by exact file number before fetching hearings" do
      resumed = resume_hearings(stages: %w[fetch-bills fetch-hearings], auto: false)
      expect(resumed.status).to eq("succeeded")
      expect(Legislation::BillMetadata.matter_id(bill.external_id, sway_locale: locale.name)).to eq(501)
      expect(JSON.parse(metadata_path.read)).to include("external_id" => "24-0001a")
      expect(resumed.pipeline_run_bills.sole.stage_results.dig("fetch_hearings", "status")).to eq("succeeded")
    end

    it "repairs invalid metadata for an automatic prerequisite even with a local PDF" do
      metadata_path.write({external_id: bill.external_id, matter_id: -1}.to_json)
      metadata_path.dirname.join("original.pdf").write("%PDF-saved")
      resumed = resume_hearings(stages: %w[fetch-hearings], auto: true)
      expect(resumed.status).to eq("succeeded")
      expect(Legislation::BillMetadata.matter_id(bill.external_id, sway_locale: locale.name)).to eq(501)
    end

    it "repairs a provisional ID on restart of a hearing-only run and retains the original PDF" do
      pdf = metadata_path.dirname.join("original.pdf")
      pdf.write("%PDF-saved")
      pdf_url = "https://baltimore.legistar.com/attachments/new.pdf"
      stub_request(:get, "https://webapi.legistar.com/v1/baltimore/Matters/501/Attachments").to_return(body: [{
        MatterAttachmentName: "1st Reader", MatterAttachmentFileName: "new.pdf", MatterAttachmentHyperlink: pdf_url
      }].to_json)
      upstream_pdf = stub_request(:get, pdf_url).to_return(body: "%PDF-replacement")
      service = LegislationPipelineRunService.new(bill: bill, stages: %w[fetch-hearings])
      parent = service.call(skip_enqueue: true)
      restarted = service.restart(parent, skip_enqueue: true)

      RunLegislationPipelineJob.perform_now(restarted.id, origin: "restart")

      expect(restarted.reload.status).to eq("succeeded")
      expect(Legislation::BillMetadata.matter_id(bill.external_id, sway_locale: locale.name)).to eq(501)
      expect(Legislation::Paths.preferred_bill_pdf(bill.external_id, sway_locale: locale.name)).to eq(pdf)
      expect(pdf.read).to eq("%PDF-saved")
      expect(upstream_pdf).not_to have_been_requested
    end

    it "reuses an official matter ID when the bill fetch already succeeded" do
      metadata_path.write({external_id: bill.external_id, matter_id: 501}.to_json)
      resumed = resume_hearings(stages: %w[fetch-bills fetch-hearings], auto: true)
      expect(resumed.status).to eq("succeeded")
      expect(a_request(:get, %r{/baltimore/Matters\?})).not_to have_been_made
    end

    it "respects a hearing-only selection with automatic prerequisites disabled" do
      expect { resume_hearings(stages: %w[fetch-hearings], auto: false) }.to raise_error(StageError)
      expect(a_request(:get, %r{/baltimore/Matters})).not_to have_been_made
    end
  end

  it "blocks API, gateway and document requests outside a tracked run" do
    with_app_config(:legislation, legistar_enabled: false) do
      %w[webapi.legistar.com annapolismd.legistar.com baltimore.legistar1.com].each do |host|
        request = stub_request(:get, "https://#{host}/test")
        expect { Sway::FaradayStack.plain.get("https://#{host}/test") }.to raise_error(Legislation::ProviderGate::Deferred)
        expect(request).not_to have_been_requested
      end
    end
  end

  it "resolves a restored Annapolis matter through the declared Gateway tenant only" do
    with_app_config(:legislation, legistar_enabled: true) do
      locale = create(:sway_locale, city: "annapolis", state: "maryland", country: "united_states")
      matter = {MatterId: 10002, MatterFile: "O-39-26", MatterTypeName: "Ordinance", MatterTitle: "Ordinance"}
      stub_request(:get, %r{webapi\.legistar\.com/v1/annapolismd/Matters\?}).to_return(body: [matter].to_json)
      stub_request(:get, "https://webapi.legistar.com/v1/annapolismd/Matters/10002/Attachments").to_return(body: "[]")
      gateway = stub_request(:head, "https://annapolismd.legistar.com/Gateway.aspx?M=L&ID=10002")
      detail = "/LegislationDetail.aspx?ID=101&GUID=AAAA-1111"
      gateway.to_return(status: 302, headers: {"Location" => detail})
      adapter = Legislation::Adapters::GenericLegislationAdapter
      metadata = adapter.new(locale).legistar_metadata_for("O-39-26", sway_locale: locale)
      expect(metadata).to include(link: "https://annapolismd.legistar.com#{detail}")
      gateway.to_return(status: 302, headers: {"Location" => "https://baltimore.legistar.com#{detail}"})
      expect(adapter.new(locale).legistar_metadata_for("O-39-26", sway_locale: locale)).to include(link: nil)
      expect(a_request(:head, %r{baltimore\.legistar\.com/})).not_to have_been_made
    end
  end

  it "fetches restored Annapolis hearings from the official tenant" do
    locale = create(:sway_locale, city: "annapolis", state: "maryland", country: "united_states")
    bill = create(:bill, sway_locale: locale, external_id: "O-39-26")
    api = "https://webapi.legistar.com/v1/annapolismd"
    histories = stub_request(:get, "#{api}/Matters/10002/Histories")
      .to_return(body: [{MatterHistoryEventId: 3200}].to_json)
    stub_request(:get, "#{api}/Matters/10002/Attachments").to_return(body: "[]")
    stub_request(:get, "#{api}/Events/3200").to_return(body: {EventId: 3200, EventBodyName: "City Council"}.to_json)
    stub_request(:get, "#{api}/Events/3200/EventItems").with(query: {"Attachments" => "1"}).to_return(body: "[]")

    Dir.mktmpdir do |root|
      with_app_config(:legislation, legistar_enabled: true, legislation_root: root) do
        metadata = Legislation::Paths.bill_metadata_file(bill.external_id, sway_locale: locale.name)
        metadata.dirname.mkpath
        metadata.write({matter_id: 10002}.to_json)

        expect(FetchHearingsService.new(bill: bill).call).to match([include("EventId" => 3200, "EventBodyName" => "City Council")])
        expect(histories).to have_been_requested.once
      end
    end
  end
end
