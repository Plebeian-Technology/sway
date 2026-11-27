# frozen_string_literal: true

require "rails_helper"
require "rake"
require "tmpdir"

module TestimonyOcrProbeSpecHelpers
  extend EnvHelpers

  NO_TEXT_LAYER_ERROR = "extraction produced no text layer (no OCR attempted)"
  EXTRACTOR_URL = "http://pdf-extractor.test:8085"
  EXTRACT_ENDPOINT = "#{EXTRACTOR_URL}/extract"

  def self.with_probe_environment(pdf_extractor_url: EXTRACTOR_URL)
    locale = FactoryBot.create(:sway_locale, :baltimore)
    root = Dir.mktmpdir("testimony-ocr-probe-")
    begin
      with_app_config(:legislation, legislation_root: root, pdf_extractor_url: pdf_extractor_url) do
        yield root, locale
      end
    ensure
      FileUtils.rm_rf(root)
    end
  end

  def self.write_pdf(locale:, attachment_id:)
    dir = Legislation::Paths.attachment_dir(sway_locale: locale.name)
    FileUtils.mkdir_p(dir)
    path = dir.join("attachment-#{attachment_id}.pdf")
    File.binwrite(path, "%PDF-1.4\n1 0 obj << /Type /Catalog >> endobj\n%%EOF\n")
    path.to_s
  end

  def self.failed_no_text_entry(attachment_id:, filename: "letter-#{attachment_id}.pdf")
    {
      "filename" => filename,
      "attachment_id" => attachment_id.to_s,
      "download_status" => "succeeded",
      "extraction_status" => "extraction_failed",
      "error" => NO_TEXT_LAYER_ERROR
    }
  end

  def self.create_provisioning(locale:, entries:, archived: false)
    bill = FactoryBot.create(:bill, sway_locale: locale)
    provisioning = FactoryBot.create(:bill_llm_provisioning, bill: bill, testimony_attachments: entries)
    bill.update_column(:archived_at, Time.current) if archived
    provisioning
  end

  def self.capture_task_output(rake_task)
    output = StringIO.new
    previous_stdout = $stdout
    begin
      $stdout = output
      rake_task.invoke
    ensure
      $stdout = previous_stdout
    end
    output.string
  end
end

