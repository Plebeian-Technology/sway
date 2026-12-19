# frozen_string_literal: true

module Legislation
  # @lat: [[baltimore-readers#Recover Baltimore bill text]]
  class BaltimoreReaderApi
    BATCH_LIMIT = 10

    def initialize(directory)
      @directory = directory
      connection = Sway::FaradayStack.build(
        base_url: "https://webapi.legistar.com", legislation: true, gate_requests: true,
        retry_options: {max: 0, retry_statuses: [], methods: [:get]}
      ) { |conn| conn.headers["User-Agent"] = "Sway/1.0 (+https://sway.vote)" }
      @client = Legistar::Client.new(connection: connection)
      @download = Legistar::AttachmentFetch.new(connection: connection)
    end

    def fetch(missing)
      pending = missing.reject { |number, _| @directory.join("#{number}.pdf").exist? }
      batch = pending.first(BATCH_LIMIT).to_h
      browser = {} #: Hash[String, Integer]
      offline = false
      batch.each do |number, id|
        check_access!
        next if !offline && save_reader(number, id)

        browser[number] = id
      rescue Legistar::Client::HttpError => e
        raise unless e.status == 404 || e.status == 408 || (500..599).cover?(e.status)

        offline = true unless e.status == 404
        browser[number] = id
      rescue Legistar::Client::Error, Faraday::ConnectionFailed, Faraday::TimeoutError, Faraday::SSLError
        offline = true
        browser[number] = id
      end
      check_access! if browser.any?
      browser
    end

    private

    def check_access!
      status = ProviderGate.status("legistar")
      raise ProviderGate::Deferred, "Legistar requests paused until #{status[:retry_at]}" if status[:health] == "paused"
    end

    def save_reader(number, id)
      rows = @client.matter_attachments(id)
      raise Legistar::Client::ParseError, "Expected a list of attachments" unless rows.is_a?(Array)

      links = Hash.new { |hash, rank| hash[rank] = Set.new } #: Hash[Integer, Set[String]]
      rows.each do |row|
        next unless row.is_a?(Hash)

        label = row["MatterAttachmentName"].to_s.strip
        match = /\A(?:CCB[- ]+)?#{Regexp.escape(number)}[~\s-]+(1st|2nd|3rd)\s+reader(?:\.pdf)?\z/i.match(label)
        next unless match

        url = row["MatterAttachmentHyperlink"]
        next unless url.is_a?(String) && url.match?(%r{\Ahttps://baltimore\.legistar1\.com/baltimore/attachments/[\w-]+\.pdf\z}i)

        links[match[1].to_s.to_i].add(url)
      end
      rank = links.keys.max
      return false unless rank && links.fetch(rank).size == 1

      response = @download.call(links.fetch(rank).first.to_s)
      unless response.status == 200
        raise Legistar::Client::HttpError.new(status: response.status, path: "reader PDF")
      end
      bytes = response.body.to_s
      return false unless bytes.start_with?("%PDF-")

      AtomicWrite.write(@directory.join("#{number}.pdf")) { |path| path.binwrite(bytes) }
      true
    end
  end
end
