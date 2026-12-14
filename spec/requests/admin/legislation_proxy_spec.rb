# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Admin legislation proxy", type: :request do
  include_context "SessionDouble"

  include_examples "requires sway admin", verb: :get, path: "/admin/legislation_proxy"

  # @lat: [[mobile-admin-area#The legislation proxy screen]]
  it "returns a private proxy snapshot to a bearer admin" do
    token = SecureRandom.hex(32)
    ApiKey.create!(bearer: create(:user, :sway_admin), token:)
    stub_request(:get, "http://sway-egress:8080/status").to_return(body: {
      state: "online", exit_id: "exit1", ipv4: "1.1.1.1", established: 12, rejected: 0, started_at: 100
    }.to_json)

    with_app_config(:legislation, legislation_http_proxy: "http://sway-egress:8080") do
      get "/admin/legislation_proxy", headers: {"Authorization" => "Bearer #{token}", "Accept" => "application/json"}
    end

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq("application/json")
    expect(response.headers["Cache-Control"]).to include("private", "no-store")
    expect(response.parsed_body.fetch("proxy")).to include(
      "state" => "online", "exit_id" => "exit1", "ipv4" => "1.1.1.1", "established" => 12, "rejected" => 0
    )
  end

  context "as an admin" do
    before { sign_in(create(:user, :sway_admin)) }

    it "reports disabled when no proxy is configured" do
      with_app_config(:legislation, legislation_http_proxy: nil) { get "/admin/legislation_proxy" }
      expect(inertia).to render_component("admin/LegislationProxy/Index")
      expect(inertia.props[:proxy]).to include(state: "disabled", established: nil)
    end

    it "reads only the private status endpoint and filters extra fields" do
      stub_request(:get, "http://sway-egress:8080/status").to_return(body: {
        state: "online", exit_id: "exit1", established: 12, rejected: 0, started_at: 100,
        ipv4: "1.1.1.1", verified_at_4: 123, direct_ip: "secret"
      }.to_json)
      with_app_config(:legislation, legislation_http_proxy: "http://sway-egress:8080") { get "/admin/legislation_proxy" }
      expect(inertia.props[:proxy]).to include(state: "online", established: 12, ipv4: "1.1.1.1")
      expect(response.body).not_to include("secret")
    end

    it "keeps missing or malformed telemetry distinct from zero traffic" do
      stub_request(:get, "http://sway-egress:8080/status").to_timeout.then.to_return(body: "[]").then.to_return(status: 503)
      with_app_config(:legislation, legislation_http_proxy: "http://sway-egress:8080") do
        3.times do
          get "/admin/legislation_proxy"
          expect(inertia.props[:proxy]).to include(state: "unavailable", established: nil)
        end
      end
    end
  end
end
