# frozen_string_literal: true

module Legislation
  # @lat: [[fetch-bills-service-overview#Baltimore discovery during outages]]
  class DocketCity
    class Error < StandardError; end

    PAGE_SIZE = 200
    MAX_PAGES = 20
    GATEWAY = %r{\Ahttps://baltimore\.legistar\.com/Gateway\.aspx\?M=L&ID=([1-9][0-9]{0,9})\z}

    def initialize
      @connection = Sway::FaradayStack.build(
        legislation: true,
        base_url: "https://www.docketcity.com",
        timeout_seconds: 10,
        retry_options: {max: 0, methods: [:get], retry_statuses: []}
      )
    end

    # @lat: [[pipeline-request-traffic#Reusing public records]]
    def matters(&deadline)
      key = "legislation/docket-city/baltimore/v1"
      cached = Rails.cache.read(key)
      if cached
        Traffic.cache_hit("docket_city")
        return cached
      end

      catalog = fetch_catalog(&deadline)
      Rails.cache.write(key, catalog, expires_in: 1.hour)
      catalog
    end

    private

    def fetch_catalog
      records = {} #: Hash[Integer, matter]
      files = Set.new #: Set[String]
      1.upto(MAX_PAGES) do |page|
        yield if block_given?
        rows = fetch_page(page)
        rows.each do |row|
          next if row["file_no"].nil? || row["file_no"] == ""

          id = matter_id(row["source_url"])
          raise Error, "Duplicate DocketCity matter #{id}" if records.key?(id)

          record = matter(row, id)
          raise Error, "Duplicate DocketCity file number" unless files.add?(record.fetch("MatterFile").to_s)

          records[id] = record
        end
        next if rows.size == PAGE_SIZE
        raise Error, "No numbered DocketCity matters" if records.empty?

        return records.values
      end
      raise Error, "DocketCity page limit exceeded"
    end

    def fetch_page(page)
      response = @connection.get("/api/v1/jurisdictions/md/baltimore/legislation", limit: PAGE_SIZE, page: page)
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
      id = source[GATEWAY, 1] if source.is_a?(String)
      raise Error, "Invalid Baltimore matter URL" unless id && id.to_i <= Legistar::Client::ID_MAX

      id.to_i
    end

    def matter(row, id)
      %w[file_no title type status intro_date].each do |key|
        value = row[key]
        raise Error, "Invalid DocketCity #{key}" unless value.is_a?(String) && value.present?
      end
      date = Date.iso8601(row.fetch("intro_date"))
      {
        "MatterId" => id,
        "MatterFile" => row.fetch("file_no").strip.upcase(:ascii),
        "MatterTitle" => row.fetch("title"),
        "MatterTypeName" => row.fetch("type"),
        "MatterStatusName" => row.fetch("status"),
        "MatterIntroDate" => date.iso8601
      }
    rescue ArgumentError
      raise Error, "Invalid DocketCity introduction date"
    end
  end
end
