# frozen_string_literal: true

require "digest"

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
      pending = missing.reject { |number, _| staged?(number) }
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

    def staged?(number)
      path = @directory.join("#{number}.pdf")
      return false unless path.exist?

      receipt = path.sub_ext(".api.sha256")
      return true unless path.file? && receipt.file? && !path.symlink? && !receipt.symlink?
      return true if path.size > BillPdfCache::MAX_SHARED_PDF_BYTES

      bytes = path.binread
      BillPdfCache.shareable?(bytes) || receipt.binread(65) != Digest::SHA256.hexdigest(bytes)
    end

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

      url = links.fetch(rank).first.to_s
      valid_pdf = ->(body) { BillPdfCache.shareable?(body) }
      bytes = SharedBillAssets.fetch(
        kind: "reader",
        key: url,
        ttl: 24.hours.to_i,
        provider: "legistar",
        validate: valid_pdf,
        max_bytes: Legistar::AttachmentFetch::MAX_ATTACHMENT_BYTES
      ) { download_reader(url) }
      return false unless bytes && valid_pdf.call(bytes)

      pdf = @directory.join("#{number}.pdf")
      AtomicWrite.write(pdf) { |path| path.binwrite(bytes) }
      AtomicWrite.write(pdf.sub_ext(".api.sha256")) { |path| path.write(Digest::SHA256.hexdigest(bytes)) }
      true
    end

    def download_reader(url)
      response = @download.call(url)
      unless response.status == 200
        raise Legistar::Client::HttpError.new(status: response.status, path: "reader PDF")
      end

      response.body.to_s
    end
  end
end