RSpec.describe "sway:testimony_ocr_probe" do
  include EnvHelpers

  let(:task) { Rake::Task["sway:testimony_ocr_probe"] }

  before(:all) do
    Rails.application.load_tasks unless Rake::Task.task_defined?("sway:testimony_ocr_probe")
  end

  before do
    task.reenable
  end

  it "aborts when pdf_extractor_url is blank" do
    with_app_config(:legislation, pdf_extractor_url: nil) do
      expect { task.invoke }.to raise_error(SystemExit, /pdf_extractor_url/i)
    end

    task.reenable

    with_app_config(:legislation, pdf_extractor_url: "   ") do
      expect { task.invoke }.to raise_error(SystemExit, /pdf_extractor_url/i)
    end

    expect(PdfExtractionMeasurement.count).to eq(0)
  end

  it "aborts when LIMIT is not a positive integer" do
    with_app_config(:legislation, pdf_extractor_url: TestimonyOcrProbeSpecHelpers::EXTRACTOR_URL) do
      with_env("LIMIT" => "0") do
        expect { task.invoke }.to raise_error(SystemExit, /LIMIT/i)
      end

      task.reenable

      with_env("LIMIT" => "abc") do
        expect { task.invoke }.to raise_error(SystemExit, /LIMIT/i)
      end
    end
  end

  it "probes only extraction_failed entries with the no-text-layer error, deduplicates shared files, and skips missing PDFs" do
    TestimonyOcrProbeSpecHelpers.with_probe_environment do |_root, locale|
      shared_pdf = TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "101")
      TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "102")
      TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "103")

      TestimonyOcrProbeSpecHelpers.create_provisioning(
        locale: locale,
        entries: [
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "101"),
          {
            "filename" => "native.pdf",
            "attachment_id" => "102",
            "download_status" => "succeeded",
            "extraction_status" => "succeeded",
            "error" => nil
          },
          {
            "filename" => "other_error.pdf",
            "attachment_id" => "103",
            "download_status" => "succeeded",
            "extraction_status" => "extraction_failed",
            "error" => "remote pdf extractor failed (HTTP 500): mutool failed"
          },
          {
            "filename" => "(summary row)",
            "download_status" => "not_attempted",
            "extraction_status" => "not_attempted",
            "error" => "no text"
          }
        ]
      )
      TestimonyOcrProbeSpecHelpers.create_provisioning(
        locale: locale,
        entries: [
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "101"),
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "104")
        ]
      )

      captured_bodies = [] #: Array[Hash[String, untyped]]
      stub_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)
        .to_return { |req|
          captured_bodies << JSON.parse(req.body)
          {
            status: 200,
            headers: {"Content-Type" => "application/json"},
            body: {
              text: "Scanned testimony text",
              ocr_used: true,
              truncated: false,
              stats: {
                mode: "tesseract",
                wait_ms: 4,
                duration_ms: 910,
                native_ms: 15,
                render_ms: 210,
                ocr_ms: 685,
                page_count: 2,
                ocr_page_count: 2,
                cpu_ms: 1450,
                peak_rss_kb: 84_000,
                timed_out: false
              }
            }.to_json
          }
        }

      output = TestimonyOcrProbeSpecHelpers.capture_task_output(task)

      expect(captured_bodies).to eq([{"pdf_path" => shared_pdf}])
      expect(captured_bodies.first).not_to have_key("disable_ocr")
      expect(PdfExtractionMeasurement.count).to eq(1)

      row = PdfExtractionMeasurement.last!
      expect(row.extractor).to eq("TestimonyOcrProbe")
      expect(row.pdf_path).to eq("attachments/#{locale.name}/attachment-101.pdf")
      expect(row.outcome).to eq("succeeded")
      expect(row.mode).to eq("tesseract")
      expect(row.text_chars).to eq("Scanned testimony text".length)
      expect(row.truncated).to be(false)

      expect(output).to include(
        "probed=1 succeeded=1 failed=0 timed_out=0 skipped_missing=1 skipped_no_locale=0 skipped_already_probed=0 stopped_early=none"
      )
    end
  end

  it "skips PDFs with any TestimonyOcrProbe row unless RETRY_FAILED is 1, which re-probes one whose only row is failed" do
    TestimonyOcrProbeSpecHelpers.with_probe_environment do |_root, locale|
      pdf_succeeded = TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "201")
      pdf_timed_out = TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "202")
      pdf_failed = TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "203")

      PdfExtractionMeasurement.record(
        extractor: "TestimonyOcrProbe",
        pdf_path: pdf_succeeded,
        outcome: "succeeded",
        wall_ms: 120
      )
      PdfExtractionMeasurement.record(
        extractor: "TestimonyOcrProbe",
        pdf_path: pdf_timed_out,
        outcome: "timed_out",
        wall_ms: 300_000
      )
      PdfExtractionMeasurement.record(
        extractor: "TestimonyOcrProbe",
        pdf_path: pdf_failed,
        outcome: "failed",
        wall_ms: 50,
        error: "HTTP 500"
      )
      PdfExtractionMeasurement.record(
        extractor: "TestimonyTextExtractor",
        pdf_path: pdf_failed,
        outcome: "succeeded",
        wall_ms: 10
      )

      TestimonyOcrProbeSpecHelpers.create_provisioning(
        locale: locale,
        entries: [
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "201"),
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "202"),
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "203")
        ]
      )

      stub = stub_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)
        .with(body: {pdf_path: pdf_failed}.to_json)
        .to_return(
          status: 200,
          headers: {"Content-Type" => "application/json"},
          body: {text: "Reprobed text", ocr_used: true, truncated: false, stats: {mode: "tesseract"}}.to_json
        )

      default_output = with_env("RETRY_FAILED" => "true") do
        TestimonyOcrProbeSpecHelpers.capture_task_output(task)
      end

      expect(stub).not_to have_been_requested
      expect(default_output).to include(
        "probed=0 succeeded=0 failed=0 timed_out=0 skipped_missing=0 skipped_no_locale=0 skipped_already_probed=3 stopped_early=none remaining=0"
      )

      task.reenable

      output = with_env("RETRY_FAILED" => "1") do
        TestimonyOcrProbeSpecHelpers.capture_task_output(task)
      end

      expect(stub).to have_been_requested.once
      expect(PdfExtractionMeasurement.where(extractor: "TestimonyOcrProbe", pdf_path: PdfExtractionMeasurement.relative_pdf_path(pdf_failed)).count).to eq(2)
      expect(output).to include(
        "probed=1 succeeded=1 failed=0 timed_out=0 skipped_missing=0 skipped_no_locale=0 skipped_already_probed=2 stopped_early=none"
      )
    end
  end

  it "stops without recording when the service refuses the connection or open times out" do
    TestimonyOcrProbeSpecHelpers.with_probe_environment do |_root, locale|
      pdf_one = TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "301")
      pdf_two = TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "302")

      TestimonyOcrProbeSpecHelpers.create_provisioning(
        locale: locale,
        entries: [
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "301"),
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "302")
        ]
      )

      stub_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)
        .to_raise(Errno::ECONNREFUSED)

      output = TestimonyOcrProbeSpecHelpers.capture_task_output(task)

      expect(a_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)).to have_been_made.once
      expect(PdfExtractionMeasurement.count).to eq(0)
      expect(output).to include("unreachable")
      expect(output).to include(
        "probed=0 succeeded=0 failed=0 timed_out=0 skipped_missing=0 skipped_no_locale=0 skipped_already_probed=0 stopped_early=unreachable_service"
      )

      task.reenable
      WebMock.reset!

      stub_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)
        .with(body: {pdf_path: pdf_one}.to_json)
        .to_return(
          status: 200,
          headers: {"Content-Type" => "application/json"},
          body: {text: "ok", ocr_used: true, truncated: false, stats: {mode: "tesseract"}}.to_json
        )
      stub_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)
        .with(body: {pdf_path: pdf_two}.to_json)
        .to_raise(Net::OpenTimeout)

      second_output = TestimonyOcrProbeSpecHelpers.capture_task_output(task)

      expect(a_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)).to have_been_made.twice
      expect(PdfExtractionMeasurement.count).to eq(1)
      expect(second_output).to include(
        "probed=1 succeeded=1 failed=0 timed_out=0 skipped_missing=0 skipped_no_locale=0 skipped_already_probed=0 stopped_early=unreachable_service"
      )
    end
  end

  it "skips and counts an entry whose bill has no sway_locale" do
    TestimonyOcrProbeSpecHelpers.with_probe_environment do |_root, locale|
      pdf_live = TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "401")

      TestimonyOcrProbeSpecHelpers.create_provisioning(
        locale: locale,
        archived: true,
        entries: [TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "400")]
      )
      TestimonyOcrProbeSpecHelpers.create_provisioning(
        locale: locale,
        entries: [TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "401")]
      )

      stub_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)
        .with(body: {pdf_path: pdf_live}.to_json)
        .to_return(
          status: 200,
          headers: {"Content-Type" => "application/json"},
          body: {text: "hello", ocr_used: true, truncated: false, stats: {mode: "tesseract"}}.to_json
        )

      output = TestimonyOcrProbeSpecHelpers.capture_task_output(task)

      expect(PdfExtractionMeasurement.count).to eq(1)
      expect(output).to include(
        "probed=1 succeeded=1 failed=0 timed_out=0 skipped_missing=0 skipped_no_locale=1 skipped_already_probed=0 stopped_early=none"
      )
    end
  end

  it "stops before the next probe when an active LegislationPipelineRun exists" do
    TestimonyOcrProbeSpecHelpers.with_probe_environment do |_root, locale|
      pdf_one = TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "501")
      TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "502")

      TestimonyOcrProbeSpecHelpers.create_provisioning(
        locale: locale,
        entries: [
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "501"),
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "502")
        ]
      )

      create(:legislation_pipeline_run, :completed)

      stub_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)
        .with(body: {pdf_path: pdf_one}.to_json)
        .to_return { |_req|
          create(:legislation_pipeline_run, :running)
          {
            status: 200,
            headers: {"Content-Type" => "application/json"},
            body: {text: "first ok", ocr_used: true, truncated: false, stats: {mode: "tesseract"}}.to_json
          }
        }

      output = TestimonyOcrProbeSpecHelpers.capture_task_output(task)

      expect(a_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)).to have_been_made.once
      expect(PdfExtractionMeasurement.count).to eq(1)
      expect(output).to include("active")
      expect(output).to include(
        "probed=1 succeeded=1 failed=0 timed_out=0 skipped_missing=0 skipped_no_locale=0 skipped_already_probed=0 stopped_early=active_pipeline_run"
      )

      task.reenable
      WebMock.reset!

      second_output = TestimonyOcrProbeSpecHelpers.capture_task_output(task)

      expect(a_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)).not_to have_been_made
      expect(PdfExtractionMeasurement.count).to eq(1)
      expect(second_output).to include(
        "probed=0 succeeded=0 failed=0 timed_out=0 skipped_missing=0 skipped_no_locale=0 skipped_already_probed=1 stopped_early=active_pipeline_run"
      )
    end
  end

  it "records stats on success, timed_out on stats.timed_out true, failed on 500, and connection-closed error on EOFError and ECONNRESET" do
    TestimonyOcrProbeSpecHelpers.with_probe_environment do |_root, locale|
      pdf_ok = TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "601")
      pdf_timed_out = TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "602")
      pdf_failed = TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "603")
      pdf_eof = TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "604")
      pdf_reset = TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "605")
      pdf_read_timeout = TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "606")

      TestimonyOcrProbeSpecHelpers.create_provisioning(
        locale: locale,
        entries: [
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "601"),
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "602"),
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "603"),
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "604"),
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "605"),
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "606")
        ]
      )

      stub_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)
        .with(body: {pdf_path: pdf_ok}.to_json)
        .to_return(
          status: 200,
          headers: {"Content-Type" => "application/json"},
          body: {
            text: "A" * 123,
            ocr_used: true,
            truncated: true,
            stats: {
              mode: "tesseract",
              wait_ms: 11,
              duration_ms: 4200,
              native_ms: 8,
              render_ms: 600,
              ocr_ms: 3590,
              page_count: 60,
              ocr_page_count: 50,
              cpu_ms: 7800,
              peak_rss_kb: 110_000,
              timed_out: false
            }
          }.to_json
        )

      stub_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)
        .with(body: {pdf_path: pdf_timed_out}.to_json)
        .to_return(
          status: 500,
          headers: {"Content-Type" => "application/json"},
          body: {
            error: "tesseract failed on page 19 (err: context deadline exceeded)",
            stats: {
              mode: "tesseract",
              wait_ms: 0,
              duration_ms: 300_002,
              native_ms: 10,
              render_ms: 900,
              ocr_ms: 299_000,
              page_count: 42,
              ocr_page_count: 18,
              cpu_ms: 412_000,
              peak_rss_kb: 128_000,
              timed_out: true
            }
          }.to_json
        )

      stub_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)
        .with(body: {pdf_path: pdf_failed}.to_json)
        .to_return(
          status: 500,
          headers: {"Content-Type" => "application/json"},
          body: {
            error: "mutool png render failed",
            stats: {mode: "tesseract", wait_ms: 2, duration_ms: 40, native_ms: 12, page_count: 0, ocr_page_count: 0, timed_out: false}
          }.to_json
        )

      stub_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)
        .with(body: {pdf_path: pdf_eof}.to_json)
        .to_raise(EOFError.new("end of file reached"))

      stub_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)
        .with(body: {pdf_path: pdf_reset}.to_json)
        .to_raise(Errno::ECONNRESET)

      stub_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)
        .with(body: {pdf_path: pdf_read_timeout}.to_json)
        .to_raise(Net::ReadTimeout)

      expect(Net::HTTP).to receive(:start).with(
        "pdf-extractor.test",
        8085,
        use_ssl: false,
        open_timeout: 5,
        read_timeout: 330
      ).exactly(6).times.and_call_original

      output = TestimonyOcrProbeSpecHelpers.capture_task_output(task)

      expect(PdfExtractionMeasurement.count).to eq(6)

      ok_row = PdfExtractionMeasurement.find_by!(pdf_path: PdfExtractionMeasurement.relative_pdf_path(pdf_ok))
      expect(ok_row.extractor).to eq("TestimonyOcrProbe")
      expect(ok_row.outcome).to eq("succeeded")
      expect(ok_row.mode).to eq("tesseract")
      expect(ok_row.service_wait_ms).to eq(11)
      expect(ok_row.service_duration_ms).to eq(4200)
      expect(ok_row.native_ms).to eq(8)
      expect(ok_row.render_ms).to eq(600)
      expect(ok_row.ocr_ms).to eq(3590)
      expect(ok_row.page_count).to eq(60)
      expect(ok_row.ocr_page_count).to eq(50)
      expect(ok_row.cpu_ms).to eq(7800)
      expect(ok_row.peak_rss_kb).to eq(110_000)
      expect(ok_row.truncated).to be(true)
      expect(ok_row.text_chars).to eq(123)
      expect(ok_row.wall_ms).to be >= 0
      expect(ok_row.error).to be_nil

      timed_out_row = PdfExtractionMeasurement.find_by!(pdf_path: PdfExtractionMeasurement.relative_pdf_path(pdf_timed_out))
      expect(timed_out_row.outcome).to eq("timed_out")
      expect(timed_out_row.page_count).to eq(42)
      expect(timed_out_row.ocr_page_count).to eq(18)
      expect(timed_out_row.error).to include("HTTP 500")

      failed_row = PdfExtractionMeasurement.find_by!(pdf_path: PdfExtractionMeasurement.relative_pdf_path(pdf_failed))
      expect(failed_row.outcome).to eq("failed")
      expect(failed_row.page_count).to be_nil
      expect(failed_row.error).to include("HTTP 500")

      eof_row = PdfExtractionMeasurement.find_by!(pdf_path: PdfExtractionMeasurement.relative_pdf_path(pdf_eof))
      expect(eof_row.outcome).to eq("failed")
      expect(eof_row.error).to match(/\Aconnection closed after \d+ s\z/)

      reset_row = PdfExtractionMeasurement.find_by!(pdf_path: PdfExtractionMeasurement.relative_pdf_path(pdf_reset))
      expect(reset_row.outcome).to eq("failed")
      expect(reset_row.error).to match(/\Aconnection closed after \d+ s\z/)

      read_timeout_row = PdfExtractionMeasurement.find_by!(pdf_path: PdfExtractionMeasurement.relative_pdf_path(pdf_read_timeout))
      expect(read_timeout_row.outcome).to eq("timed_out")
      expect(read_timeout_row.error).to include("timed out")

      expect(output).to include(
        "probed=6 succeeded=1 failed=3 timed_out=2 skipped_missing=0 skipped_no_locale=0 skipped_already_probed=0 stopped_early=none"
      )
    end
  end

  it "stops after LIMIT probes" do
    TestimonyOcrProbeSpecHelpers.with_probe_environment do |_root, locale|
      TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "701")
      TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "702")
      TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "703")

      TestimonyOcrProbeSpecHelpers.create_provisioning(
        locale: locale,
        entries: [
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "701"),
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "702"),
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "703")
        ]
      )

      stub_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)
        .to_return(
          status: 200,
          headers: {"Content-Type" => "application/json"},
          body: {text: "probe body", ocr_used: true, truncated: false, stats: {mode: "tesseract"}}.to_json
        )

      output = with_env("LIMIT" => "2") do
        TestimonyOcrProbeSpecHelpers.capture_task_output(task)
      end

      expect(a_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)).to have_been_made.twice
      expect(PdfExtractionMeasurement.count).to eq(2)
      expect(output).to include(
        "probed=2 succeeded=2 failed=0 timed_out=0 skipped_missing=0 skipped_no_locale=0 skipped_already_probed=0 stopped_early=none"
      )
    end
  end

  it "moves past scans whose only rows are failed so a second LIMIT batch probes the next new scan" do
    TestimonyOcrProbeSpecHelpers.with_probe_environment do |_root, locale|
      pdf_first = TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "901")
      pdf_second = TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "902")
      pdf_new = TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "903")

      TestimonyOcrProbeSpecHelpers.create_provisioning(
        locale: locale,
        entries: [
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "901"),
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "902"),
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "903")
        ]
      )

      [pdf_first, pdf_second].each do |pdf_path|
        stub_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)
          .with(body: {pdf_path: pdf_path}.to_json)
          .to_return(
            status: 500,
            headers: {"Content-Type" => "application/json"},
            body: {error: "mutool png render produced no pages"}.to_json
          )
      end
      new_scan_stub = stub_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)
        .with(body: {pdf_path: pdf_new}.to_json)
        .to_return(
          status: 200,
          headers: {"Content-Type" => "application/json"},
          body: {text: "new scan", ocr_used: true, truncated: false, stats: {mode: "tesseract"}}.to_json
        )

      first_output = with_env("LIMIT" => "2") do
        TestimonyOcrProbeSpecHelpers.capture_task_output(task)
      end

      expect(first_output).to include(
        "probed=2 succeeded=0 failed=2 timed_out=0 skipped_missing=0 skipped_no_locale=0 skipped_already_probed=0 stopped_early=none remaining=1"
      )

      task.reenable

      second_output = with_env("LIMIT" => "2") do
        TestimonyOcrProbeSpecHelpers.capture_task_output(task)
      end

      expect(new_scan_stub).to have_been_requested.once
      expect(a_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)).to have_been_made.times(3)
      expect(second_output).to include(
        "probed=1 succeeded=1 failed=0 timed_out=0 skipped_missing=0 skipped_no_locale=0 skipped_already_probed=2 stopped_early=none remaining=0"
      )
    end
  end

  it "reports remaining eligible scans once per file across a run that stops at LIMIT, counting all-failed scans only when RETRY_FAILED is 1" do
    TestimonyOcrProbeSpecHelpers.with_probe_environment do |_root, locale|
      TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "1001")
      TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "1002")
      pdf_failed_before = TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "1005")

      PdfExtractionMeasurement.record(
        extractor: "TestimonyOcrProbe",
        pdf_path: pdf_failed_before,
        outcome: "failed",
        wall_ms: 50,
        error: "HTTP 422"
      )

      TestimonyOcrProbeSpecHelpers.create_provisioning(
        locale: locale,
        entries: [
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "1002"),
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "1001"),
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "1003"),
          TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "1005")
        ]
      )
      TestimonyOcrProbeSpecHelpers.create_provisioning(
        locale: locale,
        entries: [TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "1001")]
      )
      TestimonyOcrProbeSpecHelpers.create_provisioning(
        locale: locale,
        archived: true,
        entries: [TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "1004")]
      )

      stub_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)
        .to_return(
          status: 200,
          headers: {"Content-Type" => "application/json"},
          body: {text: "probe body", ocr_used: true, truncated: false, stats: {mode: "tesseract"}}.to_json
        )

      first_output = with_env("LIMIT" => "1") do
        TestimonyOcrProbeSpecHelpers.capture_task_output(task)
      end

      expect(first_output).to include("probed=1 ")
      expect(first_output).to end_with("stopped_early=none remaining=1\n")

      task.reenable

      second_output = with_env("LIMIT" => "1", "RETRY_FAILED" => "1") do
        TestimonyOcrProbeSpecHelpers.capture_task_output(task)
      end

      expect(second_output).to include("probed=1 ")
      expect(second_output).to end_with("stopped_early=none remaining=1\n")
      expect(a_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT).with(body: {pdf_path: pdf_failed_before}.to_json)).not_to have_been_made
    end
  end

  it "discards extracted text without storing, logging, or printing any sentinel string and never invokes TestimonyTextExtractor or MupdfExtractor" do
    TestimonyOcrProbeSpecHelpers.with_probe_environment do |_root, locale|
      TestimonyOcrProbeSpecHelpers.write_pdf(locale: locale, attachment_id: "801")
      TestimonyOcrProbeSpecHelpers.create_provisioning(
        locale: locale,
        entries: [TestimonyOcrProbeSpecHelpers.failed_no_text_entry(attachment_id: "801")]
      )

      sentinel = "CONFIDENTIAL_CONSTITUENT_TESTIMONY_SENTINEL_801"
      stub_request(:post, TestimonyOcrProbeSpecHelpers::EXTRACT_ENDPOINT)
        .to_return(
          status: 200,
          headers: {"Content-Type" => "application/json"},
          body: {
            text: "Dear Council, #{sentinel} please vote yes.",
            ocr_used: true,
            truncated: false,
            stats: {mode: "tesseract", page_count: 1, ocr_page_count: 1}
          }.to_json
        )

      allow(TestimonyTextExtractor).to receive(:new).and_call_original
      allow(MupdfExtractor).to receive(:new).and_call_original

      log_buffer = StringIO.new
      previous_logger = Rails.logger
      output = ""
      begin
        Rails.logger = ActiveSupport::Logger.new(log_buffer)
        output = TestimonyOcrProbeSpecHelpers.capture_task_output(task)
      ensure
        Rails.logger = previous_logger
      end

      expect(TestimonyTextExtractor).not_to have_received(:new)
      expect(MupdfExtractor).not_to have_received(:new)
      expect(output).not_to include(sentinel)
      expect(log_buffer.string).not_to include(sentinel)

      row_values = PdfExtractionMeasurement.all.flat_map { |row| row.attributes.values.map(&:to_s) }
      expect(row_values.any? { |value| value.include?(sentinel) }).to be(false)
    end
  end
end
