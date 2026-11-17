# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Admin::PdfExtraction", type: :request do
  include_context "SessionDouble"

  include_examples "requires sway admin",
    verb: :get,
    path: "/admin/pdf_extraction"

  context "as a sway admin" do
    let(:admin) { create(:user, :sway_admin) }

    before do
      sign_in(admin)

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
        truncated: false,
        created_at: 1.day.ago
      )
      PdfExtractionMeasurement.create!(
        extractor: "TestimonyOcrProbe",
        pdf_path: "testimony/24-0001/scanned.pdf",
        mode: "mutool_ocr",
        outcome: "succeeded",
        wall_ms: 3_200,
        page_count: 3,
        ocr_page_count: 3,
        ocr_ms: 2_800,
        peak_rss_kb: 65_536,
        cpu_ms: 2_500,
        text_chars: 900,
        truncated: false,
        created_at: 1.day.ago
      )
    end

    it "renders the Inertia PDF extraction dashboard" do
      get "/admin/pdf_extraction"

      expect(response).to have_http_status(:ok)
      expect(inertia).to render_component("admin/PdfExtraction/Index")
      metrics_prop = inertia.props[:pdf_extraction]
      expect(metrics_prop).to be_present
      expect(metrics_prop[:time_range]).to eq("30d")
      expect(metrics_prop[:time_ranges]).to be_an(Array)
      expect(metrics_prop[:extractor]).to be_nil
      expect(metrics_prop[:groups]).to be_an(Array)
      expect(metrics_prop[:slowest]).to be_an(Array)
    end

    it "supports filtering by time_range" do
      get "/admin/pdf_extraction", params: {time_range: "7d"}

      expect(response).to have_http_status(:ok)
      expect(inertia).to render_component("admin/PdfExtraction/Index")
      expect(inertia.props[:pdf_extraction][:time_range]).to eq("7d")
    end

    it "falls back to 30d for an unknown time_range" do
      get "/admin/pdf_extraction", params: {time_range: "99y"}

      expect(response).to have_http_status(:ok)
      expect(inertia).to render_component("admin/PdfExtraction/Index")
      expect(inertia.props[:pdf_extraction][:time_range]).to eq("30d")
    end

    it "supports filtering by extractor" do
      get "/admin/pdf_extraction", params: {extractor: "TestimonyOcrProbe"}

      expect(response).to have_http_status(:ok)
      expect(inertia).to render_component("admin/PdfExtraction/Index")
      metrics_prop = inertia.props[:pdf_extraction]
      expect(metrics_prop[:extractor]).to eq("TestimonyOcrProbe")
      expect(metrics_prop[:groups].pluck(:extractor)).to eq(["TestimonyOcrProbe"])
      expect(metrics_prop[:slowest].pluck(:extractor)).to eq(["TestimonyOcrProbe"])
    end

    it "responds to JSON format request" do
      get "/admin/pdf_extraction", headers: {"Accept" => "application/json"}

      expect(response).to have_http_status(:ok)
      json = response.parsed_body
      expect(json).to include("time_range", "time_ranges", "extractor", "groups", "slowest")
    end
  end
end
