# frozen_string_literal: true

require "net/http"
require "rails_helper"

# == Schema Information
#
# Table name: pdf_extraction_measurements
# Database name: primary
#
#  id                  :integer          not null, primary key
#  cpu_ms              :integer
#  error               :string(300)
#  extractor           :string           not null
#  mode                :string
#  native_ms           :integer
#  ocr_ms              :integer
#  ocr_page_count      :integer
#  outcome             :string           not null
#  page_count          :integer
#  pdf_path            :string           not null
#  peak_rss_kb         :integer
#  render_ms           :integer
#  service_duration_ms :integer
#  service_wait_ms     :integer
#  text_chars          :integer
#  truncated           :boolean          default(FALSE), not null
#  wall_ms             :integer          not null
#  created_at          :datetime         not null
#
# Indexes
#
#  index_pdf_extraction_measurements_on_created_at                (created_at)
#  index_pdf_extraction_measurements_on_extractor_and_created_at  (extractor,created_at)
#
module PdfExtractionMeasurementSpecHelpers
  def self.valid_attributes(**overrides)
    {
      extractor: "MupdfExtractor",
      pdf_path: "/rails/storage/legislation/bills/raw/baltimore/24-0001/bill.pdf",
      outcome: "succeeded",
      mode: "native",
      wall_ms: 42
    }.merge(overrides)
  end

  def self.extraction_failed_with_cause(cause_error, wrapper_class: MupdfExtractor::ExtractionFailed)
    raise cause_error
  rescue
    begin
      raise wrapper_class, "extraction failed"
    rescue => e
      e
    end
  end
end

