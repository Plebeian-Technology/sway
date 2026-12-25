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
      pending = {} #: Hash[String, browser_candidate]
      missing.each do |number, id|
        state = staged_state(number)
        next if state == :protected

        pending[number] = {id: id, replace_sha256: state.is_a?(String) ? state : nil}
      end
      yield pending.size if block_given?
      browser = {} #: Hash[String, browser_candidate]
      offline = false
      pending.first(BATCH_LIMIT).each do |number, candidate|
        check_access!
        next if !offline && save_reader(number, candidate[:id], candidate[:replace_sha256])

        browser[number] = candidate
      rescue Legistar::Client::HttpError => e
        raise unless e.status == 404 || e.status == 408 || (500..599).cover?(e.status)

        offline = true unless e.status == 404
        browser[number] = candidate
      rescue Legistar::AttachmentFetch::Rejected
        browser[number] = candidate
      rescue Legistar::Client::Error, Faraday::ConnectionFailed, Faraday::TimeoutError, Faraday::SSLError
        offline = true
        browser[number] = candidate
      end
      check_access! if browser.any?
      browser
    end

    private

    def staged_state(number)
      path = @directory.join("#{number}.pdf")
      return :protected if path.symlink?
      return :missing unless path.exist?

      digest = BaltimoreReaders.api_pdf_digest(path)
      return :protected unless digest

      BillPdfCache.shareable?(path.binread) ? :protected : digest
    rescue Errno::ENOENT, Errno::EISDIR
      :protected
    end

    def check_access!
      status = ProviderGate.status("legistar")
      raise ProviderGate::Deferred, "Legistar requests paused until #{status[:retry_at]}" if status[:health] == "paused"
    end

    def save_reader(number, id, replace_digest)
      rows = @client.matter_attachments(id)
      raise Legistar::Client::ParseError, "Expected a list of attachments" unless rows.is_a?(Array)

      links = {} #: Hash[Integer, Array[[String, String?, String]]]
      rows.each do |row|
        next unless row.is_a?(Hash)
        next unless Legistar::AttachmentUrl.public_pdf_attachment?(row, tenant: Legistar::Client::DEFAULT_CLIENT)

        label = row["MatterAttachmentName"].to_s.strip
        match = /\A(?:CCB[- ]+)?#{Regexp.escape(number)}[~\s-]+(1st|2nd|3rd)\s+reader(?:\.pdf)?\z/i.match(label)
        next unless match

        url = row["MatterAttachmentHyperlink"]
        next unless url.is_a?(String) && url.match?(%r{\Ahttps://baltimore\.legistar1\.com/baltimore/attachments/[\w-]+\.pdf\z}i)

        filename = Paths.upstream_file_name(row["MatterAttachmentFileName"])
        links.fetch(match[1].to_s.to_i) { |rank| links[rank] = [] } << [url, filename, LegistarBillCache.fingerprint(row)]
      end
      rank = links.keys.max
      return false unless rank

      candidates = links.fetch(rank)
      urls = candidates.map(&:first).uniq
      return false unless urls.size == 1

      url = urls.first.to_s
      revisions = candidates.map(&:last).uniq.sort
      filename = candidates.fetch(0)[1]
      if revisions.one? && filename
        key = LegistarBillCache.pdf_key({
          external_id: number, matter_id: id, pdf_url: url, pdf_filename: filename,
          legistar_discovery: {attachment: revisions.first}
        })
      end
      valid_pdf = ->(body) { BillPdfCache.shareable?(body) }
      bytes = SharedBillAssets.fetch(
        kind: key ? "pdf" : "reader",
        key: key ? "public/#{key}" : ["public", id, number, url, revisions].to_json,
        ttl: 24.hours.to_i,
        provider: "legistar",
        validate: valid_pdf,
        max_bytes: Legistar::AttachmentFetch::MAX_ATTACHMENT_BYTES
      ) { download_reader(url) }
      return false unless bytes && valid_pdf.call(bytes)

      pdf = @directory.join("#{number}.pdf")
      begin
        AtomicWrite.write(pdf) do |path|
          path.binwrite(bytes)
          raise Errno::EEXIST unless staged_state(number) == (replace_digest || :missing)
        end
      rescue Errno::EEXIST
        return false
      end
      digest = Digest::SHA256.hexdigest(bytes)
      AtomicWrite.write(pdf.sub_ext(".api.sha256")) { |path| path.write("#{BaltimoreReaders::PUBLIC_RECEIPT_PREFIX}#{digest}") }
      true
    end

    def download_reader(url)
      response = @download.call(url)
      unless response.status == 200
        raise Legistar::Client::HttpError.new(status: response.status, path: "reader PDF")
      end

      response.body.to_s if Legistar::AttachmentUrl.public_pdf?(response.env.url.to_s, tenant: Legistar::Client::DEFAULT_CLIENT)
    end
  end
end
