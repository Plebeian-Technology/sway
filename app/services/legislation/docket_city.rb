# frozen_string_literal: true

module Legislation
  # @lat: [[fetch-bills-service-overview#Baltimore discovery during outages]]
  class DocketCity
    class Error < StandardError; end

    PAGE_SIZE = 200
    MAX_PAGES = 20
    CATALOG_TTL = 3600
    CATALOG_FIELDS = %w[file_no title type status intro_date source_url].freeze
    SLUG = /\A[a-z0-9][a-z0-9_-]{0,199}\z/

    def self.direct?(config)
      config[:docket_city_jurisdiction].present? && !Sway::Settings.legislation.legistar_enabled
    end

    def self.gateway_host(client)
      unless client.is_a?(String) && client.match?(/\A[a-z0-9][a-z0-9-]{0,62}\z/)
        raise ArgumentError, "Invalid DocketCity client"
      end
      "#{client}.legistar.com"
    end

    def initialize(jurisdiction:, client:)
      unless jurisdiction.is_a?(String) && jurisdiction.match?(%r{\A[a-z]{2}/[a-z0-9][a-z0-9-]{0,99}\z})
        raise ArgumentError, "Invalid DocketCity jurisdiction"
      end
      host = self.class.gateway_host(client)

      @jurisdiction = jurisdiction
      @cache_key = "legislation/docket-city/#{jurisdiction}/#{client}/v3"
      @gateway = %r{\Ahttps://#{Regexp.escape(host)}/Gateway\.aspx\?M=L&ID=([1-9][0-9]{0,9})\z}
      @connection = Sway::FaradayStack.build(
        legislation: true,
        base_url: "https://www.docketcity.com",
        timeout_seconds: 10,
        retry_options: {
          max: 2, interval: 0.5, backoff_factor: 2,
          methods: [:get], retry_statuses: [],
          exceptions: Sway::FaradayStack::TRANSPORT_RETRY_EXCEPTIONS
        }
      )
    end

    # @lat: [[pipeline-request-traffic#Reusing public records]]
    def matters(&deadline)
      cached = Rails.cache.read(@cache_key)
      if cached
        Traffic.cache_hit("docket_city")
        return cached
      end

      catalog, checked_at = if SharedBillAssets.enabled?
        shared_matters(&deadline)
      else
        [fetch_catalog(&deadline), nil]
      end
      ttl = checked_at ? CATALOG_TTL - (Time.current.to_f - checked_at) : CATALOG_TTL
      Rails.cache.write(@cache_key, catalog, expires_in: ttl) if ttl.positive?
      catalog
    end

    def legislation_page(slug)
      raise Error, "Invalid DocketCity slug" unless SLUG.match?(slug)

      response = @connection.get("/#{@jurisdiction}/legislation/#{slug}")
      raise Error, "DocketCity HTTP #{response.status}" unless response.status == 200

      response.body.to_s
    rescue Faraday::Error => e
      raise Error, "DocketCity detail request failed (#{e.class})"
    end

    private

    def shared_matters(&deadline)
      catalog = nil #: Array[matter]?
      checked_at = nil #: Integer?
      payload = SharedBillAssets.fetch(
        kind: "catalog", key: @cache_key, provider: "docket_city", ttl: CATALOG_TTL,
        validate: ->(bytes) { !shared_catalog(bytes).nil? }, max_bytes: Traffic::MAX_CACHE_BYTES,
        on_hit: ->(timestamp) { checked_at = timestamp }
      ) do
        rows = [] #: Array[Hash[String, String]]
        catalog = fetch_catalog(source_rows: rows, &deadline)
        JSON.generate(rows)
      end
      parsed = catalog || (shared_catalog(payload) if payload)
      return [parsed, checked_at] if parsed

      raise Error, "Invalid shared DocketCity catalog"
    end

    def fetch_catalog(source_rows: nil)
      records = {} #: Hash[Integer, matter]
      files = Set.new #: Set[String]
      1.upto(MAX_PAGES) do |page|
        yield if block_given?
        rows = fetch_page(page)
        add_matters(rows, records, files, source_rows: source_rows)
        next if rows.size == PAGE_SIZE
        raise Error, "No numbered DocketCity matters" if records.empty?

        return records.values
      end
      raise Error, "DocketCity page limit exceeded"
    end

    def shared_catalog(bytes)
      rows = JSON.parse(bytes)
      return unless rows.is_a?(Array) && rows.size.between?(1, PAGE_SIZE * MAX_PAGES - 1)
      return unless rows.all? { |row| row.is_a?(Hash) }

      records = {} #: Hash[Integer, matter]
      add_matters(rows, records, Set.new)
      records.values if records.size == rows.size
    rescue Error, JSON::ParserError
      nil
    end

    def add_matters(rows, records, files, source_rows: nil)
      rows.each do |row|
        next if row["file_no"].nil? || row["file_no"] == ""

        id = matter_id(row["source_url"])
        raise Error, "Duplicate DocketCity matter #{id}" if records.key?(id)

        record = matter(row, id)
        raise Error, "Duplicate DocketCity file number" unless files.add?(record.fetch("MatterFile").to_s)

        records[id] = record
        next unless source_rows

        source_row = row.slice(*CATALOG_FIELDS)
        slug = record["DocketCitySlug"]
        source_row["slug"] = slug if slug.is_a?(String)
        passed_date = record["DocketCityPassedDate"]
        source_row["passed_date"] = passed_date if passed_date.is_a?(String)
        source_rows.push(source_row)
      end
    end

    def fetch_page(page)
      response = @connection.get("/api/v1/jurisdictions/#{@jurisdiction}/legislation", limit: PAGE_SIZE, page: page)
      raise Error, "DocketCity HTTP #{response.status}" unless response.status == 200

      payload = JSON.parse(response.body.to_s)
      rows = payload["results"] if payload.is_a?(Hash)
      raise Error, "Invalid DocketCity results" unless rows.is_a?(Array) && rows.size <= PAGE_SIZE

      raise Error, "Invalid DocketCity row" unless rows.all? { |row| row.is_a?(Hash) }

      rows
    rescue Faraday::Error, JSON::ParserError => e
      raise Error, "DocketCity page #{page} failed (#{e.class})"
    end

    def matter_id(source)
      id = source[@gateway, 1] if source.is_a?(String)
      raise Error, "Invalid DocketCity matter URL" unless id && id.to_i <= Legistar::Client::ID_MAX

      id.to_i
    end

    def matter(row, id)
      %w[file_no title type status intro_date].each do |key|
        value = row[key]
        raise Error, "Invalid DocketCity #{key}" unless value.is_a?(String) && value.present?
      end
      date = Date.iso8601(row.fetch("intro_date"))
      result = {
        "MatterId" => id,
        "MatterFile" => row.fetch("file_no").strip.upcase(:ascii),
        "MatterTitle" => row.fetch("title"),
        "MatterTypeName" => row.fetch("type"),
        "MatterStatusName" => row.fetch("status"),
        "MatterIntroDate" => date.iso8601
      } #: matter
      slug = row["slug"]
      result["DocketCitySlug"] = slug if slug.is_a?(String) && SLUG.match?(slug)
      passed_date = optional_iso_date(row["passed_date"])
      result["DocketCityPassedDate"] = passed_date if passed_date
      result
    rescue ArgumentError
      raise Error, "Invalid DocketCity introduction date"
    end

    def optional_iso_date(value)
      return unless value.is_a?(String) && value.match?(/\A\d{4}-\d{2}-\d{2}\z/)

      Date.iso8601(value).iso8601
    rescue ArgumentError
      nil
    end
  end
end
