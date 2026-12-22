# frozen_string_literal: true

require "json"
require "net/http"
require "tmpdir"
require "uri"

# @lat: [[pdf-extraction-mutool-ocr-fallback#The extraction rules]]
class MupdfExtractor
  include PdfSubprocessRunner

  # @lat: [[legislation-fetch-time-budgets#Verified reuse of bill PDFs#Sharing extracted bill text]]
  TEXT_CACHE_VERSION = 1

  # @lat: [[mupdf-preflight-tessdata-check#Why it moved out of the constructor]]
  class MissingTessdataError < RuntimeError
  end

  # @lat: [[mupdf-output-scrubbing-and-timeouts#Why ExtractionFailed only carries 500 characters of stderr]]
  class ExtractionFailed < RuntimeError
  end

  # @lat: [[mupdf-ocr-unavailable-detection#The bug that substring matching caused]]
  class OcrUnavailable < ExtractionFailed
  end

  # @lat: [[mupdf-ocr-unavailable-detection#Why the signature match always reads the FULL stderr, not a truncated copy]]
  OCR_DISABLED_SIGNATURE = "OCR Disabled in this build"

  # @lat: [[pdf-extraction-mutool-ocr-fallback#The extraction rules]]
  MIN_NATIVE_CHARS = 50

  # @lat: [[pdf-extraction-mutool-ocr-fallback#The extraction rules]]
  OCR_DPI = 300

  # @lat: [[mupdf-ocr-page-cap#How 50 pages was chosen]]
  MAX_OCR_PAGES = 50

  OCR_PAGE_TRUNCATION_NOTICE =
    "\n\n[... truncated: this document has more pages than the OCR page cap ...]"

  # @lat: [[mupdf-preflight-tessdata-check#Why the eager preflight! call at construction time is a documented test seam]]
  def self.preflight!
    return if Sway::Settings.legislation.pdf_extractor_url.present?

    tessdata = Sway::Settings.legislation.tessdata_prefix.to_s
    if tessdata.empty?
      raise MissingTessdataError,
        "TESSDATA_PREFIX env var not set; mutool OCR will silently produce empty output"
    end
    unless File.directory?(tessdata)
      raise MissingTessdataError,
        "TESSDATA_PREFIX directory #{tessdata.inspect} not found; mutool OCR will silently produce empty output"
    end
    # @lat: [[mupdf-preflight-tessdata-check#Why the glob is recursive]]
    has_traineddata = Dir.glob(File.join(tessdata, "**/*.traineddata")).any?
    unless has_traineddata
      raise MissingTessdataError,
        "TESSDATA_PREFIX #{tessdata.inspect} contains no .traineddata files; mutool OCR will silently produce empty output"
    end
  end

  # @lat: [[mupdf-preflight-tessdata-check#Why the eager preflight! call at construction time is a documented test seam]]
  def initialize(pdf_path)
    self.class.preflight!

    @pdf_path = pdf_path.to_s
  end

  def call
    started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    measurement = {truncated: false} #: Hash[Symbol, untyped]

    begin
      text =
        if (url = Sway::Settings.legislation.pdf_extractor_url).present?
          extract_remote(url, measurement)
        else
          extract_local(measurement)
        end
    rescue => e
      record_measurement(started_at, measurement, error: e)
      raise
    end

    record_measurement(started_at, measurement, text: text)
    text
  end

  # @lat: [[mupdf-ocr-unavailable-memoization#Why self.class, not the literal class name]]
  def self.reset_mutool_ocr_detection!
    @mutool_ocr_unavailable = nil
  end

  # @lat: [[mupdf-ocr-unavailable-memoization#Why self.class, not the literal class name]]
  def self.mutool_ocr_unavailable?
    @mutool_ocr_unavailable == true
  end

  private

  def extract_local(measurement)
    measurement[:mode] = "native"
    native = run_mutool(["draw", "-F", "txt", @pdf_path])
    if native.length >= MIN_NATIVE_CHARS
      measurement[:page_count] = count_form_feeds(native)
      return native
    end

    ocr_extract(measurement)
  end

  # @lat: [[pdf-extraction-mutool-ocr-fallback#Optional remote extraction service]]
  def extract_remote(base_url, measurement)
    uri = URI.parse("#{base_url.chomp("/")}/extract")
    req = Net::HTTP::Post.new(uri, "Content-Type" => "application/json")
    req.body = {
      pdf_path: @pdf_path,
      min_native_chars: MIN_NATIVE_CHARS,
      ocr_dpi: OCR_DPI,
      max_ocr_pages: MAX_OCR_PAGES
    }.to_json

    res = Net::HTTP.start(
      uri.host.to_s, uri.port,
      use_ssl: uri.scheme == "https",
      open_timeout: 5,
      read_timeout: 300
    ) { |http| http.request(req) }

    unless res.is_a?(Net::HTTPSuccess)
      error_detail = extract_remote_error_detail(res.body.to_s, measurement)
      raise ExtractionFailed, Sway::Utf8.scrub("remote pdf extractor failed (HTTP #{res.code}): #{error_detail}")[0, 500]
    end

    data = JSON.parse(res.body)
    if data.is_a?(Hash)
      measurement[:stats] = data["stats"]
      measurement[:truncated] = data["truncated"] == true
    end

    text = Sway::Utf8.scrub(data["text"].to_s)
    if text.strip.empty?
      raise ExtractionFailed, "remote pdf extractor produced empty text for #{File.basename(@pdf_path)}"
    end

    measurement[:truncated] ? text + OCR_PAGE_TRUNCATION_NOTICE : text
  rescue ExtractionFailed
    raise
  rescue Timeout::Error => e
    raise ExtractionFailed, Sway::Utf8.scrub("remote pdf extractor timed out: #{e.message}")[0, 500]
  rescue => e
    scrubbed = Sway::Utf8.scrub("remote pdf extractor failed: #{e.class.name.to_s.demodulize}: #{e.message}")[0, 500]
    raise ExtractionFailed, scrubbed
  end

  def extract_remote_error_detail(raw_body, measurement)
    scrubbed = Sway::Utf8.scrub(raw_body)
    parsed = parse_json_hash(scrubbed)
    return scrubbed unless parsed

    measurement[:stats] = parsed["stats"]
    error = parsed["error"]
    return error.to_s unless error.nil? || error.to_s.strip.empty?

    parsed.except("stats").to_json
  end

  def parse_json_hash(body)
    parsed = JSON.parse(body)
    parsed.is_a?(Hash) ? parsed : nil
  rescue JSON::ParserError
    nil
  end

  # @lat: [[mupdf-empty-ocr-text-guard#What happened before this guard existed]]
  def ocr_extract(measurement)
    text, truncated = run_ocr(measurement)
    measurement[:truncated] = truncated

    if text.strip.empty?
      raise ExtractionFailed,
        "ocr produced no text for #{File.basename(@pdf_path)} (exit 0, empty output — " \
        "unusable tessdata language data is the documented cause and preflight cannot see it)"
    end

    # @lat: [[mupdf-empty-ocr-text-guard#Ordering matters]]
    truncated ? text + OCR_PAGE_TRUNCATION_NOTICE : text
  end

  # @lat: [[mupdf-ocr-unavailable-detection#Why a missed detection is expensive]]
  def run_ocr(measurement)
    return ocr_via_tesseract(measurement) if self.class.mutool_ocr_unavailable?

    measurement[:mode] = "mutool_ocr"
    begin
      text = run_mutool(["draw", "-F", "ocr.txt", "-r", OCR_DPI.to_s, @pdf_path])
      pages = count_form_feeds(text)
      measurement[:page_count] = pages
      measurement[:ocr_page_count] = pages
      [text, false]
    rescue OcrUnavailable
      # @lat: [[mupdf-ocr-unavailable-memoization#Why self.class, not the literal class name]]
      self.class.instance_variable_set(:@mutool_ocr_unavailable, true)
      ocr_via_tesseract(measurement)
    end
  end

  # @lat: [[pdf-extraction-mutool-ocr-fallback#How the standalone-tesseract fallback is implemented]]
  def ocr_via_tesseract(measurement)
    measurement[:mode] = "tesseract"
    Dir.mktmpdir("mupdf-ocr-") do |tmpdir|
      run_png_render(File.join(tmpdir, "page%d.png"))

      pages = Dir[File.join(tmpdir, "page*.png")].sort_by do |path|
        path[/page(\d+)\.png\z/, 1].to_i
      end
      if pages.empty?
        raise ExtractionFailed, "mutool png render produced no pages for #{@pdf_path}"
      end

      pages_to_ocr = pages.first(MAX_OCR_PAGES)
      measurement[:page_count] = pages.length
      measurement[:ocr_page_count] = pages_to_ocr.length

      text = pages_to_ocr.map { |png| run_tesseract(png) }.join("\n\n")
      return [text, false] if pages.length <= MAX_OCR_PAGES

      SwayLogging.warn(
        "mupdf_extractor.ocr_pages_truncated",
        pdf_path: File.basename(@pdf_path),
        rendered_pages: pages.length,
        max_ocr_pages: MAX_OCR_PAGES
      )
      [text, true]
    end
  rescue SystemCallError => e
    # @lat: [[mupdf-ocr-workspace-error-handling#Why it must become ExtractionFailed]]
    raise ExtractionFailed, "ocr workspace unavailable: #{e.class.name.demodulize}: #{e.message.to_s[0, 200]}"
  end

  def count_form_feeds(text)
    pages = text.count("\f")
    pages.positive? ? pages : nil
  end

  def record_measurement(started_at, measurement, text: nil, error: nil)
    elapsed_ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at) * 1000).round
    stats = measurement[:stats]
    attributes = PdfExtractionMeasurement.attributes_from_service_stats(stats).merge(
      measurement.slice(:mode, :page_count, :ocr_page_count)
    )
    attributes[:extractor] = "MupdfExtractor"
    attributes[:pdf_path] = @pdf_path
    attributes[:outcome] = PdfExtractionMeasurement.outcome_for(error: error, stats: stats)
    attributes[:wall_ms] = elapsed_ms.negative? ? 0 : elapsed_ms
    attributes[:text_chars] = text&.length
    attributes[:truncated] = measurement[:truncated] == true
    attributes[:error] = error&.message
    PdfExtractionMeasurement.record(**attributes)
  end

  # @lat: [[mupdf-ocr-workspace-error-handling#Why the message names the workspace, not a binary]]
  def run_png_render(png_template)
    run_subprocess_translated(
      "mutool", "draw", "-F", "png", "-r", OCR_DPI.to_s,
      "-o", png_template, @pdf_path,
      label: "mutool png render"
    )
    nil
  end

  def run_tesseract(png_path)
    run_subprocess_translated(
      "tesseract", png_path, "stdout", "-l", "eng",
      label: "tesseract",
      target: " on #{File.basename(png_path)}"
    )
  end

  # @lat: [[mupdf-output-scrubbing-and-timeouts#Why the output is scrubbed]]
  def run_mutool(args)
    run_subprocess_translated("mutool", *args, label: "mutool") do |stderr, _event|
      ocr_failure_class(stderr)
    end
  end

  # @lat: [[mupdf-ocr-unavailable-detection#Why the signature match always reads the FULL stderr, not a truncated copy]]
  def ocr_failure_class(stderr)
    stderr.to_s.include?(OCR_DISABLED_SIGNATURE) ? OcrUnavailable : ExtractionFailed
  end
end
