# frozen_string_literal: true

require "rails_helper"

module PdfExtractionMetricsServiceSpecHelpers
  def self.create_measurement(**overrides)
    PdfExtractionMeasurement.create!(
      {
        extractor: "MupdfExtractor",
        pdf_path: "attachments/baltimore/sample.pdf",
        outcome: "succeeded",
        mode: "native",
        wall_ms: 100
      }.merge(overrides)
    )
  end

  def self.count_sql_queries(&block)
    queries = 0
    counter = lambda { |_name, _start, _finish, _id, payload|
      queries += 1 unless %w[SCHEMA TRANSACTION].include?(payload[:name].to_s)
    }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record", &block)
    queries
  end
end

RSpec.describe PdfExtractionMetricsService, type: :service do
  describe "#call" do
    context "when pdf_extraction_measurements is empty" do
      it "returns default time range, nil extractor, empty groups, and empty slowest" do
        result = described_class.new.call

        expect(result.time_range).to eq("30d")
        expect(result.time_ranges).to eq(described_class::TIME_RANGES)
        expect(result.extractor).to be_nil
        expect(result.groups).to eq([])
        expect(result.slowest).to eq([])
      end
    end

    context "with time range filtering and fallback" do
      before do
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          pdf_path: "within-24h.pdf",
          wall_ms: 100,
          created_at: 2.hours.ago
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          pdf_path: "within-7d.pdf",
          wall_ms: 200,
          created_at: 3.days.ago
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          pdf_path: "within-30d.pdf",
          wall_ms: 300,
          created_at: 15.days.ago
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          pdf_path: "older-than-30d.pdf",
          wall_ms: 99_999,
          created_at: 45.days.ago
        )
      end

      it "filters rows by 24h, 7d, 30d, and all windows" do
        expect(described_class.new(time_range: "24h").call.groups.first&.fetch(:count)).to eq(1)
        expect(described_class.new(time_range: "7d").call.groups.first&.fetch(:count)).to eq(2)

        thirty_days = described_class.new(time_range: "30d").call
        expect(thirty_days.groups.first&.fetch(:count)).to eq(3)
        expect(thirty_days.slowest.pluck(:pdf_path)).not_to include("older-than-30d.pdf")

        all_time = described_class.new(time_range: "all").call
        expect(all_time.groups.first&.fetch(:count)).to eq(4)
        expect(all_time.slowest.first&.fetch(:pdf_path)).to eq("older-than-30d.pdf")
      end

      it "falls back to 30d when time_range is unknown or nil" do
        unknown = described_class.new(time_range: "90d").call
        nil_range = described_class.new(time_range: nil).call

        expect(unknown.time_range).to eq("30d")
        expect(unknown.groups.first&.fetch(:count)).to eq(3)
        expect(nil_range.time_range).to eq("30d")
        expect(nil_range.groups.first&.fetch(:count)).to eq(3)
      end
    end

    context "with grouping by extractor and mode" do
      it "splits groups by extractor and mode, maps nil mode to unknown, and orders by extractor then mode" do
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(extractor: "TestimonyTextExtractor", mode: nil)
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(extractor: "TestimonyTextExtractor", mode: "native")
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(extractor: "MupdfExtractor", mode: nil)
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(extractor: "MupdfExtractor", mode: "tesseract")
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(extractor: "MupdfExtractor", mode: "native")
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(extractor: "MupdfExtractor", mode: "mutool_ocr")
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(extractor: "TestimonyOcrProbe", mode: "mutool_ocr")

        result = described_class.new.call

        expect(result.groups.map { |g| [g[:extractor], g[:mode]] }).to eq(
          [
            ["MupdfExtractor", "mutool_ocr"],
            ["MupdfExtractor", "native"],
            ["MupdfExtractor", "tesseract"],
            ["MupdfExtractor", "unknown"],
            ["TestimonyOcrProbe", "mutool_ocr"],
            ["TestimonyTextExtractor", "native"],
            ["TestimonyTextExtractor", "unknown"]
          ]
        )
      end
    end

    context "with mixed outcomes, truncation, and empty text" do
      it "counts total, failed, timed_out, truncated, and succeeded empty-text rows accurately" do
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "tesseract", outcome: "succeeded", text_chars: 250, truncated: false
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "tesseract", outcome: "succeeded", text_chars: 0, truncated: false
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "tesseract", outcome: "succeeded", text_chars: nil, truncated: false
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "tesseract", outcome: "succeeded", text_chars: 800, truncated: true
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "tesseract", outcome: "failed", text_chars: 0, truncated: false
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "tesseract", outcome: "timed_out", text_chars: 0, truncated: true
        )

        group = described_class.new.call.groups.first
        expect(group&.keys).to match_array(%i[
          extractor
          mode
          count
          failed_count
          timed_out_count
          truncated_count
          empty_text_count
          wall_ms_p50
          wall_ms_p95
          wall_ms_max
          pages_total
          ocr_pages_total
          page_count_max
          over_cap_count
          seconds_per_ocr_page_p50
          seconds_per_ocr_page_p95
          seconds_per_render_page_p50
          peak_rss_kb_max
          cpu_ms_total
        ])
        expect(group).to include(
          count: 6,
          failed_count: 1,
          timed_out_count: 1,
          truncated_count: 2,
          empty_text_count: 1
        )
      end
    end

    context "with wall_ms nearest-rank percentiles" do
      it "computes nearest-rank p50, p95, and max for 20 values without averaging middle values" do
        (1..20).to_a.shuffle(random: Random.new(42)).each do |i|
          PdfExtractionMetricsServiceSpecHelpers.create_measurement(wall_ms: i * 10)
        end

        group = described_class.new.call.groups.first
        expect(group).to include(
          wall_ms_p50: 100,
          wall_ms_p95: 190,
          wall_ms_max: 200
        )
      end

      it "computes nearest-rank p50, p95, and max for 4 values and 1 value" do
        [1_000, 100, 500, 200].each do |ms|
          PdfExtractionMetricsServiceSpecHelpers.create_measurement(extractor: "MupdfExtractor", wall_ms: ms)
        end
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(extractor: "TestimonyTextExtractor", wall_ms: 42)

        groups = described_class.new.call.groups
        mupdf = groups.find { |g| g[:extractor] == "MupdfExtractor" }
        testimony = groups.find { |g| g[:extractor] == "TestimonyTextExtractor" }

        expect(mupdf).to include(wall_ms_p50: 200, wall_ms_p95: 1_000, wall_ms_max: 1_000)
        expect(testimony).to include(wall_ms_p50: 42, wall_ms_p95: 42, wall_ms_max: 42)
      end
    end

    context "with OCR and render per-page latency metrics" do
      it "computes seconds_per_ocr_page and seconds_per_render_page over qualifying succeeded rows only" do
        # Qualifying tesseract rows (sorted OCR s/page: 0.3333, 1.0, 2.5, 4.0; sorted render s/page: 0.10, 0.25, 0.3333, 1.0)
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "tesseract", outcome: "succeeded", page_count: 3, ocr_page_count: 3, ocr_ms: 1_000, render_ms: 300
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "tesseract", outcome: "succeeded", page_count: 2, ocr_page_count: 2, ocr_ms: 2_000, render_ms: 500
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "tesseract", outcome: "succeeded", page_count: 3, ocr_page_count: 2, ocr_ms: 5_000, render_ms: 1_000
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "tesseract", outcome: "succeeded", page_count: 4, ocr_page_count: 4, ocr_ms: 16_000, render_ms: 4_000
        )

        # Excluded rows: timed_out with partial ocr_ms, failed, and zero/nil denominators or numerators
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "tesseract", outcome: "timed_out", page_count: 10, ocr_page_count: 10, ocr_ms: 90_000, render_ms: 9_000
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "tesseract", outcome: "failed", page_count: 2, ocr_page_count: 2, ocr_ms: 50_000, render_ms: 5_000
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "tesseract", outcome: "succeeded", page_count: 2, ocr_page_count: 0, ocr_ms: 2_000, render_ms: 0
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "tesseract", outcome: "succeeded", page_count: 2, ocr_page_count: 2, ocr_ms: 0, render_ms: nil
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "tesseract", outcome: "succeeded", page_count: nil, ocr_page_count: nil, ocr_ms: 2_000, render_ms: 500
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "tesseract", outcome: "succeeded", page_count: 0, ocr_page_count: 2, ocr_ms: nil, render_ms: 500
        )

        tesseract = described_class.new.call.groups.first
        expect(tesseract).to include(
          seconds_per_ocr_page_p50: 1.0,
          seconds_per_ocr_page_p95: 4.0,
          seconds_per_render_page_p50: 0.25
        )
      end

      it "rounds per-page rates to 2 decimal places and returns nil when no rows qualify" do
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "tesseract", outcome: "succeeded", page_count: 3, ocr_page_count: 3, ocr_ms: 1_000, render_ms: 1_000
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "native", outcome: "succeeded", page_count: 5, ocr_page_count: 0, ocr_ms: 0, render_ms: 0
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "mutool_ocr", outcome: "timed_out", page_count: 10, ocr_page_count: 5, ocr_ms: 12_000, render_ms: 0
        )

        groups = described_class.new.call.groups
        tesseract = groups.find { |g| g[:mode] == "tesseract" }
        native = groups.find { |g| g[:mode] == "native" }
        mutool = groups.find { |g| g[:mode] == "mutool_ocr" }

        expect(tesseract).to include(
          seconds_per_ocr_page_p50: 0.33,
          seconds_per_ocr_page_p95: 0.33,
          seconds_per_render_page_p50: 0.33
        )
        expect(native).to include(
          seconds_per_ocr_page_p50: nil,
          seconds_per_ocr_page_p95: nil,
          seconds_per_render_page_p50: nil
        )
        expect(mutool).to include(
          seconds_per_ocr_page_p50: nil,
          seconds_per_ocr_page_p95: nil,
          seconds_per_render_page_p50: nil
        )
      end
    end

    context "with page totals, max, over-cap counts, and resource metrics" do
      it "counts over_cap_count above MupdfExtractor::MAX_OCR_PAGES even when truncated is false" do
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "mutool_ocr", page_count: MupdfExtractor::MAX_OCR_PAGES, ocr_page_count: 50, truncated: false
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "mutool_ocr", page_count: 60, ocr_page_count: 60, truncated: false
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "mutool_ocr", page_count: nil, ocr_page_count: nil, truncated: false
        )

        mutool = described_class.new.call.groups.first
        expect(mutool).to include(
          pages_total: 110,
          ocr_pages_total: 110,
          page_count_max: 60,
          over_cap_count: 1,
          truncated_count: 0
        )
      end

      it "returns nil for page_count_max, peak_rss_kb_max, and cpu_ms_total when all values are nil" do
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "native", page_count: nil, ocr_page_count: nil, peak_rss_kb: nil, cpu_ms: nil
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "tesseract", page_count: 2, peak_rss_kb: nil, cpu_ms: nil
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "tesseract", page_count: 4, peak_rss_kb: 24_000, cpu_ms: 450
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          mode: "mutool_ocr", page_count: 1, peak_rss_kb: 0, cpu_ms: 0
        )

        groups = described_class.new.call.groups
        native = groups.find { |g| g[:mode] == "native" }
        tesseract = groups.find { |g| g[:mode] == "tesseract" }
        mutool = groups.find { |g| g[:mode] == "mutool_ocr" }

        expect(native).to include(
          pages_total: 0,
          ocr_pages_total: 0,
          page_count_max: nil,
          peak_rss_kb_max: nil,
          cpu_ms_total: nil
        )
        expect(tesseract).to include(
          peak_rss_kb_max: 24_000,
          cpu_ms_total: 450
        )
        expect(mutool).to include(
          peak_rss_kb_max: 0,
          cpu_ms_total: 0
        )
      end
    end

    context "with extractor filter" do
      before do
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          extractor: "MupdfExtractor", pdf_path: "mupdf.pdf", wall_ms: 5_000
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          extractor: "TestimonyTextExtractor", pdf_path: "testimony.pdf", wall_ms: 200
        )
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(
          extractor: "TestimonyOcrProbe", pdf_path: "probe.pdf", wall_ms: 900
        )
      end

      it "limits both groups and slowest when extractor is known" do
        result = described_class.new(extractor: "TestimonyTextExtractor").call

        expect(result.extractor).to eq("TestimonyTextExtractor")
        expect(result.groups.pluck(:extractor)).to eq(["TestimonyTextExtractor"])
        expect(result.slowest.pluck(:extractor)).to eq(["TestimonyTextExtractor"])
        expect(result.slowest.pluck(:pdf_path)).to eq(["testimony.pdf"])
      end

      it "ignores unknown or blank extractor values and sets result.extractor to nil" do
        unknown = described_class.new(extractor: "UnknownExtractor").call
        blank = described_class.new(extractor: "").call

        expect(unknown.extractor).to be_nil
        expect(unknown.groups.size).to eq(3)
        expect(unknown.slowest.size).to eq(3)
        expect(blank.extractor).to be_nil
        expect(blank.groups.size).to eq(3)
      end
    end

    context "with slowest list" do
      it "returns at most 20 rows ordered by largest wall_ms first with exact keys" do
        created = (1..25).map do |i|
          PdfExtractionMetricsServiceSpecHelpers.create_measurement(
            pdf_path: "doc-#{i}.pdf",
            mode: (i == 25) ? nil : "tesseract",
            outcome: (i == 25) ? "timed_out" : "succeeded",
            wall_ms: i * 100,
            page_count: (i == 25) ? nil : i,
            ocr_page_count: (i == 25) ? nil : i,
            peak_rss_kb: (i == 25) ? nil : i * 1_000,
            truncated: i == 25
          )
        end

        slowest = described_class.new.call.slowest
        expected_keys = %i[
          id extractor pdf_path mode outcome wall_ms page_count ocr_page_count peak_rss_kb truncated created_at
        ]

        expect(slowest.size).to eq(20)
        expect(slowest.pluck(:wall_ms)).to eq((6..25).to_a.reverse.map { |i| i * 100 })

        slowest.each do |entry|
          expect(entry.keys).to match_array(expected_keys)
        end

        top_record = created.last
        expect(slowest.first).to eq(
          id: top_record&.id,
          extractor: "MupdfExtractor",
          pdf_path: "doc-25.pdf",
          mode: nil,
          outcome: "timed_out",
          wall_ms: 2_500,
          page_count: nil,
          ocr_page_count: nil,
          peak_rss_kb: nil,
          truncated: true,
          created_at: top_record&.created_at
        )
      end
    end

    context "with query count" do
      it "keeps SQL query count constant regardless of the number of groups" do
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(extractor: "MupdfExtractor", mode: "native")
        one_group_queries = PdfExtractionMetricsServiceSpecHelpers.count_sql_queries do
          described_class.new.call
        end

        PdfExtractionMetricsServiceSpecHelpers.create_measurement(extractor: "MupdfExtractor", mode: "mutool_ocr")
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(extractor: "MupdfExtractor", mode: "tesseract")
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(extractor: "MupdfExtractor", mode: nil)
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(extractor: "TestimonyTextExtractor", mode: "native")
        PdfExtractionMetricsServiceSpecHelpers.create_measurement(extractor: "TestimonyOcrProbe", mode: "mutool_ocr")

        six_group_queries = PdfExtractionMetricsServiceSpecHelpers.count_sql_queries do
          described_class.new.call
        end

        expect(one_group_queries).to be <= 2
        expect(six_group_queries).to eq(one_group_queries)
      end
    end
  end
end
