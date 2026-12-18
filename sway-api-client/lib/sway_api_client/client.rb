# frozen_string_literal: true

require "json"
require "net/http"
require "openssl"
require "uri"

module SwayApiClient
  class Client
    DEFAULT_BASE_URL = "https://app.sway.vote"
    PLAIN_HTTP_HOSTS = ["localhost", "127.0.0.1"].freeze
    OPEN_TIMEOUT = 5 # seconds
    READ_TIMEOUT = 30 # seconds
    BODY_PREVIEW_LENGTH = 200 # characters
    ERRORS_BY_STATUS = {
      401 => UnauthorizedError,
      403 => ForbiddenError,
      404 => NotFoundError,
      429 => RateLimitedError
    }.freeze
    NETWORK_ERRORS = [SystemCallError, SocketError, IOError, Timeout::Error, OpenSSL::SSL::SSLError].freeze

    def self.from_env
      api_key = ENV["SWAY_API_KEY"]
      raise ConfigurationError, "SWAY_API_KEY is not set" if api_key.nil? || api_key.empty?

      new(base_url: ENV.fetch("SWAY_API_BASE_URL", DEFAULT_BASE_URL), api_key: api_key)
    end

    def initialize(base_url:, api_key:)
      unless allowed_base_uri?(URI(base_url))
        raise ArgumentError, "base_url must use https unless its host is localhost or 127.0.0.1"
      end
      if api_key.empty? || api_key.match?(/[\r\n]/)
        raise ArgumentError, "api_key must be non-empty and contain no line breaks"
      end

      @base_url = base_url.chomp("/")
      @api_key = api_key
    end

    def inspect
      "#<#{self.class.name} base_url=#{@base_url.inspect}>"
    end

    def get(path, params = {})
      unless path.start_with?("/") && !path.start_with?("//")
        raise ArgumentError, "path must start with a single slash: #{path.inspect}"
      end

      uri = URI("#{@base_url}#{path}")
      uri.query = URI.encode_www_form(params) unless params.empty?
      response = send_request(uri)
      raise error_for(response) unless response.is_a?(Net::HTTPSuccess)

      parse_json(response)
    end

    def pdf_extraction(time_range: nil, extractor: nil)
      get("/admin/pdf_extraction.json", {time_range: time_range, extractor: extractor}.compact)
    end

    def pipeline_runs
      get("/pipeline_runs.json")
    end

    def pipeline_status
      get("/pipeline_runs/status.json")
    end

    private

    def allowed_base_uri?(uri)
      return true if uri.scheme == "https"

      uri.scheme == "http" && PLAIN_HTTP_HOSTS.include?(uri.host)
    end

    def send_request(uri)
      request = Net::HTTP::Get.new(uri)
      request["Accept"] = "application/json"
      request["User-Agent"] = "sway-api-client/#{VERSION}"
      request["Authorization"] = "Bearer #{@api_key}"
      Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT) do |http|
        http.request(request)
      end
    rescue *NETWORK_ERRORS => e
      raise NetworkError.new(redact("Request to #{uri.host} failed: #{e.class}: #{e.message}"), code: "network_error"), cause: nil
    end

    def parse_json(response)
      JSON.parse(response.body.to_s)
    rescue JSON::ParserError
      message = "Expected JSON, got: #{redact(response.body.to_s)[0, BODY_PREVIEW_LENGTH]}"
      raise Error.new(message, status: response.code.to_i), cause: nil
    end

    def error_for(response)
      status = response.code.to_i
      body = response.body.to_s
      code, message = envelope_fields(body)
      code = code ? redact(code) : "http_#{status}"
      message = message ? redact(message) : redact(body)[0, BODY_PREVIEW_LENGTH]
      message = "HTTP #{status}" if message.empty?

      if status == 429
        retry_after = Integer(response["Retry-After"], exception: false)
        return RateLimitedError.new(message, status: status, code: code, retry_after: retry_after)
      end

      error_class = (status >= 500) ? ServerError : ERRORS_BY_STATUS.fetch(status, Error)
      error_class.new(message, status: status, code: code)
    end

    def envelope_fields(body)
      parsed = JSON.parse(body)
      return [nil, nil] unless parsed.is_a?(Hash)

      error = parsed["error"]
      return [error["code"]&.to_s, error["message"]&.to_s] if error.is_a?(Hash)

      [nil, parsed["message"]&.to_s]
    rescue JSON::ParserError
      [nil, nil]
    end

    def redact(text)
      text.gsub(@api_key, "[FILTERED]")
    end
  end
end
