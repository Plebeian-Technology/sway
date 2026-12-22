# frozen_string_literal: true

require "net/http"
require "rails_helper"

# Specs for TestimonyTextExtractor. Narrower than mupdf_extractor_spec.rb —
# no OCR fixtures, no TESSDATA_PREFIX setup. One mutool call in; text or
# ExtractionFailed out.
RSpec.describe TestimonyTextExtractor do
  describe "#call" do
    it "returns mutool stdout on success" do
      pdf_path = "/tmp/testimony_att_1.pdf"
      success = instance_double(Process::Status, success?: true)
      allow(Sway::Subprocess).to receive(:capture3)
        .with("mutool", "draw", "-F", "txt", pdf_path)
        .and_return(["extracted body", "", success])

      result = described_class.new(pdf_path).call

      expect(result).to eq("extracted body")
      expect(Sway::Subprocess).to have_received(:capture3).once
    end

    it "returns an empty string without raising when mutool succeeds with no text layer" do
      pdf_path = "/tmp/testimony_att_scanned.pdf"
      success = instance_double(Process::Status, success?: true)
      allow(Sway::Subprocess).to receive(:capture3)
        .with("mutool", "draw", "-F", "txt", pdf_path)
        .and_return(["", "", success])

      result = described_class.new(pdf_path).call

      expect(result).to eq("")
    end

    it "raises ExtractionFailed with a bounded stderr snippet when mutool exits non-zero" do
      pdf_path = "/tmp/testimony_att_2.pdf"
      failure = instance_double(Process::Status, success?: false, exitstatus: 1)
      allow(Sway::Subprocess).to receive(:capture3)
        .with("mutool", "draw", "-F", "txt", pdf_path)
        .and_return(["", "mutool: cannot open document: no such file", failure])

      expect { described_class.new(pdf_path).call }
        .to raise_error(TestimonyTextExtractor::ExtractionFailed, /mutool failed.*cannot open document/)
    end

    # Named for the bound and can't see it: delete [0, 500] and it stays
    # green. The truncation defends against OutputTooLarge — the error
    # column stays a snippet.
    it "cuts the stderr snippet at 500 characters" do
      pdf_path = "/tmp/testimony_att_flood.pdf"
      failure = instance_double(Process::Status, success?: false, exitstatus: 1)
      allow(Sway::Subprocess).to receive(:capture3)
        .with("mutool", "draw", "-F", "txt", pdf_path)
        .and_return(["", "e" * 5_000, failure])

      expect { described_class.new(pdf_path).call }
        .to raise_error(TestimonyTextExtractor::ExtractionFailed) { |error|
          expect(error.message).to include("e" * 500)
          expect(error.message).not_to include("e" * 501)
        }
    end

    it "invokes Sway::Subprocess.capture3 with 'mutool' as the first positional arg (no shell string)" do
      pdf_path = "/tmp/testimony_att_3.pdf"
      success = instance_double(Process::Status, success?: true)
      allow(Sway::Subprocess).to receive(:capture3).and_return(["body", "", success])

      described_class.new(pdf_path).call

      expect(Sway::Subprocess).to have_received(:capture3)
        .with("mutool", "draw", "-F", "txt", pdf_path)
    end

    # Nothing checks mutool is installed on this path — the extractor skips
    # preflight! — so a missing binary surfaces as Errno::ENOENT. Translating
    # SystemCallError keeps the failure to one attachment.
    it "raises ExtractionFailed, not Errno::ENOENT, when the mutool binary is absent" do
      pdf_path = "/tmp/testimony_att_4.pdf"
      allow(Sway::Subprocess).to receive(:capture3)
        .and_raise(Errno::ENOENT)

      expect { described_class.new(pdf_path).call }
        .to raise_error(TestimonyTextExtractor::ExtractionFailed, /mutool unavailable.*ENOENT/)
    end

    # A malformed PDF that sends mutool spinning used to block fetch_hearings
    # forever, twice over (attempt_extraction retries once). TimedOut needs
    # the same translation SystemCallError gets.
    it "raises ExtractionFailed, not TimedOut, when mutool outruns its deadline" do
      pdf_path = "/tmp/testimony_att_hang.pdf"
      allow(Sway::Subprocess).to receive(:capture3)
        .and_raise(Sway::Subprocess::TimedOut, "mutool exceeded 300s and was killed")

      expect { described_class.new(pdf_path).call }
        .to raise_error(TestimonyTextExtractor::ExtractionFailed, /timed out/i)
    end

    # Sway::Subprocess used to cap runtime but not output SIZE. Now
    # OutputTooLarge needs the same StandardError translation, or an
    # oversized run escapes as a StageError.
    it "raises ExtractionFailed, not OutputTooLarge, when mutool floods its output cap" do
      pdf_path = "/tmp/testimony_att_flood.pdf"
      allow(Sway::Subprocess).to receive(:capture3)
        .and_raise(Sway::Subprocess::OutputTooLarge, "mutool produced more than 262144 bytes on stderr and was killed")

      expect { described_class.new(pdf_path).call }
        .to raise_error(TestimonyTextExtractor::ExtractionFailed, /output too large/i)
    end

    it "raises ExtractionFailed when the mutool binary is not executable" do
      pdf_path = "/tmp/testimony_att_5.pdf"
      allow(Sway::Subprocess).to receive(:capture3)
        .and_raise(Errno::EACCES)

      expect { described_class.new(pdf_path).call }
        .to raise_error(TestimonyTextExtractor::ExtractionFailed, /mutool unavailable.*EACCES/)
    end

    # mutool prints whatever the text layer decodes to; broken encoding gives
    # invalid UTF-8 nobody checked, until a downstream gsub raised
    # ArgumentError. Scrubbed here instead.
    it "scrubs invalid UTF-8 out of mutool stdout while preserving the legible text" do
      pdf_path = "/tmp/testimony_att_bad_bytes.pdf"
      success = instance_double(Process::Status, success?: true)
      invalid = (+"ACME Coalition supports \xC3\x28 the bill.").force_encoding(Encoding::UTF_8)
      expect(invalid.valid_encoding?).to be(false)
      allow(Sway::Subprocess).to receive(:capture3).and_return([invalid, "", success])

      result = described_class.new(pdf_path).call

      expect(result.valid_encoding?).to be(true)
      expect(result).to include("ACME Coalition supports")
      expect(result).to include("the bill.")
      expect { result.gsub(/`{3,}/, "'''") }.not_to raise_error
    end

    it "returns UTF-8 even when the subprocess hands back binary-encoded stdout" do
      pdf_path = "/tmp/testimony_att_binary.pdf"
      success = instance_double(Process::Status, success?: true)
      binary = (+"Plain testimony body.").force_encoding(Encoding::ASCII_8BIT)
      allow(Sway::Subprocess).to receive(:capture3).and_return([binary, "", success])

      result = described_class.new(pdf_path).call

      expect(result.encoding).to eq(Encoding::UTF_8)
      expect(result).to eq("Plain testimony body.")
    end

    it "leaves valid multibyte UTF-8 untouched" do
      pdf_path = "/tmp/testimony_att_multibyte.pdf"
      success = instance_double(Process::Status, success?: true)
      allow(Sway::Subprocess).to receive(:capture3).and_return(["Señora Núñez — testimonio “completo”.", "", success])

      result = described_class.new(pdf_path).call

      expect(result).to eq("Señora Núñez — testimonio “completo”.")
    end
  end

  describe "#call — remote extractor via pdf_extractor_url" do
    it "posts disable_ocr: true to /extract without calling Sway::Subprocess.capture3 and returns scrubbed text on 200 OK" do
      pdf_path = "/tmp/testimony_remote_1.pdf"
      remote_url = "http://pdf-extractor:8085"
      extract_endpoint = "#{remote_url}/extract"
      allow(Sway::Subprocess).to receive(:capture3)

      with_app_config(:legislation, pdf_extractor_url: "#{remote_url}/") do
        stub_request(:post, extract_endpoint)
          .with(
            body: {pdf_path: pdf_path, disable_ocr: true}.to_json,
            headers: {"Content-Type" => "application/json"}
          )
          .to_return(
            status: 200,
            headers: {"Content-Type" => "application/json"},
            body: {text: "Remote testimony body.", ocr_used: false, truncated: false}.to_json
          )

        result = described_class.new(pdf_path).call

        expect(result.valid_encoding?).to be(true)
        expect(result).to eq("Remote testimony body.")
        expect(Sway::Subprocess).not_to have_received(:capture3)
      end
    end

    it "returns an empty string without raising when the remote 200 OK response has empty text" do
      pdf_path = "/tmp/testimony_remote_scanned.pdf"
      remote_url = "http://pdf-extractor:8085"
      extract_endpoint = "#{remote_url}/extract"
      allow(Sway::Subprocess).to receive(:capture3)

      with_app_config(:legislation, pdf_extractor_url: remote_url) do
        stub_request(:post, extract_endpoint)
          .with(
            body: {pdf_path: pdf_path, disable_ocr: true}.to_json,
            headers: {"Content-Type" => "application/json"}
          )
          .to_return(
            status: 200,
            headers: {"Content-Type" => "application/json"},
            body: {text: "", ocr_used: false, truncated: false}.to_json
          )

        result = described_class.new(pdf_path).call

        expect(result).to eq("")
        expect(Sway::Subprocess).not_to have_received(:capture3)
      end
    end

    it "raises ExtractionFailed with message truncated to at most 500 characters on HTTP 500" do
      pdf_path = "/tmp/testimony_remote_500.pdf"
      remote_url = "http://pdf-extractor:8085"
      extract_endpoint = "#{remote_url}/extract"
      dirty_err = (+"mutool failed \xC3\x28 " + "x" * 600).force_encoding(Encoding::UTF_8)

      with_app_config(:legislation, pdf_extractor_url: remote_url) do
        stub_request(:post, extract_endpoint)
          .to_return(status: 500, body: dirty_err)

        message = begin
          described_class.new(pdf_path).call
          ""
        rescue TestimonyTextExtractor::ExtractionFailed => e
          e.message
        end

        expect(message.valid_encoding?).to be(true)
        expect(message.length).to be <= 500
        expect(message).to match(/remote pdf extractor failed \(HTTP 500\)/)
      end
    end

    it "raises ExtractionFailed with message truncated to at most 500 characters on Timeout::Error" do
      pdf_path = "/tmp/testimony_remote_timeout.pdf"
      remote_url = "http://pdf-extractor:8085"
      extract_endpoint = "#{remote_url}/extract"

      with_app_config(:legislation, pdf_extractor_url: remote_url) do
        stub_request(:post, extract_endpoint)
          .to_raise(Timeout::Error.new("execution expired " + "t" * 600))

        message = begin
          described_class.new(pdf_path).call
          ""
        rescue TestimonyTextExtractor::ExtractionFailed => e
          e.message
        end

        expect(message.valid_encoding?).to be(true)
        expect(message.length).to be <= 500
        expect(message).to match(/remote pdf extractor timed out/)
      end
    end

    it "raises ExtractionFailed with message truncated to at most 500 characters on Errno::ECONNREFUSED" do
      pdf_path = "/tmp/testimony_remote_connrefused.pdf"
      remote_url = "http://pdf-extractor:8085"
      extract_endpoint = "#{remote_url}/extract"

      with_app_config(:legislation, pdf_extractor_url: remote_url) do
        stub_request(:post, extract_endpoint)
          .to_raise(Errno::ECONNREFUSED.new("Connection refused " + "c" * 600))

        message = begin
          described_class.new(pdf_path).call
          ""
        rescue TestimonyTextExtractor::ExtractionFailed => e
          e.message
        end

        expect(message.valid_encoding?).to be(true)
        expect(message.length).to be <= 500
        expect(message).to match(/remote pdf extractor failed: ECONNREFUSED/)
      end
    end
  end

  describe "#call — measurement recording" do
    it "records stats columns, wall_ms, and text_chars on remote success with stats" do
      pdf_path = "/rails/storage/legislation/attachments/baltimore/attachment-101.pdf"
      remote_url = "http://pdf-extractor:8085"
      extracted = "Support HB 101."
      stats = {
        "mode" => "native",
        "wait_ms" => 14,
        "duration_ms" => 95,
        "native_ms" => 91,
        "render_ms" => 0,
        "ocr_ms" => 0,
        "page_count" => 4,
        "ocr_page_count" => 0,
        "cpu_ms" => 68,
        "peak_rss_kb" => 18_432,
        "timed_out" => false
      }

      with_app_config(:legislation, pdf_extractor_url: remote_url, legislation_root: "/rails/storage/legislation") do
        stub_request(:post, "#{remote_url}/extract")
          .to_return(
            status: 200,
            headers: {"Content-Type" => "application/json"},
            body: {text: extracted, ocr_used: false, truncated: false, stats: stats}.to_json
          )

        expect do
          result = described_class.new(pdf_path).call
          expect(result).to eq(extracted)
        end.to change(PdfExtractionMeasurement, :count).by(1)

        measurement = PdfExtractionMeasurement.order(:id).last || raise("expected measurement")
        expect(measurement.extractor).to eq("TestimonyTextExtractor")
        expect(measurement.pdf_path).to eq("attachments/baltimore/attachment-101.pdf")
        expect(measurement.outcome).to eq("succeeded")
        expect(measurement.mode).to eq("native")
        expect(measurement.service_wait_ms).to eq(14)
        expect(measurement.service_duration_ms).to eq(95)
        expect(measurement.native_ms).to eq(91)
        expect(measurement.render_ms).to eq(0)
        expect(measurement.ocr_ms).to eq(0)
        expect(measurement.page_count).to eq(4)
        expect(measurement.ocr_page_count).to eq(0)
        expect(measurement.cpu_ms).to eq(68)
        expect(measurement.peak_rss_kb).to eq(18_432)
        expect(measurement.text_chars).to eq(extracted.length)
        expect(measurement.wall_ms).to be >= 0
        expect(measurement.truncated).to be(false)
        expect(measurement.error).to be_nil
      end
    end

    it "records nil stats columns when a remote 200 response omits stats" do
      pdf_path = "/tmp/testimony_remote_no_stats.pdf"
      remote_url = "http://pdf-extractor:8085"
      extracted = "Remote testimony without stats."

      with_app_config(:legislation, pdf_extractor_url: remote_url) do
        stub_request(:post, "#{remote_url}/extract")
          .to_return(
            status: 200,
            headers: {"Content-Type" => "application/json"},
            body: {text: extracted, ocr_used: false, truncated: false}.to_json
          )

        expect do
          expect(described_class.new(pdf_path).call).to eq(extracted)
        end.to change(PdfExtractionMeasurement, :count).by(1)

        measurement = PdfExtractionMeasurement.order(:id).last || raise("expected measurement")
        expect(measurement.extractor).to eq("TestimonyTextExtractor")
        expect(measurement.outcome).to eq("succeeded")
        expect(measurement.text_chars).to eq(extracted.length)
        expect(measurement.mode).to be_nil
        expect(measurement.service_wait_ms).to be_nil
        expect(measurement.service_duration_ms).to be_nil
        expect(measurement.native_ms).to be_nil
        expect(measurement.render_ms).to be_nil
        expect(measurement.ocr_ms).to be_nil
        expect(measurement.page_count).to be_nil
        expect(measurement.ocr_page_count).to be_nil
        expect(measurement.cpu_ms).to be_nil
        expect(measurement.peak_rss_kb).to be_nil
      end
    end

    it "records outcome succeeded and text_chars 0 when remote returns empty text" do
      pdf_path = "/tmp/testimony_remote_empty_measured.pdf"
      remote_url = "http://pdf-extractor:8085"

      with_app_config(:legislation, pdf_extractor_url: remote_url) do
        stub_request(:post, "#{remote_url}/extract")
          .to_return(
            status: 200,
            headers: {"Content-Type" => "application/json"},
            body: {text: "", ocr_used: false, truncated: false}.to_json
          )

        expect do
          expect(described_class.new(pdf_path).call).to eq("")
        end.to change(PdfExtractionMeasurement, :count).by(1)

        measurement = PdfExtractionMeasurement.order(:id).last || raise("expected measurement")
        expect(measurement.outcome).to eq("succeeded")
        expect(measurement.text_chars).to eq(0)
      end
    end

    it "records outcome timed_out and strips stats from ExtractionFailed on remote 500 with stats timed_out true" do
      pdf_path = "/tmp/testimony_remote_500_stats.pdf"
      remote_url = "http://pdf-extractor:8085"

      with_app_config(:legislation, pdf_extractor_url: remote_url) do
        stub_request(:post, "#{remote_url}/extract")
          .to_return(
            status: 500,
            headers: {"Content-Type" => "application/json"},
            body: {error: "boom", stats: {timed_out: true}}.to_json
          )

        raised_error = nil #: Exception?
        expect do
          described_class.new(pdf_path).call
        rescue TestimonyTextExtractor::ExtractionFailed => e
          raised_error = e
        end.to change(PdfExtractionMeasurement, :count).by(1)

        expect(raised_error).to be_a(TestimonyTextExtractor::ExtractionFailed)
        expect(raised_error&.message).to include("boom")
        expect(raised_error&.message).not_to include("stats")

        measurement = PdfExtractionMeasurement.order(:id).last || raise("expected measurement")
        expect(measurement.extractor).to eq("TestimonyTextExtractor")
        expect(measurement.outcome).to eq("timed_out")
        expect(measurement.text_chars).to be_nil
        expect(measurement.error).to include("boom")
        expect(measurement.error).not_to include("stats")
      end
    end

    it "records mapped stats and outcome failed on remote 500 with stats timed_out false" do
      pdf_path = "/tmp/testimony_remote_500_failed_stats.pdf"
      remote_url = "http://pdf-extractor:8085"

      with_app_config(:legislation, pdf_extractor_url: remote_url) do
        stub_request(:post, "#{remote_url}/extract")
          .to_return(
            status: 500,
            headers: {"Content-Type" => "application/json"},
            body: {
              error: "mutool failed: bad xref",
              stats: {mode: "native", wait_ms: 2, duration_ms: 41, native_ms: 39, page_count: 0, cpu_ms: 15, peak_rss_kb: 8192, timed_out: false}
            }.to_json
          )

        expect do
          expect { described_class.new(pdf_path).call }
            .to raise_error(TestimonyTextExtractor::ExtractionFailed) { |error|
              expect(error.message).to include("mutool failed: bad xref")
              expect(error.message).not_to include("stats")
            }
        end.to change(PdfExtractionMeasurement, :count).by(1)

        measurement = PdfExtractionMeasurement.order(:id).last || raise("expected measurement")
        expect(measurement.outcome).to eq("failed")
        expect(measurement.mode).to eq("native")
        expect(measurement.service_wait_ms).to eq(2)
        expect(measurement.service_duration_ms).to eq(41)
        expect(measurement.native_ms).to eq(39)
        expect(measurement.page_count).to be_nil
        expect(measurement.cpu_ms).to eq(15)
        expect(measurement.peak_rss_kb).to eq(8192)
        expect(measurement.text_chars).to be_nil
      end
    end

    it "records outcome timed_out on Net::ReadTimeout and outcome failed on Net::OpenTimeout and ECONNREFUSED" do
      pdf_path = "/tmp/testimony_remote_timeouts.pdf"
      remote_url = "http://pdf-extractor:8085"

      with_app_config(:legislation, pdf_extractor_url: remote_url) do
        stub_request(:post, "#{remote_url}/extract").to_raise(Net::ReadTimeout.new("read expired"))
        expect do
          expect { described_class.new(pdf_path).call }.to raise_error(TestimonyTextExtractor::ExtractionFailed)
        end.to change(PdfExtractionMeasurement, :count).by(1)
        read_timeout_row = PdfExtractionMeasurement.order(:id).last || raise("expected measurement")
        expect(read_timeout_row.outcome).to eq("timed_out")
        expect(read_timeout_row.text_chars).to be_nil
        expect(read_timeout_row.error).to match(/remote pdf extractor timed out/)

        stub_request(:post, "#{remote_url}/extract").to_raise(Net::OpenTimeout.new("open expired"))
        expect do
          expect { described_class.new(pdf_path).call }.to raise_error(TestimonyTextExtractor::ExtractionFailed)
        end.to change(PdfExtractionMeasurement, :count).by(1)
        open_timeout_row = PdfExtractionMeasurement.order(:id).last || raise("expected measurement")
        expect(open_timeout_row.outcome).to eq("failed")
        expect(open_timeout_row.text_chars).to be_nil
        expect(open_timeout_row.error).to match(/remote pdf extractor timed out/)

        stub_request(:post, "#{remote_url}/extract").to_raise(Errno::ECONNREFUSED.new("refused"))
        expect do
          expect { described_class.new(pdf_path).call }.to raise_error(TestimonyTextExtractor::ExtractionFailed)
        end.to change(PdfExtractionMeasurement, :count).by(1)
        conn_refused_row = PdfExtractionMeasurement.order(:id).last || raise("expected measurement")
        expect(conn_refused_row.outcome).to eq("failed")
        expect(conn_refused_row.text_chars).to be_nil
        expect(conn_refused_row.error).to match(/remote pdf extractor failed: ECONNREFUSED/)
      end
    end

    it "records mode native and form feed page_count on local success, leaving CPU, memory, and step timings nil" do
      pdf_path = "/tmp/testimony_local_pages.pdf"
      stdout = "Page one\fPage two\fPage three\f"
      success = instance_double(Process::Status, success?: true)
      allow(Sway::Subprocess).to receive(:capture3)
        .with("mutool", "draw", "-F", "txt", pdf_path)
        .and_return([stdout, "", success])

      expect do
        expect(described_class.new(pdf_path).call).to eq(stdout)
      end.to change(PdfExtractionMeasurement, :count).by(1)

      measurement = PdfExtractionMeasurement.order(:id).last || raise("expected measurement")
      expect(measurement.extractor).to eq("TestimonyTextExtractor")
      expect(measurement.pdf_path).to eq("testimony_local_pages.pdf")
      expect(measurement.outcome).to eq("succeeded")
      expect(measurement.mode).to eq("native")
      expect(measurement.page_count).to eq(3)
      expect(measurement.text_chars).to eq(stdout.length)
      expect(measurement.wall_ms).to be >= 0
      expect(measurement.error).to be_nil
      expect(measurement.cpu_ms).to be_nil
      expect(measurement.peak_rss_kb).to be_nil
      expect(measurement.native_ms).to be_nil
      expect(measurement.render_ms).to be_nil
      expect(measurement.ocr_ms).to be_nil
      expect(measurement.service_wait_ms).to be_nil
      expect(measurement.service_duration_ms).to be_nil
      expect(measurement.ocr_page_count).to be_nil
    end

    it "records nil page_count when local mutool output has zero form feeds" do
      pdf_path = "/tmp/testimony_local_no_ff.pdf"
      success = instance_double(Process::Status, success?: true)
      allow(Sway::Subprocess).to receive(:capture3)
        .with("mutool", "draw", "-F", "txt", pdf_path)
        .and_return(["", "", success])

      expect do
        expect(described_class.new(pdf_path).call).to eq("")
      end.to change(PdfExtractionMeasurement, :count).by(1)

      measurement = PdfExtractionMeasurement.order(:id).last || raise("expected measurement")
      expect(measurement.outcome).to eq("succeeded")
      expect(measurement.mode).to eq("native")
      expect(measurement.page_count).to be_nil
      expect(measurement.text_chars).to eq(0)
    end

    it "records outcome timed_out when local mutool times out and failed on other local errors" do
      timeout_pdf = "/tmp/testimony_local_timeout.pdf"
      allow(Sway::Subprocess).to receive(:capture3)
        .with("mutool", "draw", "-F", "txt", timeout_pdf)
        .and_raise(Sway::Subprocess::TimedOut, "mutool exceeded 300s and was killed")

      expect do
        expect { described_class.new(timeout_pdf).call }
          .to raise_error(TestimonyTextExtractor::ExtractionFailed, /timed out/i)
      end.to change(PdfExtractionMeasurement, :count).by(1)

      timeout_row = PdfExtractionMeasurement.order(:id).last || raise("expected measurement")
      expect(timeout_row.outcome).to eq("timed_out")
      expect(timeout_row.mode).to eq("native")
      expect(timeout_row.page_count).to be_nil
      expect(timeout_row.text_chars).to be_nil
      expect(timeout_row.error).to match(/timed out/i)

      missing_pdf = "/tmp/testimony_local_enoent.pdf"
      allow(Sway::Subprocess).to receive(:capture3)
        .with("mutool", "draw", "-F", "txt", missing_pdf)
        .and_raise(Errno::ENOENT)

      expect do
        expect { described_class.new(missing_pdf).call }
          .to raise_error(TestimonyTextExtractor::ExtractionFailed, /mutool unavailable.*ENOENT/)
      end.to change(PdfExtractionMeasurement, :count).by(1)

      failed_row = PdfExtractionMeasurement.order(:id).last || raise("expected measurement")
      expect(failed_row.outcome).to eq("failed")
      expect(failed_row.mode).to eq("native")
      expect(failed_row.text_chars).to be_nil
      expect(failed_row.error).to match(/mutool unavailable.*ENOENT/)
    end

    it "never writes extracted text into the measurement row or any log line" do
      sentinel = "CONFIDENTIAL_CONSTITUENT_Jane_Doe_742_Evergreen_Terrace"
      logged_lines = [] #: Array[String]
      %i[debug info warn error fatal].each do |level|
        allow(Rails.logger).to receive(level).and_wrap_original do |original, *args, &blk|
          logged_lines << args.join(" ")
          # @type var blk: (^() -> String)?
          logged_lines << blk.call.to_s if blk
          original.call(*args, &blk)
        end
      end

      local_pdf = "/tmp/testimony_pii_local.pdf"
      success = instance_double(Process::Status, success?: true)
      allow(Sway::Subprocess).to receive(:capture3)
        .with("mutool", "draw", "-F", "txt", local_pdf)
        .and_return(["#{sentinel}\f", "", success])

      described_class.new(local_pdf).call
      local_row = PdfExtractionMeasurement.order(:id).last || raise("expected measurement")
      expect(local_row.attributes.values.join(" ")).not_to include(sentinel)

      remote_pdf = "/tmp/testimony_pii_remote.pdf"
      remote_url = "http://pdf-extractor:8085"
      with_app_config(:legislation, pdf_extractor_url: remote_url) do
        stub_request(:post, "#{remote_url}/extract")
          .to_return(
            status: 200,
            headers: {"Content-Type" => "application/json"},
            body: {text: sentinel, ocr_used: false, truncated: false, stats: {mode: "native", page_count: 1}}.to_json
          )

        described_class.new(remote_pdf).call
      end
      remote_row = PdfExtractionMeasurement.order(:id).last || raise("expected measurement")
      expect(remote_row.attributes.values.join(" ")).not_to include(sentinel)
      expect(logged_lines.join("\n")).not_to include(sentinel)
    end

    it "still returns extracted text when PdfExtractionMeasurement.record returns nil" do
      pdf_path = "/tmp/testimony_record_nil.pdf"
      success = instance_double(Process::Status, success?: true)
      allow(Sway::Subprocess).to receive(:capture3)
        .with("mutool", "draw", "-F", "txt", pdf_path)
        .and_return(["extracted testimony", "", success])
      allow(PdfExtractionMeasurement).to receive(:record).and_return(nil)

      expect(described_class.new(pdf_path).call).to eq("extracted testimony")
      expect(PdfExtractionMeasurement).to have_received(:record).once
    end
  end
end
