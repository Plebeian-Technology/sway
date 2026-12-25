# frozen_string_literal: true

require "cgi"
require "json"

# @lat: [[legistar-client-design#What it wraps]]
module Legistar
  class Client
    DEFAULT_CLIENT = "baltimore"
    API_ORIGIN = "https://webapi.legistar.com"
    MATTERS_TTL = 3600
    ATTACHMENT_TEXT_FIELDS = %w[MatterAttachmentName MatterAttachmentFileName MatterAttachmentLastModifiedUtc
      MatterAttachmentLastModified MatterAttachmentRowVersion MatterAttachmentGuid MatterAttachmentMatterVersion
      MatterAttachmentDescription].freeze
    ATTACHMENT_SCALAR_FIELDS = %w[MatterAttachmentId MatterAttachmentMatterId MatterAttachmentIsHyperlink
      MatterAttachmentIsSupportingDocument MatterAttachmentIsPublic MatterAttachmentShowOnInternetPage MatterAttachmentIsMinuteOrder
      MatterAttachmentIsBoardLetter MatterAttachmentAgiloftId MatterAttachmentPrintWithReports MatterAttachmentSort ShowOnInternetPage].freeze

    # @lat: [[hearing-attachment-discovery-internals#matter_id: why it is coerced strictly, twice]]
    ID_MAX = (2**31) - 1 #: Integer

    class Error < StandardError; end

    # @lat: [[legistar-client-design#Why ParseError and HttpError are separate subclasses of Error]]
    class ParseError < Error; end

    # @lat: [[legistar-client-design#Why ParseError and HttpError are separate subclasses of Error]]
    class HttpError < Error
      attr_reader :status, :path

      # @lat: [[legistar-client-design#Why every response body is scrubbed to valid UTF-8 before anything else sees it]]
      def initialize(status:, path:, body: nil)
        @status = status
        @path = path
        snippet = Sway::Utf8.scrub(body)[0, 300] || ""
        super("Legistar API HTTP #{status} for #{path}#{" — #{snippet}" unless snippet.empty?}")
      end
    end

    attr_reader :client

    def initialize(client: DEFAULT_CLIENT, connection: nil)
      @client = client
      @conn = connection || Sway::FaradayStack.legistar
    end

    def get(resource, **odata)
      get_raw(resource, odata)
    end

    # @lat: [[legistar-client-design#Why odata_params only prefixes Symbol keys with "$"]]
    def get_raw(resource, odata_hash)
      path = "/v1/#{@client}/#{resource}"
      params = odata_params(odata_hash)
      token = baltimore_token
      params["token"] = token if token
      with_run_cache(resource, path, params) { request_json(path, params, token) }
    end

    def request_json(path, params, token)
      response = @conn.get(path, params)

      raw = response.body

      # @lat: [[legistar-client-design#Why every response body is scrubbed to valid UTF-8 before anything else sees it]]
      unless response.status.between?(200, 299)
        detail = Sway::Utf8.scrub(raw)
        if response.status == 403
          detail = CGI.unescapeHTML(detail[0, 2048].to_s)[/Reference #[a-f0-9]+(?:\.[a-f0-9]+)+/i]
        elsif token
          detail = nil
        end
        raise HttpError.new(status: response.status, path: path, body: detail)
      end

      # @lat: [[legistar-client-design#Why the already-decoded-body tolerance check lives in get_raw, not parse]]
      return raw if raw.is_a?(::Array) || raw.is_a?(::Hash)

      parse(Sway::Utf8.scrub(raw))
    rescue ParseError
      raise ParseError, "Legistar returned a non-JSON body", cause: nil if token
      raise
    rescue Faraday::Error => e
      raise Error, "Legistar transport error for #{path}: #{e.class.name}", cause: nil if token

      # @lat: [[legistar-client-design#Why every response body is scrubbed to valid UTF-8 before anything else sees it]]
      raise Error,
        "Legistar transport error for #{path}: #{e.class.name}: #{Sway::Utf8.scrub(e.message)[0, 300]}"
    end

    private :request_json

    # @lat: [[legistar-client-design#Why only wrappers with real callers are kept]]

    def matters(shared: false, on_shared_hit: nil, **odata)
      return get("Matters", **odata) unless shared

      shared_collection("Matters", odata, ttl: MATTERS_TTL, on_hit: on_shared_hit,
        validate: ->(rows) { valid_shared_matters?(rows, odata) }) do |rows|
        if rows.is_a?(Array)
          rows.map { |row| row.is_a?(Hash) ? Legislation::LegistarBillCache.matter_snapshot(row) : row }
        else
          rows
        end
      end
    end

    def matter_attachments(matter_id, matter_fingerprint: nil, on_shared_hit: nil, **odata)
      id = coerce_id!(matter_id)
      resource = "Matters/#{id}/Attachments"
      return get(resource, **odata) unless matter_fingerprint

      shared_collection(resource, odata, ttl: Legislation::LegistarBillCache::DISCOVERY_MAX_AGE.to_i,
        revision: matter_fingerprint, on_hit: on_shared_hit,
        validate: ->(rows) { valid_shared_attachments?(rows, id) })
    end

    def matter_histories(matter_id, **odata) = get("Matters/#{coerce_id!(matter_id)}/Histories", **odata)

    def person(id)
      body = get("Persons/#{coerce_id!(id)}")
      raise Error, "Legistar: /Persons/#{id} returned #{body.class} (expected a Hash)" unless body.is_a?(::Hash)

      body #: Hash[String, untyped]
    end

    private

    def with_run_cache(resource, path, params, on_hit: nil)
      traffic = Legislation::Traffic.current
      event = resource.match?(%r{\AEvents/[0-9]+\z})
      if traffic && (event || resource.end_with?("/Attachments", "/EventItems", "/Histories"))
        key = Digest::SHA256.hexdigest([@conn.url_prefix.to_s, path, params.sort].to_json)
        return traffic.legistar_read(key, expected: event ? Hash : Array, on_hit: on_hit) do |skip_cache|
          yield skip_cache
        end
      end
      yield nil
    end

    # @lat: [[pipeline-request-traffic#Reusing public records]]
    def shared_collection(resource, odata, ttl:, validate:, revision: nil, on_hit: nil)
      unless Legislation::SharedBillAssets.enabled? && public_discovery_connection?(odata)
        return get_raw(resource, odata)
      end

      path = "/v1/#{@client}/#{resource}"
      params = odata_params(odata)
      key = [API_ORIGIN, path, params.sort, revision].to_json
      with_run_cache(resource, path, params, on_hit: on_hit) do |skip_cache|
        shared_hit = ->(timestamp) do
          skip_cache&.call
          on_hit&.call(timestamp)
        end
        bytes = Legislation::SharedBillAssets.fetch(
          kind: "legistar", key: key, ttl: ttl, provider: "legistar", max_bytes: Legislation::Traffic::MAX_CACHE_BYTES,
          validate: ->(payload) { validate.call(JSON.parse(payload)) }, on_hit: shared_hit
        ) do
          body = request_json(path, params, nil)
          JSON.generate(block_given? ? yield(body) : body)
        end
        bytes ? JSON.parse(bytes) : raise(ParseError, "Missing shared Legistar response")
      end
    end

    def public_discovery_connection?(odata)
      return false unless Sway::Settings.legislation.legistar_enabled && @conn.url_prefix.origin == API_ORIGIN
      return false if baltimore_token || @conn.url_prefix.userinfo || @conn.url_prefix.query || !@conn.params.empty?
      return false unless @client.match?(/\A[a-z0-9][a-z0-9-]{0,62}\z/)
      return false unless odata.keys.all? { |key| %i[filter orderby top].include?(key) }
      return false if @conn.headers.keys.any? { |key| !%w[Accept Accept-Encoding User-Agent].any? { |header| header.casecmp?(key) } }

      @conn.builder.handlers.all? do |handler|
        [Faraday::Retry::Middleware, Legislation::TrafficMiddleware].include?(handler.klass)
      end
    end

    def valid_shared_matters?(rows, odata)
      return false unless distinct_records?(rows, "MatterId")
      top = odata[:top]
      return false if top.is_a?(Integer) && rows.size > top

      ids = rows.pluck("MatterId")
      upper_id = odata[:filter].to_s[/\AMatterId lt (\d+) and /, 1]
      return false if upper_id && ids.any? { |id| id >= upper_id.to_i }
      return false unless ids.each_cons(2).all? { |first, second| first > second }

      return false unless rows.all? do |row|
        row == Legislation::LegistarBillCache.matter_snapshot(row) &&
          (Legislation::LegistarBillCache::MATTER_FIELDS - ["MatterId"]).all? { |key| row[key].is_a?(String) && row[key].present? } &&
          row.slice(*Legislation::LegistarBillCache::MATTER_REVISION_FIELDS).values.all? { |value| valid_matter_revision?(value) } &&
          Legislation::Paths.external_id_segment(row["MatterFile"]) &&
          Date.iso8601(row["MatterIntroDate"][0, 10])
      end

      rows.map { |row| row["MatterFile"].strip.upcase(:ascii) }.uniq.size == rows.size
    rescue ArgumentError
      false
    end

    def valid_matter_revision?(value)
      value.nil? || value.is_a?(Integer) || (value.is_a?(String) && value.match?(/\A[a-zA-Z0-9+_.:=\/-]*\z/) && !value.include?("://"))
    end

    def valid_shared_attachments?(rows, matter_id)
      distinct_records?(rows, "MatterAttachmentId") && rows.all? do |row|
        (!row.key?("MatterAttachmentMatterId") || row["MatterAttachmentMatterId"] == matter_id) &&
          Legislation::Paths.upstream_file_name(row["MatterAttachmentFileName"]) &&
          AttachmentUrl.public_pdf_attachment?(row, tenant: @client) &&
          row.except("MatterAttachmentHyperlink").all? { |field, value| public_attachment_field?(field, value) }
      end
    end

    def public_attachment_field?(field, value)
      if ATTACHMENT_TEXT_FIELDS.include?(field)
        value.nil? || (value.is_a?(String) && !value.match?(%r{://|(?:\A|\s)//|[?&][\w%-]+=}))
      elsif ATTACHMENT_SCALAR_FIELDS.include?(field)
        value.nil? || value.is_a?(Integer) || value == true || value == false
      else
        field == "MatterAttachmentBinary" && value.nil?
      end
    end

    def distinct_records?(rows, id_key)
      return false unless rows.is_a?(Array) && rows.any? && rows.all? { |row| row.is_a?(Hash) }

      ids = rows.pluck(id_key)
      ids.all? { |id| id.is_a?(Integer) && id.between?(1, ID_MAX) } && ids.uniq.size == ids.size
    end

    # @lat: [[legistar-client-design#Baltimore API access]]
    def baltimore_token
      return unless @client == DEFAULT_CLIENT

      token = EnvSecret.read("BALTIMORE_LEGISTAR_TOKEN")
      return unless token && @conn.url_prefix.origin == API_ORIGIN

      token
    end

    # @lat: [[legistar-client-design#Why odata_params only prefixes Symbol keys with "$"]]
    def odata_params(odata)
      odata.each_with_object({}) do |(key, value), params|
        next if value.nil?

        name = key.is_a?(::Symbol) ? "$#{key}" : key.to_s
        params[name] = value
      end
    end

    def coerce_id!(value)
      case value
      when Integer
        raise Error, "Legistar id must be a positive integer (got #{value})" unless value.positive? && value <= ID_MAX

        value
      when String
        raise Error, "Legistar id must be 1-10 digits (got #{value.inspect})" unless value.match?(/\A\d{1,10}\z/)

        coerced = Integer(value, 10)
        raise Error, "Legistar id out of range (got #{coerced})" unless coerced.positive? && coerced <= ID_MAX

        coerced
      else
        raise Error, "Legistar id must be Integer-coercible (got #{value.class.name})"
      end
    end

    # @lat: [[legistar-client-design#Why every response body is scrubbed to valid UTF-8 before anything else sees it]]
    def parse(body)
      JSON.parse(Sway::Utf8.scrub(body))
    rescue JSON::ParserError => e
      raise ParseError, "Legistar returned a non-JSON body: #{e.message.to_s[0, 200]}"
    end
  end
end
