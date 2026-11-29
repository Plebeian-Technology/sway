# frozen_string_literal: true

require "json"
require "net/http"
require "openssl"
require "uri"

module Sway
  # @lat: [[hearing-fetch-pipeline#Standing constraint: never use MupdfExtractor for testimony]]
  class TestimonyOcrProbe
    EXTRACTOR = "TestimonyOcrProbe"
    EXTRACTION_STATUS_FAILED = "extraction_failed"
    NO_TEXT_LAYER_ERROR = "extraction produced no text layer (no OCR attempted)"
    COMPLETED_OUTCOMES = %w[succeeded timed_out].freeze
    OPEN_TIMEOUT_SECONDS = 5
    READ_TIMEOUT_SECONDS = 330
    TRANSPORT_ERRORS = [
      Net::HTTPBadResponse,
      Net::HTTPHeaderSyntaxError,
      Net::ProtocolError,
      Timeout::Error,
      SocketError,
      SystemCallError,
      IOError,
      OpenSSL::SSL::SSLError
    ].freeze

    class ConfigurationError < StandardError; end

    class RemoteError < StandardError; end

    def self.parse_limit(raw_limit)
      value = raw_limit.to_s.strip
      return nil if value.empty?
      return value.to_i if /\A\d+\z/.match?(value) && value.to_i.positive?

      raise ConfigurationError, "LIMIT must be a positive integer (got #{raw_limit.inspect})"
    end

    def initialize(base_url: Sway::Settings.legislation.pdf_extractor_url, limit: nil, retry_failed: false, output: $stdout)
      @base_url = base_url.to_s.strip
      if @base_url.empty?
        raise ConfigurationError,
          "Sway::Settings.legislation.pdf_extractor_url is not set; " \
          "sway:testimony_ocr_probe requires the host pdf-extractor service."
      end

      @limit = limit
      @retry_failed = retry_failed
      @output = output
      @seen_paths = Set.new #: Set[String]
      @counts = {
        probed: 0,
        succeeded: 0,
        failed: 0,
        timed_out: 0,
        skipped_missing: 0,
        skipped_no_locale: 0,
        skipped_already_probed: 0,
        remaining: 0
      }
      @stop_reason = nil #: String?
    end

    def call
      probe_eligible_scans
      @counts[:remaining] = count_remaining
      print_summary
      @counts.merge(stopped_early: @stop_reason || "none")
    end

    private

    def stop_now?
      limit = @limit
      !@stop_reason.nil? || (!limit.nil? && @counts[:probed] >= limit)
    end

    def testimony_provisionings
      BillLlmProvisioning.where.not(testimony_attachments: nil).includes(bill: :sway_locale)
    end

    def probe_eligible_scans
      testimony_provisionings.find_each do |provisioning|
        break if stop_now?

        attachments = provisioning.testimony_attachments
        next unless attachments.is_a?(::Array)

        bill = provisioning.bill #: Bill?
        sway_locale = bill&.sway_locale #: SwayLocale?
        locale_name = sway_locale&.name

        attachments.each do |entry|
          break if stop_now?
          next unless no_text_layer_entry?(entry)

          if locale_name.blank?
            @counts[:skipped_no_locale] += 1
            next
          end

          process_entry(entry, locale_name)
        end
      end
    end

    def no_text_layer_entry?(entry)
      entry.is_a?(::Hash) &&
        entry["extraction_status"] == EXTRACTION_STATUS_FAILED &&
        entry["error"] == NO_TEXT_LAYER_ERROR
    end

    def count_remaining
      remaining_paths = Set.new #: Set[String]
      testimony_provisionings.find_each do |provisioning|
        attachments = provisioning.testimony_attachments
        next unless attachments.is_a?(::Array)

        bill = provisioning.bill #: Bill?
        sway_locale = bill&.sway_locale #: SwayLocale?
        locale_name = sway_locale&.name
        next if locale_name.blank?

        attachments.each do |entry|
          next unless no_text_layer_entry?(entry)

          pdf_path = pdf_path_for(entry, locale_name)
          next if pdf_path.nil? || !File.file?(pdf_path) || already_probed?(pdf_path)

          remaining_paths.add(pdf_path)
        end
      end
      remaining_paths.size
    end

    def pdf_path_for(entry, locale_name)
      attachment_id = entry["attachment_id"].to_s.strip
      return nil if attachment_id.empty?

      Legislation::Paths.attachment_dir(sway_locale: locale_name)
        .join(File.basename("attachment-#{attachment_id}.pdf"))
        .to_s
    end

    def process_entry(entry, locale_name)
      return unless entry.is_a?(::Hash)

      pdf_path = pdf_path_for(entry, locale_name)
      return if pdf_path.nil?
      return unless @seen_paths.add?(pdf_path)

      unless File.file?(pdf_path)
        @counts[:skipped_missing] += 1
        return
      end

      if already_probed?(pdf_path)
        @counts[:skipped_already_probed] += 1
        return
      end

      if LegislationPipelineRun.active_any.exists?
        @stop_reason = "active_pipeline_run"
        @output.puts("Stopped early: active LegislationPipelineRun detected.")
        return
      end

      probe_pdf(pdf_path)
    end

    def already_probed?(pdf_path)
      relative_path = PdfExtractionMeasurement.relative_pdf_path(pdf_path)
      rows = PdfExtractionMeasurement.where(extractor: EXTRACTOR, pdf_path: relative_path)
      rows = rows.where(outcome: COMPLETED_OUTCOMES) if @retry_failed
      rows.exists?
    end

    def probe_pdf(pdf_path)
      uri = URI.parse("#{@base_url.chomp("/")}/extract")
      req = Net::HTTP::Post.new(uri, "Content-Type" => "application/json")
      req.body = {pdf_path: pdf_path}.to_json

      started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      begin
        res = Net::HTTP.start(
          uri.host.to_s,
          uri.port,
          use_ssl: uri.scheme == "https",
          open_timeout: OPEN_TIMEOUT_SECONDS,
          read_timeout: READ_TIMEOUT_SECONDS
        ) { |http| http.request(req) }
      rescue Errno::ECONNREFUSED, Net::OpenTimeout => e
        @stop_reason = "unreachable_service"
        @output.puts("Stopped early: pdf-extractor unreachable (#{e.class.name}: #{e.message}).")
        return
      rescue EOFError, Errno::ECONNRESET => e
        elapsed_s = elapsed_seconds(started_at)
        record_measurement(
          pdf_path: pdf_path,
          wall_ms: seconds_to_ms(elapsed_s),
          error: e,
          error_message: "connection closed after #{elapsed_s.round} s"
        )
        return
      rescue Net::ReadTimeout => e
        elapsed_s = elapsed_seconds(started_at)
        record_measurement(
          pdf_path: pdf_path,
          wall_ms: seconds_to_ms(elapsed_s),
          error: e,
          error_message: "remote pdf extractor timed out: #{e.message}"
        )
        return
      rescue *TRANSPORT_ERRORS => e
        elapsed_s = elapsed_seconds(started_at)
        record_measurement(
          pdf_path: pdf_path,
          wall_ms: seconds_to_ms(elapsed_s),
          error: e,
          error_message: "#{e.class.name.to_s.demodulize}: #{e.message}"
        )
        return
      end

      wall_ms = seconds_to_ms(elapsed_seconds(started_at))
      handle_response(pdf_path, res, wall_ms)
    end

    def handle_response(pdf_path, res, wall_ms)
      parsed = parse_json_hash(res.body.to_s)

      if res.is_a?(Net::HTTPSuccess)
        if parsed.nil?
          err = RemoteError.new("remote pdf extractor returned invalid JSON")
          record_measurement(pdf_path: pdf_path, wall_ms: wall_ms, error: err, error_message: err.message)
          return
        end

        text_chars = parsed["text"].to_s.length
        truncated = parsed["truncated"] == true
        stats = parsed["stats"]

        record_measurement(
          pdf_path: pdf_path,
          wall_ms: wall_ms,
          stats: stats,
          truncated: truncated,
          text_chars: text_chars
        )
      else
        detail = parsed&.dig("error").presence || res.body.to_s
        err = RemoteError.new(Sway::Utf8.scrub("remote pdf extractor failed (HTTP #{res.code}): #{detail}"))
        stats = parsed&.dig("stats")
        record_measurement(
          pdf_path: pdf_path,
          wall_ms: wall_ms,
          stats: stats,
          error: err,
          error_message: err.message
        )
      end
    end

    def parse_json_hash(body)
      parsed = JSON.parse(body)
      parsed.is_a?(::Hash) ? parsed : nil
    rescue JSON::ParserError
      nil
    end

    def record_measurement(pdf_path:, wall_ms:, stats: nil, error: nil, error_message: nil, truncated: false, text_chars: nil)
      outcome = PdfExtractionMeasurement.outcome_for(error: error, stats: stats)
      mapped_stats = PdfExtractionMeasurement.attributes_from_service_stats(stats)

      attrs = {
        extractor: EXTRACTOR,
        pdf_path: pdf_path,
        outcome: outcome,
        wall_ms: wall_ms,
        truncated: truncated
      } #: Hash[Symbol, untyped]
      attrs.merge!(mapped_stats)
      attrs[:text_chars] = text_chars unless text_chars.nil?
      attrs[:error] = Sway::Utf8.scrub(error_message) unless error_message.nil?

      PdfExtractionMeasurement.record(**attrs)

      @counts[:probed] += 1
      case outcome
      when "succeeded" then @counts[:succeeded] += 1
      when "failed" then @counts[:failed] += 1
      when "timed_out" then @counts[:timed_out] += 1
      end
    end

    def elapsed_seconds(started_at)
      [Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at, 0.0].max
    end

    def seconds_to_ms(seconds)
      (seconds * 1000.0).round
    end

    def print_summary
      @output.puts(
        "sway:testimony_ocr_probe summary: " \
        "probed=#{@counts[:probed]} " \
        "succeeded=#{@counts[:succeeded]} " \
        "failed=#{@counts[:failed]} " \
        "timed_out=#{@counts[:timed_out]} " \
        "skipped_missing=#{@counts[:skipped_missing]} " \
        "skipped_no_locale=#{@counts[:skipped_no_locale]} " \
        "skipped_already_probed=#{@counts[:skipped_already_probed]} " \
        "stopped_early=#{@stop_reason || "none"} " \
        "remaining=#{@counts[:remaining]}"
      )
    end
  end
end