RSpec.describe PdfExtractionMeasurement, type: :model do
  describe "validations" do
    it "accepts valid extractor, outcome, mode, and nil mode" do
      described_class::EXTRACTORS.each do |extractor|
        described_class::OUTCOMES.each do |outcome|
          (described_class::MODES + [nil]).each do |mode|
            measurement = described_class.new(
              PdfExtractionMeasurementSpecHelpers.valid_attributes(
                extractor: extractor,
                outcome: outcome,
                mode: mode
              )
            )
            expect(measurement).to be_valid
          end
        end
      end
    end

    it "rejects an unknown extractor" do
      measurement = described_class.new(
        PdfExtractionMeasurementSpecHelpers.valid_attributes(extractor: "UnknownExtractor")
      )

      expect(measurement).not_to be_valid
      expect(measurement.errors[:extractor]).to be_present
    end

    it "rejects an unknown outcome" do
      measurement = described_class.new(
        PdfExtractionMeasurementSpecHelpers.valid_attributes(outcome: "cancelled")
      )

      expect(measurement).not_to be_valid
      expect(measurement.errors[:outcome]).to be_present
    end

    it "rejects an unknown or blank mode" do
      unknown_mode = described_class.new(
        PdfExtractionMeasurementSpecHelpers.valid_attributes(mode: "pdf_reader")
      )
      blank_mode = described_class.new(
        PdfExtractionMeasurementSpecHelpers.valid_attributes(mode: "")
      )

      expect(unknown_mode).not_to be_valid
      expect(unknown_mode.errors[:mode]).to be_present
      expect(blank_mode).not_to be_valid
      expect(blank_mode.errors[:mode]).to be_present
    end

    it "rejects error longer than 300 characters" do
      measurement = described_class.new(
        PdfExtractionMeasurementSpecHelpers.valid_attributes(error: "e" * 301)
      )

      expect(measurement).not_to be_valid
      expect(measurement.errors[:error]).to be_present
    end

    it "defaults truncated to false and sets created_at without updated_at" do
      measurement = described_class.create!(
        PdfExtractionMeasurementSpecHelpers.valid_attributes(pdf_path: "bills/raw/baltimore/24-0001/bill.pdf")
      )

      expect(measurement.truncated).to be(false)
      expect(measurement.created_at).to be_present
      expect(described_class.column_names).not_to include("updated_at")
    end
  end

  describe ".relative_pdf_path" do
    it "returns the path relative to Legislation::Paths.root for a String or Pathname under it" do
      with_app_config(:legislation, legislation_root: "/rails/storage/legislation") do
        expect(
          described_class.relative_pdf_path("/rails/storage/legislation/attachments/baltimore/attachment-12.pdf")
        ).to eq("attachments/baltimore/attachment-12.pdf")

        expect(
          described_class.relative_pdf_path(Pathname.new("/rails/storage/legislation/bills/raw/baltimore/24-0001/bill.pdf"))
        ).to eq("bills/raw/baltimore/24-0001/bill.pdf")
      end
    end

    it "returns the basename for a path outside Legislation::Paths.root" do
      with_app_config(:legislation, legislation_root: "/rails/storage/legislation") do
        expect(described_class.relative_pdf_path("/tmp/other/outside.pdf")).to eq("outside.pdf")
        expect(described_class.relative_pdf_path("/rails/storage/legislation_other/sibling.pdf")).to eq("sibling.pdf")
        expect(described_class.relative_pdf_path("/rails/storage/legislation/../other/escaped.pdf")).to eq("escaped.pdf")
      end
    end
  end

  describe ".record" do
    it "creates a row storing pdf_path relative to Legislation::Paths.root when under it and basename outside it" do
      with_app_config(:legislation, legislation_root: "/rails/storage/legislation") do
        inside = described_class.record(
          **PdfExtractionMeasurementSpecHelpers.valid_attributes(
            pdf_path: "/rails/storage/legislation/attachments/baltimore/attachment-99.pdf",
            text_chars: 1_234,
            truncated: false
          )
        )
        outside = described_class.record(
          **PdfExtractionMeasurementSpecHelpers.valid_attributes(
            extractor: "TestimonyTextExtractor",
            pdf_path: "/var/tmp/scratch/sample.pdf",
            mode: nil
          )
        )

        expect(inside).to be_persisted
        expect(inside&.pdf_path).to eq("attachments/baltimore/attachment-99.pdf")
        expect(inside&.text_chars).to eq(1_234)
        expect(outside).to be_persisted
        expect(outside&.pdf_path).to eq("sample.pdf")
        expect(outside&.mode).to be_nil
      end
    end

    it "cuts error to 300 characters" do
      with_app_config(:legislation, legislation_root: "/rails/storage/legislation") do
        long_error = "x" * 500
        measurement = described_class.record(
          **PdfExtractionMeasurementSpecHelpers.valid_attributes(
            outcome: "failed",
            error: long_error
          )
        )

        expect(measurement).to be_persisted
        expect(measurement&.error).to eq("x" * 300)
        expect(measurement&.error&.length).to eq(300)
      end
    end

    it "returns nil, writes nothing, and logs pdf_extraction_measurement.record_failed when attributes are invalid" do
      allow(SwayLogging).to receive(:warn)

      result = nil #: PdfExtractionMeasurement?
      expect do
        result = described_class.record(
          **PdfExtractionMeasurementSpecHelpers.valid_attributes(extractor: "UnknownExtractor")
        )
      end.not_to change(described_class, :count)

      expect(result).to be_nil
      expect(SwayLogging).to have_received(:warn).with(
        "pdf_extraction_measurement.record_failed",
        error_class: "ActiveRecord::RecordInvalid"
      )
    end

    it "returns nil, writes nothing, and logs pdf_extraction_measurement.record_failed when create raises" do
      allow(SwayLogging).to receive(:warn)
      allow(described_class).to receive(:create!).and_raise(ActiveRecord::StatementInvalid, "SQLite3::BusyException")

      result = nil #: PdfExtractionMeasurement?
      expect do
        result = described_class.record(
          **PdfExtractionMeasurementSpecHelpers.valid_attributes
        )
      end.not_to change(described_class, :count)

      expect(result).to be_nil
      expect(SwayLogging).to have_received(:warn).with(
        "pdf_extraction_measurement.record_failed",
        error_class: "ActiveRecord::StatementInvalid"
      )
    end
  end

  describe ".attributes_from_service_stats" do
    it "maps every stats key to its column, turns page_count 0 into nil, and ignores unknown keys and timed_out" do
      stats = {
        "mode" => "tesseract",
        "wait_ms" => 15,
        "duration_ms" => 1_240,
        "native_ms" => 10,
        "render_ms" => 230,
        "ocr_ms" => 990,
        "page_count" => 8,
        "ocr_page_count" => 8,
        "cpu_ms" => 2_100,
        "peak_rss_kb" => 98_304,
        "timed_out" => true,
        "unexpected" => "ignored"
      }

      expect(described_class.attributes_from_service_stats(stats)).to eq(
        mode: "tesseract",
        service_wait_ms: 15,
        service_duration_ms: 1_240,
        native_ms: 10,
        render_ms: 230,
        ocr_ms: 990,
        page_count: 8,
        ocr_page_count: 8,
        cpu_ms: 2_100,
        peak_rss_kb: 98_304
      )

      expect(
        described_class.attributes_from_service_stats("page_count" => 0, "ocr_page_count" => 0)
      ).to eq(page_count: nil, ocr_page_count: 0)
    end

    it "accepts symbol keys and returns an empty hash for nil or non-Hash values" do
      expect(
        described_class.attributes_from_service_stats(mode: "native", wait_ms: 0, duration_ms: 12, page_count: 0)
      ).to eq(mode: "native", service_wait_ms: 0, service_duration_ms: 12, page_count: nil)

      expect(described_class.attributes_from_service_stats(nil)).to eq({})
      expect(described_class.attributes_from_service_stats("not a hash")).to eq({})
    end
  end

  describe ".outcome_for" do
    it "returns succeeded when error is nil" do
      expect(described_class.outcome_for(error: nil, stats: nil)).to eq("succeeded")
      expect(described_class.outcome_for(error: nil, stats: {"timed_out" => false})).to eq("succeeded")
    end

    it "returns timed_out when stats timed_out is true" do
      error = MupdfExtractor::ExtractionFailed.new("remote pdf extractor failed (HTTP 500): deadline")

      expect(described_class.outcome_for(error: error, stats: {"timed_out" => true})).to eq("timed_out")
      expect(described_class.outcome_for(error: error, stats: {timed_out: true})).to eq("timed_out")
    end

    it "returns timed_out for a bare Net::ReadTimeout or Sway::Subprocess::TimedOut" do
      expect(described_class.outcome_for(error: Net::ReadTimeout.new, stats: nil)).to eq("timed_out")
      expect(described_class.outcome_for(error: Sway::Subprocess::TimedOut.new("killed"), stats: nil)).to eq("timed_out")
    end

    it "returns timed_out for an ExtractionFailed whose cause is Net::ReadTimeout or Sway::Subprocess::TimedOut" do
      read_timeout_wrapped = PdfExtractionMeasurementSpecHelpers.extraction_failed_with_cause(
        Net::ReadTimeout.new,
        wrapper_class: MupdfExtractor::ExtractionFailed
      )
      subprocess_timeout_wrapped = PdfExtractionMeasurementSpecHelpers.extraction_failed_with_cause(
        Sway::Subprocess::TimedOut.new("exceeded 300s"),
        wrapper_class: TestimonyTextExtractor::ExtractionFailed
      )

      expect(described_class.outcome_for(error: read_timeout_wrapped, stats: nil)).to eq("timed_out")
      expect(described_class.outcome_for(error: subprocess_timeout_wrapped, stats: nil)).to eq("timed_out")
    end

    it "returns failed for Net::OpenTimeout, ExtractionFailed with another cause, and other errors" do
      open_timeout_wrapped = PdfExtractionMeasurementSpecHelpers.extraction_failed_with_cause(
        Net::OpenTimeout.new,
        wrapper_class: MupdfExtractor::ExtractionFailed
      )
      enoent_wrapped = PdfExtractionMeasurementSpecHelpers.extraction_failed_with_cause(
        Errno::ENOENT.new("mutool", 2),
        wrapper_class: TestimonyTextExtractor::ExtractionFailed
      )

      expect(described_class.outcome_for(error: Net::OpenTimeout.new, stats: nil)).to eq("failed")
      expect(described_class.outcome_for(error: open_timeout_wrapped, stats: nil)).to eq("failed")
      expect(described_class.outcome_for(error: enoent_wrapped, stats: nil)).to eq("failed")
      expect(described_class.outcome_for(error: RuntimeError.new("boom"), stats: {"timed_out" => false})).to eq("failed")
    end
  end
end
