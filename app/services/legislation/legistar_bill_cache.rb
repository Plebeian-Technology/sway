# frozen_string_literal: true

require "digest"
require "json"

module Legislation
  # @lat: [[legislation-fetch-time-budgets#Incremental Baltimore discovery]]
  module LegistarBillCache
    LOCALE = "baltimore-maryland-united_states"
    VERSION = 1
    DISCOVERY_MAX_AGE = 1.day
    PDF_MAX_AGE = 7.days

    def self.previous_metadata(matter)
      external_id = Paths.external_id_segment(matter["MatterFile"].to_s)
      matter_id = matter["MatterId"]
      return unless external_id && matter_id.is_a?(Integer)

      metadata = read_object(Paths.bill_metadata_file(external_id, sway_locale: LOCALE))
      metadata if metadata && metadata[:source].nil? &&
        metadata[:external_id] == external_id && metadata[:matter_id] == matter_id
    end

    def self.reusable_metadata?(matter, metadata)
      discovery = metadata&.[](:legistar_discovery)
      return false unless discovery.is_a?(Hash) && fresh?(discovery, DISCOVERY_MAX_AGE) && discovery[:matter] == fingerprint(matter)

      Traffic.cache_hit("legistar")
      true
    end

    def self.discovery(matter, primary)
      {
        version: VERSION,
        checked_at: Time.current.to_i,
        matter: fingerprint(matter),
        attachment: primary ? fingerprint(primary) : nil
      }
    end

    def self.pdf_key(metadata)
      discovery = metadata[:legistar_discovery]
      return unless discovery.is_a?(Hash) && discovery[:attachment].present?

      fingerprint(metadata.slice(:external_id, :matter_id, :pdf_url, :pdf_filename).merge(attachment: discovery[:attachment]))
    end

    # @lat: [[legislation-fetch-time-budgets#Verified reuse of bill PDFs]]
    def self.reusable_pdf?(dir, filename, key)
      return false if key.nil?

      receipt = read_object(pdf_receipt_path(dir))
      return false unless receipt && fresh?(receipt, PDF_MAX_AGE) && receipt[:key] == key

      path = dir.join(filename)
      return false unless path.file? && !path.symlink? && path.size == receipt[:size]
      return false unless path.binread(4) == FetchBillsService::PDF_MAGIC_BYTES
      return false unless Digest::SHA256.file(path.to_s).hexdigest == receipt[:sha256]

      Traffic.cache_hit("legistar")
      true
    rescue SystemCallError, IOError
      false
    end

    def self.record_pdf(dir, key, bytes)
      receipt = {
        version: VERSION, checked_at: Time.current.to_i, key: key,
        size: bytes.bytesize, sha256: Digest::SHA256.hexdigest(bytes)
      }
      AtomicWrite.write(pdf_receipt_path(dir)) { |tmp| tmp.write(JSON.generate(receipt)) }
    end

    def self.read_object(path)
      data = JSON.parse(path.read, symbolize_names: true)
      data if data.is_a?(Hash)
    rescue JSON::ParserError, SystemCallError, IOError
      nil
    end

    def self.fresh?(record, max_age)
      return false unless record.is_a?(Hash) && record[:version] == VERSION

      checked_at = record[:checked_at]
      return false unless checked_at.is_a?(Integer)

      (Time.current.to_i - checked_at).between?(0, max_age.to_i - 1)
    end

    def self.fingerprint(record)
      Digest::SHA256.hexdigest(JSON.generate(record.sort.to_h))
    end

    def self.pdf_receipt_path(dir)
      dir.join(".legistar-pdf.json")
    end

    private_class_method :read_object, :fresh?, :fingerprint, :pdf_receipt_path
  end
end
