# frozen_string_literal: true

require "rails_helper"

# @lat: [[read-performance-data-with-an-api-key]]
RSpec.describe "Admin performance API access", type: :request do
  let(:raw_token) { "test-perf-bearer-#{SecureRandom.hex(8)}" }

  describe "GET /admin/pdf_extraction.json" do
    let(:path) { "/admin/pdf_extraction.json" }

    context "with an admin bearer token" do
      let(:admin) { create(:user, :sway_admin) }

      before do
        ApiKey.create!(bearer: admin, token: raw_token)
        PdfExtractionMeasurement.create!(
          extractor: "MupdfExtractor",
          pdf_path: "bills/raw/baltimore/24-0001/bill.pdf",
          mode: "native",
          outcome: "succeeded",
          wall_ms: 420,
          page_count: 4,
          ocr_page_count: 0,
          peak_rss_kb: 20_480,
          cpu_ms: 180,
          text_chars: 1_500,
          truncated: false
        )
      end

      it "returns 200 with the PDF extraction payload keys" do
        get path,
          params: {time_range: "7d", extractor: "MupdfExtractor"},
          headers: {"Authorization" => "Bearer #{raw_token}"}

        expect(response).to have_http_status(:ok)
        expect(response.media_type).to eq("application/json")
        body = response.parsed_body
        expect(body.keys).to match_array(%w[time_range time_ranges extractor groups slowest])
        expect(body["time_range"]).to eq("7d")
        expect(body["extractor"]).to eq("MupdfExtractor")
        expect(body["groups"]).to be_an(Array)
        expect(body["slowest"]).to be_an(Array)
      end
    end

    context "with a non-admin bearer token" do
      let(:non_admin) { create(:user, :registered) }

      before do
        ApiKey.create!(bearer: non_admin, token: raw_token)
      end

      it "returns 403 with error code forbidden" do
        get path, headers: {"Authorization" => "Bearer #{raw_token}"}

        expect(response).to have_http_status(:forbidden)
        expect(response.media_type).to eq("application/json")
        expect(response.headers["Location"]).to be_nil
        expect(response.parsed_body.dig("error", "code")).to eq("forbidden")
      end
    end

    context "with no API key" do
      it "returns 401 with error code unauthenticated" do
        get path

        expect(response).to have_http_status(:unauthorized)
        expect(response.media_type).to eq("application/json")
        expect(response.parsed_body.dig("error", "code")).to eq("unauthenticated")
      end
    end
  end

  describe "GET /pipeline_runs.json" do
    let(:path) { "/pipeline_runs.json" }

    context "with an admin bearer token" do
      let(:admin) { create(:user, :sway_admin) }

      before do
        ApiKey.create!(bearer: admin, token: raw_token)
        create(:legislation_pipeline_run, :completed)
      end

      it "returns 200 with the pipeline runs payload keys" do
        get path, headers: {"Authorization" => "Bearer #{raw_token}"}

        expect(response).to have_http_status(:ok)
        expect(response.media_type).to eq("application/json")
        body = response.parsed_body
        expect(body.keys).to eq(["runs"])
        expect(body["runs"]).to be_an(Array)
        expect(body["runs"].length).to eq(1)
      end
    end

    context "with a non-admin bearer token" do
      let(:non_admin) { create(:user, :registered) }

      before do
        ApiKey.create!(bearer: non_admin, token: raw_token)
      end

      it "returns 403 with error code forbidden" do
        get path, headers: {"Authorization" => "Bearer #{raw_token}"}

        expect(response).to have_http_status(:forbidden)
        expect(response.media_type).to eq("application/json")
        expect(response.headers["Location"]).to be_nil
        expect(response.parsed_body.dig("error", "code")).to eq("forbidden")
      end
    end

    context "with no API key" do
      it "returns 401 with error code unauthenticated" do
        get path

        expect(response).to have_http_status(:unauthorized)
        expect(response.media_type).to eq("application/json")
        expect(response.parsed_body.dig("error", "code")).to eq("unauthenticated")
      end
    end
  end
end
