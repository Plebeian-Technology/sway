# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

# @lat: [[testimony-text-extractor-design#Why it does not reuse or extend MupdfExtractor]]
class TestimonyTextExtractor
  include PdfSubprocessRunner

  class ExtractionFailed < RuntimeError
  end

  def initialize(pdf_path)
    @pdf_path = pdf_path.to_s
  end

  # @lat: [[testimony-text-extractor-design#Why each call records a measurement]]
  def call
    started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    measurement = {} #: Hash[Symbol, untyped]

    begin
      text = extract(measurement)
      record_measurement(
        started_at: started_at,
        text_chars: text.length,
        mode: measurement[:mode],
        page_count: measurement[:page_count],
        stats: measurement[:stats]
      )
      text
    rescue => e
      record_measurement(
        started_at: started_at,
        error: e,
        mode: measurement[:mode],
        stats: measurement[:stats]
      )
      raise
    end
  end

  private

  def extract(measurement)
    if (url = Sway::Settings.legislation.pdf_extractor_url).present?
      return extract_remote(url, measurement)
    end

    measurement[:mode] = "native"
    text = run_mutool(["draw", "-F", "txt", @pdf_path])
    pages = text.count("\f")
    measurement[:page_count] = pages if pages.positive?
    text
  end

  # @lat: [[testimony-text-extractor-design#Why it does not reuse or extend MupdfExtractor]]
  def extract_remote(base_url, measurement)
    uri = URI.parse("#{base_url.chomp("/")}/extract")
    req = Net::HTTP::Post.new(uri, "Content-Type" => "application/json")
    req.body = {pdf_path: @pdf_path, disable_ocr: true}.to_json

    res = Net::HTTP.start(
      uri.host.to_s, uri.port,
      use_ssl: uri.scheme == "https",
      open_timeout: 5,
      read_timeout: 300
    ) { |http| http.request(req) }

    unless res.is_a?(Net::HTTPSuccess)
      error_detail, stats = parse_remote_error(res.body.to_s)
      measurement[:stats] = stats
      raise ExtractionFailed, Sway::Utf8.scrub("remote pdf extractor failed (HTTP #{res.code}): #{error_detail}")[0, 500]
    end

    data = JSON.parse(res.body)
    measurement[:stats] = data["stats"] if data.is_a?(Hash)
    Sway::Utf8.scrub(data["text"].to_s)
  rescue ExtractionFailed
    raise
  rescue Timeout::Error => e
    raise ExtractionFailed, Sway::Utf8.scrub("remote pdf extractor timed out: #{e.message}")[0, 500]
  rescue => e
    scrubbed = Sway::Utf8.scrub("remote pdf extractor failed: #{e.class.name.to_s.demodulize}: #{e.message}")[0, 500]
    raise ExtractionFailed, scrubbed
  end

  def parse_remote_error(body)
    raw = Sway::Utf8.scrub(body)
    parsed = JSON.parse(raw)
    return [raw, nil] unless parsed.is_a?(Hash)

    detail =
      if parsed["error"].present?
        parsed["error"].to_s
      elsif parsed.key?("stats")
        parsed.except("stats").to_json
      else
        raw
      end
    [Sway::Utf8.scrub(detail), parsed["stats"]]
  rescue JSON::ParserError
    [raw, nil]
  end

  def record_measurement(started_at:, error: nil, text_chars: nil, mode: nil, page_count: nil, stats: nil)
    wall_ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at) * 1000).round
    attrs = {
      extractor: "TestimonyTextExtractor",
      pdf_path: @pdf_path,
      outcome: PdfExtractionMeasurement.outcome_for(error: error, stats: stats),
      wall_ms: wall_ms
    } #: Hash[Symbol, untyped]
    attrs.merge!(PdfExtractionMeasurement.attributes_from_service_stats(stats)) if stats
    attrs[:mode] ||= mode if mode
    attrs[:page_count] = page_count unless page_count.nil?
    attrs[:text_chars] = text_chars unless text_chars.nil?
    attrs[:error] = error.message if error

    PdfExtractionMeasurement.record(**attrs)
  end

  # @lat: [[testimony-text-extractor-design#Why it does not reuse or extend MupdfExtractor]]
  def run_mutool(args)
    run_subprocess_translated("mutool", *args, label: "mutool")
  end
end
