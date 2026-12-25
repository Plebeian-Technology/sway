# frozen_string_literal: true

require "digest"
require "json"

module Legislation
  # @lat: [[legislation-fetch-time-budgets#Verified reuse of bill PDFs]]
  module BillPdfCache
    VERSION = 1
    PUBLIC_RECEIPT_VERSION = 1
    MAX_AGE = 7.days

    MAX_SHARED_PDF_BYTES = 32 * 1024 * 1024

    def self.shareable?(body)
      return false if body.bytesize > MAX_SHARED_PDF_BYTES || !body.byteslice(0, 9).to_s.b.match?(/\A%PDF-\d\.\d\b/)

      tail = body.byteslice(-[1024, body.bytesize].min, 1024).to_s.b
      tail.match?(/%%EOF[\x00\t\n\f\r ]*\z/)
    end

    def self.key(metadata, retrieval)
      if %i[generic_html congress_dot_gov congress].include?(retrieval)
        url = metadata[:pdf_url]
        Digest::SHA256.hexdigest(url) if url.is_a?(String) && url.present?
      else
        LegistarBillCache.pdf_key(metadata)
      end
    end

    def self.verified_at(dir, filename, key)
      path = dir.join(filename)
      receipt = matching_receipt(path, key)
      checked_at = receipt&.[](:checked_at)
      return unless checked_at.is_a?(Integer) && checked_at <= Time.current.to_i

      checked_at if verified_digest(path, receipt)
    end

    def self.public_pdf_identity(path)
      receipt = matching_receipt(path, nil, public_only: true)
      provider = receipt&.[](:public_provider)
      return unless provider.is_a?(String)

      digest = verified_digest(path, receipt)
      [provider, digest] if digest
    end

    def self.fresh?(checked_at)
      checked_at && Time.current.to_i - checked_at < MAX_AGE.to_i
    end

    def self.available?(path, key)
      !matching_receipt(path, key).nil?
    end

    def self.record(dir, key, bytes, stat, checked_at: Time.current.to_i, public_provider: nil)
      receipt = {
        version: VERSION, checked_at: checked_at, key: key,
        size: stat.size, inode: stat.ino, mtime: stat.mtime.to_r.to_s,
        sha256: Digest::SHA256.hexdigest(bytes)
      }
      if public_provider
        receipt[:public_provider] = public_provider
        receipt[:public_version] = PUBLIC_RECEIPT_VERSION
      end
      AtomicWrite.write(dir.join(".bill-pdf.json")) { |tmp| tmp.write(JSON.generate(receipt)) }
    end

    def self.verified_digest(path, receipt)
      expected = receipt&.[](:sha256)
      return unless expected.is_a?(String) && path.binread(4) == FetchBillsService::PDF_MAGIC_BYTES

      expected if Digest::SHA256.file(path.to_s).hexdigest == expected
    rescue SystemCallError, IOError
      nil
    end

    def self.matching_receipt(path, key, public_only: false)
      return unless key || public_only

      stored = read_receipt(path.dirname)
      return unless stored

      receipt, recorded_at = stored
      return unless receipt[:version] == VERSION && (public_only ? receipt[:public_provider] : receipt[:key] == key)
      return if public_only && receipt[:public_provider] == "legistar" && receipt[:public_version] != PUBLIC_RECEIPT_VERSION

      stat = path.lstat
      return unless stat.file? && stat.size == receipt[:size]

      if receipt.key?(:inode)
        receipt if stat.ino == receipt[:inode] && stat.mtime.to_r.to_s == receipt[:mtime]
      elsif stat.mtime <= recorded_at
        receipt
      end
    rescue SystemCallError, IOError
      nil
    end

    def self.read_receipt(dir)
      path = dir.join(".bill-pdf.json")
      path = dir.join(".legistar-pdf.json") unless path.exist?
      path.open do |file|
        data = JSON.parse(file.read, symbolize_names: true)
        [data, file.stat.mtime] if data.is_a?(Hash)
      end
    rescue JSON::ParserError, SystemCallError, IOError
      nil
    end
    private_class_method :matching_receipt, :read_receipt, :verified_digest
  end
end
