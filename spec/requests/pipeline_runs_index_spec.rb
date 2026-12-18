# frozen_string_literal: true

require "rails_helper"

# The /pipeline_runs index page sends what RunSummarySerializer produces, not
# the raw `.map(&:attributes)` dump it used to send.
RSpec.describe "PipelineRunsIndex", type: :request do
  # @type self: PipelineRunsIndexRequestSpecContext
  include_context "SessionDouble"

  include_examples "requires sway admin",
    verb: :get,
    path: "/pipeline_runs"

  context "as admin" do
    let(:admin) { create(:user, :sway_admin) }
    before { session_hash[:user_id] = admin.id }

    let!(:run) do
      create(:legislation_pipeline_run, :completed,
        started_at: Time.utc(2026, 5, 13, 10, 0, 0),
        completed_at: Time.utc(2026, 5, 13, 10, 25, 0))
    end

    it "renders the admin/PipelineRuns/Index Inertia page" do
      get "/pipeline_runs"
      expect(response).to have_http_status(:ok)
      expect(inertia).to be_inertia_response
      expect(inertia).to render_component("admin/PipelineRuns/Index")
    end

    it "shows every jurisdiction in the web history even with a locale parameter" do
      sway_locale = create(:sway_locale, :baltimore)
      scoped_run = create(:legislation_pipeline_run, :completed, sway_locale: sway_locale)

      get "/pipeline_runs", params: {sway_locale_id: sway_locale.id}

      expect(inertia.props[:runs].pluck(:id)).to match_array([run.id, scoped_run.id])
    end

    it "ships the RunSummarySerializer row shape (not raw attributes)" do
      get "/pipeline_runs"

      runs = inertia.props[:runs]
      expect(runs).to be_an(Array)
      expect(runs.length).to eq(1)

      # Every key PipelineRuns::RunSummarySerializer produces must survive the
      # trip into the Inertia prop. That trip goes through JSON, which turns
      # symbol keys into strings, so convert them before comparing.
      row = runs.first
      expect(row.keys.map(&:to_s)).to match_array(
        %w[id status kind bill_id bill_external_id remote_run_id started_at completed_at current_stage bills_total bills_succeeded bills_failed failing_stage stage_durations]
      )
      expect(row[:id] || row["id"]).to eq(run.id)
    end

    # @lat: [[pipeline-runs-index-serializer-whitelist#Why /pipeline_runs' rows go through a whitelisting serializer]]
    it "does not leak DB-internal columns the old .map(&:attributes) dump exposed" do
      get "/pipeline_runs"
      row = inertia.props[:runs].first
      raw_keys = row.keys.map(&:to_s)
      expect(raw_keys).not_to include("error_message", "parent_run_id", "cached_full_breakdown")
    end

    it "returns stage_durations ordered by DAG stage order for finished stages" do
      run.pipeline_run_stages.create!(
        stage_name: "extract_text",
        status: "failed",
        started_at: Time.utc(2026, 5, 13, 10, 1, 0),
        finished_at: Time.utc(2026, 5, 13, 10, 4, 4)
      )
      run.pipeline_run_stages.create!(
        stage_name: "fetch_bills",
        status: "succeeded",
        started_at: Time.utc(2026, 5, 13, 10, 0, 0),
        finished_at: Time.utc(2026, 5, 13, 10, 0, 12)
      )

      get "/pipeline_runs"
      row = inertia.props[:runs].first.transform_keys(&:to_s)
      durations = row.fetch("stage_durations").map { |entry| entry.transform_keys(&:to_s) }

      expect(durations).to eq([
        {"stage_name" => "fetch_bills", "status" => "succeeded", "duration_seconds" => 12},
        {"stage_name" => "extract_text", "status" => "failed", "duration_seconds" => 184}
      ])
    end

    it "returns duration_seconds nil for a running stage" do
      run.pipeline_run_stages.create!(
        stage_name: "extract_text",
        status: "running",
        started_at: Time.utc(2026, 5, 13, 10, 1, 0),
        finished_at: nil
      )

      get "/pipeline_runs"
      row = inertia.props[:runs].first.transform_keys(&:to_s)
      durations = row.fetch("stage_durations").map { |entry| entry.transform_keys(&:to_s) }

      expect(durations).to eq([
        {"stage_name" => "extract_text", "status" => "running", "duration_seconds" => nil}
      ])
    end

    def measure_pipeline_runs_index_queries
      queries = [] #: Array[String]
      sub = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
        sql = payload[:sql].to_s
        next if payload[:name] == "SCHEMA" || payload[:cached] || sql.match?(/\A\s*(BEGIN|COMMIT|ROLLBACK|PRAGMA|SAVEPOINT|RELEASE)\b/i)

        queries << sql
      end
      begin
        ActiveRecord::Base.uncached { get "/pipeline_runs" }
      ensure
        ActiveSupport::Notifications.unsubscribe(sub)
      end
      queries.size
    end

    it "issues a constant number of queries for 1 and for 5 runs" do
      shared_legislator = create(:legislator)
      seed_run_details = ->(target_run) do
        target_run.update!(bill: create(:bill, sway_locale: shared_legislator.sway_locale, legislator: shared_legislator))
        create(:pipeline_run_bill, legislation_pipeline_run: target_run)
        target_run.pipeline_run_stages.create!(
          stage_name: "fetch_bills",
          status: "succeeded",
          started_at: Time.utc(2026, 5, 13, 10, 0, 0),
          finished_at: Time.utc(2026, 5, 13, 10, 0, 12)
        )
        target_run.pipeline_run_stages.create!(
          stage_name: "extract_text",
          status: "succeeded",
          started_at: Time.utc(2026, 5, 13, 10, 0, 12),
          finished_at: Time.utc(2026, 5, 13, 10, 3, 16)
        )
      end

      seed_run_details.call(run)

      get "/pipeline_runs"
      one_run_queries = measure_pipeline_runs_index_queries

      4.times do
        extra_run = create(:legislation_pipeline_run, :completed)
        seed_run_details.call(extra_run)
      end

      five_run_queries = measure_pipeline_runs_index_queries

      expect(inertia.props[:runs].length).to eq(5)
      expect(one_run_queries).to be_positive
      expect(five_run_queries).to eq(one_run_queries)
    end
  end

  context "with a bearer token and Accept: application/json" do
    let(:api_token) { SecureRandom.hex(32) }
    let(:headers) { {"Authorization" => "Bearer #{api_token}", "Accept" => "application/json"} }

    # @lat: [[mobile-admin-area#The pipeline runs screen]]
    it "serves the run summaries as JSON to a sway admin" do
      ApiKey.create!(bearer: create(:user, :sway_admin), token: api_token)
      sway_locale = create(:sway_locale, :baltimore)
      scoped_run = create(:legislation_pipeline_run, :completed, sway_locale: sway_locale)
      run = create(:legislation_pipeline_run, :completed)

      get "/pipeline_runs", headers: headers

      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("application/json")
      expect(response.parsed_body.fetch("runs")).to contain_exactly(
        a_hash_including("id" => run.id, "status" => run.status, "kind" => "all_bills"),
        a_hash_including("id" => scoped_run.id, "status" => scoped_run.status, "kind" => "all_bills")
      )
    end

    it "lists the newest matching runs even when other jurisdictions fill the global limit" do
      ApiKey.create!(bearer: create(:user, :sway_admin), token: api_token)
      sway_locale = create(:sway_locale, :baltimore)
      other_sway_locale = create(:sway_locale, :maryland)
      older_run = create(:legislation_pipeline_run, :completed, sway_locale: sway_locale, created_at: 3.minutes.ago)
      newer_run = create(:legislation_pipeline_run, :completed, sway_locale: sway_locale, created_at: 2.minutes.ago)
      other_runs_created_at = 1.minute.ago
      LegislationPipelineRun.insert_all!(Array.new(50) do
        {
          sway_locale_id: other_sway_locale.id,
          status: "completed",
          created_at: other_runs_created_at,
          idempotency_key: SecureRandom.uuid
        }
      end)
      create(:legislation_pipeline_run, :completed)

      get "/pipeline_runs", params: {sway_locale_id: sway_locale.id}, headers: headers

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.fetch("runs").pluck("id")).to eq([newer_run.id, older_run.id])
    end

    it "returns empty history for an invalid explicit locale ID" do
      ApiKey.create!(bearer: create(:user, :sway_admin), token: api_token)
      sway_locale = create(:sway_locale, :baltimore)
      create(:legislation_pipeline_run, :completed, sway_locale: sway_locale)
      create(:legislation_pipeline_run, :completed)

      ["", "#{sway_locale.id}invalid", 999_999, [sway_locale.id], {id: sway_locale.id}].each do |invalid_id|
        get "/pipeline_runs", params: {sway_locale_id: invalid_id}, headers: headers

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body.fetch("runs")).to be_empty
      end
    end

    it "refuses a non-admin with a forbidden JSON error" do
      user = create(:user)
      create(:user_legislator, user: user)
      user.complete!
      ApiKey.create!(bearer: user, token: api_token)

      get "/pipeline_runs", params: {sway_locale_id: create(:sway_locale, :baltimore).id}, headers: headers

      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body.dig("error", "code")).to eq("forbidden")
    end
  end
end
