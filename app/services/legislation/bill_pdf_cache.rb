# frozen_string_literal: true

require "digest"
require "json"

module Legislation
  # @lat: [[legislation-fetch-time-budgets#Verified reuse of bill PDFs]]
  module BillPdfCache
    VERSION = 1
    MAX_AGE = 7.days

    def self.key(metadata, retrieval)
      if retrieval == :generic_html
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

      return unless path.binread(4) == FetchBillsService::PDF_MAGIC_BYTES
      return unless Digest::SHA256.file(path.to_s).hexdigest == receipt&.[](:sha256)

      checked_at
    rescue SystemCallError, IOError
      nil
    end

    def self.fresh?(checked_at)
      checked_at && Time.current.to_i - checked_at < MAX_AGE.to_i
    end

    def self.available?(path, key)
      !matching_receipt(path, key).nil?
    end

    def self.record(dir, key, bytes, stat)
      receipt = {
        version: VERSION, checked_at: Time.current.to_i, key: key,
        size: stat.size, inode: stat.ino, mtime: stat.mtime.to_r.to_s,
        sha256: Digest::SHA256.hexdigest(bytes)
      }
      AtomicWrite.write(dir.join(".bill-pdf.json")) { |tmp| tmp.write(JSON.generate(receipt)) }
    end

    def self.matching_receipt(path, key)
      return if key.nil?

      stored = read_receipt(path.dirname)
      return unless stored

      receipt, recorded_at = stored
      return unless receipt[:version] == VERSION && receipt[:key] == key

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
    private_class_method :matching_receipt, :read_receipt
  end
end
