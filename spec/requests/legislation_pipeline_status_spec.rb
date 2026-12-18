# frozen_string_literal: true

require "rails_helper"

RSpec.describe "GET /pipeline_runs/status.json", type: :request do
  include_examples "requires sway admin", verb: :get, path: "/pipeline_runs/status.json"

  it "requires authentication" do
    get "/pipeline_runs/status.json"
    expect(response).to have_http_status(:unauthorized)
  end

  it "keeps every active run visible when the queue cannot be read" do
    token = SecureRandom.hex(16)
    ApiKey.create!(bearer: create(:user, :sway_admin), token: token)
    runs = LegislationPipelineRun::ACTIVE_STATUSES.map { |status| create(:legislation_pipeline_run, status: status) }
    allow(LegislationPipelineStatus).to receive(:role_health).and_raise(ActiveRecord::StatementInvalid, "private details")

    get "/pipeline_runs/status.json", headers: {"Authorization" => "Bearer #{token}"}

    expect(response).to have_http_status(:ok)
    body = response.parsed_body
    expect(body["queue"]).to eq("available" => false, "other_pipeline_jobs" => nil, "counts" => nil, "roles" => nil, "oldest_ready_at" => nil)
    expect(body["active_runs"].pluck("id")).to match_array(runs.map(&:id))
    expect(body["active_runs"].pluck("jobs")).to all(be_nil)
    expect(response.body).not_to include("private details")
  end
end
