# frozen_string_literal: true

require "rails_helper"
require "tmpdir"

RSpec.describe ImportBillAndRunPipelineJob, type: :job do
  include ActiveJob::TestHelper

  let(:import_job_locale) { create(:sway_locale, :congress) }
  let(:import_job_actor) { create(:user) }
  let(:import_job_stages) { ["fetch-bills", "extract-text"] }
  let(:import_job_external_id) { "119-hr-1234" }

  before do
    clear_enqueued_jobs
  end

  def ingestion_entries_for(external_id)
    PipelineActivityLogEntry.where(event_type: "ingestion_failure").order(:id).select do |entry|
      entry.payload["bill_external_id"] == external_id
    end
  end

  it "runs on the background queue without retry handlers" do
    source = Rails.root.join("app", "jobs", "import_bill_and_run_pipeline_job.rb").read
    expect(described_class.new.queue_name).to eq("background")
    expect(source).not_to include("retry_on")
  end

  describe "#perform" do
    it "uses an exact live match created before the queued import starts" do
      create(:bill, sway_locale: import_job_locale, external_id: "abcdef", archived_at: 1.day.ago)
      bill = create(:bill, sway_locale: import_job_locale, external_id: "ABCDEF")
      expect(FetchBillsService).not_to receive(:import_bill)

      described_class.perform_now("ABCDEF", import_job_locale.id, import_job_stages, true)

      expect(LegislationPipelineRun.last!.bill_id).to eq(bill.id)
    end

    it "logs ambiguity when case variants appear before the queued import starts" do
      create(:bill, sway_locale: import_job_locale, external_id: "abcdef")
      create(:bill, sway_locale: import_job_locale, external_id: "ABCDEF")
      expect(FetchBillsService).not_to receive(:import_bill)

      described_class.perform_now("aBcDef", import_job_locale.id, import_job_stages, true)

      expect(LegislationPipelineRun.count).to eq(0)
      expect(ingestion_entries_for("aBcDef").last&.payload&.dig("error_message")).to match(/ambiguous/i)
    end

    it "uses the shared provider gate for an import and its mirror fallback before run admission" do
      baltimore = create(:sway_locale, :baltimore)
      president = create(:legislator, sway_locale: baltimore)
      district = create(:district, sway_locale: baltimore, name: "at-large")
      create(:legislator_term, legislator: president, district: district, title: "Council President")
      docket_number = "26-0282"
      matter = {
        "file_no" => docket_number, "title" => "School loan", "type" => "Ordinance",
        "status" => "In Committee", "intro_date" => "2026-12-10",
        "source_url" => "https://baltimore.legistar.com/Gateway.aspx?M=L&ID=10755"
      }
      stub_request(:get, %r{webapi\.legistar\.com/v1/baltimore/Matters\?}).to_return(status: 403)
      stub_request(:get, "https://www.docketcity.com/api/v1/jurisdictions/md/baltimore/legislation")
        .with(query: {"page" => "1", "limit" => "200"}).to_return(body: {results: [matter]}.to_json)
      expect(Legislation::ProviderGate).to receive(:call).with("legistar", gateway: false).ordered.and_yield
      expect(Legislation::ProviderGate).to receive(:call).with("docket_city", gateway: false).ordered.and_yield
      expect(PipelineRequestCount).not_to receive(:insert)
      expect(PipelineRequestCount).not_to receive(:upsert)

      expect {
        described_class.perform_now(docket_number, baltimore.id, import_job_stages, false)
      }.to change(LegislationPipelineRun, :count).by(1)
      expect(Bill.find_by!(external_id: docket_number, sway_locale: baltimore).title).to eq("School loan")
      expect(Legislation::Traffic.current).to be_nil
    end

    it "admits a single-bill pipeline run and enqueues RunLegislationPipelineJob after releasing the locale lock" do
      legislator = create(:legislator, sway_locale: import_job_locale)
      imported_bill = build(
        :bill,
        sway_locale: import_job_locale,
        legislator: legislator,
        chamber: "house",
        external_id: import_job_external_id
      )

      Dir.mktmpdir("import-bill-lock") do |lock_dir|
        allow(PipelineLocaleLock).to receive(:directory).and_return(Pathname.new(lock_dir))

        lock_held_during_import = false
        allow(FetchBillsService).to receive(:import_bill)
          .with(external_id: import_job_external_id, sway_locale: import_job_locale) do
            lock_held_during_import = begin
              PipelineLocaleLock.with_locale(import_job_locale.id, wait: false) { false }
            rescue PipelineLocaleLock::Busy
              true
            end
            imported_bill.save!
            imported_bill
          end

        lock_released_before_admission = false
        allow(LegislationPipelineRunService).to receive(:new).and_wrap_original do |orig, **kwargs|
          lock_released_before_admission = PipelineLocaleLock.with_locale(import_job_locale.id, wait: false) { true }
          orig.call(**kwargs) # steep:ignore
        end

        expect {
          described_class.perform_now(
            import_job_external_id,
            import_job_locale.id,
            import_job_stages,
            false,
            import_job_actor.id
          )
        }.to change(LegislationPipelineRun, :count).by(1)

        expect(lock_held_during_import).to be(true)
        expect(lock_released_before_admission).to be(true)

        created_run = LegislationPipelineRun.order(:id).last
        expect(created_run).to be_present
        expect(created_run).to have_attributes(
          bill_id: imported_bill.id,
          sway_locale_id: import_job_locale.id,
          stages: import_job_stages,
          download_missing_assets: false
        )
        expect(RunLegislationPipelineJob).to have_been_enqueued.with(created_run&.id, origin: "fresh").once
      end
    end

    it "logs a warning and records an ingestion failure with actor when import_bill returns nil" do
      allow(FetchBillsService).to receive(:import_bill)
        .with(external_id: import_job_external_id, sway_locale: import_job_locale)
        .and_return(nil)
      allow(SwayLogging).to receive(:warn)

      expect {
        described_class.perform_now(
          import_job_external_id,
          import_job_locale.id,
          import_job_stages,
          true,
          import_job_actor.id
        )
      }.to change(LegislationPipelineRun, :count).by(0)
        .and change { ingestion_entries_for(import_job_external_id).count }.by(1)

      expect(RunLegislationPipelineJob).not_to have_been_enqueued
      expect(SwayLogging).to have_received(:warn).with(
        "pipeline.import_bill_not_found",
        external_id: import_job_external_id,
        sway_locale: import_job_locale.name
      )

      entry = ingestion_entries_for(import_job_external_id).last
      expect(entry&.actor_user_id).to eq(import_job_actor.id)
      expect(entry&.payload&.dig("error_message")).to match(/not found|archived/i)
    end

    it "records an ingestion failure and re-raises Faraday::TimeoutError" do
      allow(FetchBillsService).to receive(:import_bill)
        .and_raise(Faraday::TimeoutError, "request timed out")

      expect {
        described_class.perform_now(
          import_job_external_id,
          import_job_locale.id,
          import_job_stages,
          true,
          import_job_actor.id
        )
      }.to raise_error(Faraday::TimeoutError, "request timed out")

      expect(Legislation::Traffic.current).to be_nil
      expect(LegislationPipelineRun.count).to eq(0)
      expect(RunLegislationPipelineJob).not_to have_been_enqueued
      expect(enqueued_jobs).to be_empty

      entries = ingestion_entries_for(import_job_external_id)
      expect(entries.count).to eq(1)
      expect(entries.last&.actor_user_id).to eq(import_job_actor.id)
      expect(entries.last&.payload&.dig("error_message")).to include("Faraday::TimeoutError", "request timed out")
    end

    it "records an ingestion failure and re-raises BillProcessingError" do
      allow(FetchBillsService).to receive(:import_bill)
        .and_raise(BillProcessingError, "upstream returned 502")

      expect {
        described_class.perform_now(
          import_job_external_id,
          import_job_locale.id,
          import_job_stages,
          true,
          import_job_actor.id
        )
      }.to raise_error(BillProcessingError, "upstream returned 502")

      expect(LegislationPipelineRun.count).to eq(0)
      expect(RunLegislationPipelineJob).not_to have_been_enqueued
      expect(enqueued_jobs).to be_empty

      entries = ingestion_entries_for(import_job_external_id)
      expect(entries.count).to eq(1)
      expect(entries.last&.actor_user_id).to eq(import_job_actor.id)
      expect(entries.last&.payload&.dig("error_message")).to include("BillProcessingError", "upstream returned 502")
    end

    it "records an ingestion failure with actor and re-raises LegislationIngestionService::IngestionError" do
      allow(FetchBillsService).to receive(:import_bill)
        .and_raise(LegislationIngestionService::IngestionError, "Legislator must exist")

      expect {
        described_class.perform_now(
          import_job_external_id,
          import_job_locale.id,
          import_job_stages,
          true,
          import_job_actor.id
        )
      }.to raise_error(LegislationIngestionService::IngestionError, "Legislator must exist")

      expect(LegislationPipelineRun.count).to eq(0)
      expect(RunLegislationPipelineJob).not_to have_been_enqueued
      expect(enqueued_jobs).to be_empty

      entries = ingestion_entries_for(import_job_external_id)
      expect(entries.count).to eq(1)
      expect(entries.last&.actor_user_id).to eq(import_job_actor.id)
      expect(entries.last&.payload&.dig("error_message")).to include(
        "LegislationIngestionService::IngestionError",
        "Legislator must exist"
      )
    end

    it "records a busy ingestion failure without calling import_bill when the locale lock is held" do
      expect(FetchBillsService).not_to receive(:import_bill)

      Dir.mktmpdir("import-bill-lock-busy") do |lock_dir|
        allow(PipelineLocaleLock).to receive(:directory).and_return(Pathname.new(lock_dir))

        PipelineLocaleLock.with_locale(import_job_locale.id) do
          expect {
            described_class.perform_now(
              import_job_external_id,
              import_job_locale.id,
              import_job_stages,
              true,
              import_job_actor.id
            )
          }.to change(LegislationPipelineRun, :count).by(0)
            .and change { ingestion_entries_for(import_job_external_id).count }.by(1)
        end
      end

      expect(RunLegislationPipelineJob).not_to have_been_enqueued
      entry = ingestion_entries_for(import_job_external_id).last
      expect(entry&.actor_user_id).to eq(import_job_actor.id)
      expect(entry&.payload&.dig("error_message")).to eq(
        "locale is busy with another pipeline or archive operation; try again"
      )
    end

    it "keeps the imported bill, warns, and records an ingestion failure when an active run already exists" do
      legislator = create(:legislator, sway_locale: import_job_locale)
      imported_bill = create(
        :bill,
        sway_locale: import_job_locale,
        legislator: legislator,
        chamber: "house",
        external_id: import_job_external_id
      )
      active_run = seed_active_pipeline_run

      allow(FetchBillsService).to receive(:import_bill)
        .with(external_id: import_job_external_id, sway_locale: import_job_locale)
        .and_return(imported_bill)
      allow(SwayLogging).to receive(:warn)

      expect {
        described_class.perform_now(
          import_job_external_id,
          import_job_locale.id,
          import_job_stages,
          true,
          import_job_actor.id
        )
      }.to change(LegislationPipelineRun, :count).by(0)
        .and change { ingestion_entries_for(import_job_external_id).count }.by(1)

      expect(RunLegislationPipelineJob).not_to have_been_enqueued
      expect(Bill.find_by(id: imported_bill.id)).to eq(imported_bill)
      expect(SwayLogging).to have_received(:warn).with(
        "pipeline.import_bill_run_blocked",
        hash_including(blocking_run_id: active_run.id)
      )

      entry = ingestion_entries_for(import_job_external_id).last
      expect(entry&.actor_user_id).to eq(import_job_actor.id)
      expect(entry&.payload&.dig("error_message")).to eq(
        "imported; pipeline run not started because run ##{active_run.id} is active"
      )
    end

    it "returns without calling import_bill when sway_locale_id does not exist" do
      expect(FetchBillsService).not_to receive(:import_bill)
      allow(SwayLogging).to receive(:warn)

      expect {
        described_class.perform_now(
          import_job_external_id,
          -1,
          import_job_stages,
          true,
          import_job_actor.id
        )
      }.to change(LegislationPipelineRun, :count).by(0)
        .and change(PipelineActivityLogEntry, :count).by(0)

      expect(RunLegislationPipelineJob).not_to have_been_enqueued
      expect(SwayLogging).to have_received(:warn).with(
        "pipeline.import_bill_locale_missing",
        hash_including(external_id: import_job_external_id, sway_locale_id: -1)
      )
    end

    it "handles nil actor_id cleanly when recording an ingestion failure" do
      allow(FetchBillsService).to receive(:import_bill)
        .with(external_id: import_job_external_id, sway_locale: import_job_locale)
        .and_return(nil)
      allow(SwayLogging).to receive(:warn)

      expect {
        described_class.perform_now(
          import_job_external_id,
          import_job_locale.id,
          import_job_stages,
          true
        )
      }.to change { ingestion_entries_for(import_job_external_id).count }.by(1)

      expect(ingestion_entries_for(import_job_external_id).last&.actor_user_id).to be_nil
    end
  end
end
