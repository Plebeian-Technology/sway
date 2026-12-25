# frozen_string_literal: true

require "digest"
require "json"

module Legislation
  # @lat: [[legislation-fetch-time-budgets#Incremental Baltimore discovery]]
  module LegistarBillCache
    LOCALE = "baltimore-maryland-united_states"
    VERSION = 1
    DISCOVERY_MAX_AGE = 1.day
    MATTER_FIELDS = %w[MatterId MatterFile MatterTitle MatterTypeName MatterStatusName MatterIntroDate].freeze
    MATTER_REVISION_FIELDS = %w[MatterLastModifiedUtc MatterLastModified MatterRowVersion MatterGuid MatterVersion].freeze

    def self.previous_metadata(matter, sway_locale:)
      external_id = Paths.external_id_segment(matter["MatterFile"].to_s)
      matter_id = matter["MatterId"]
      return unless external_id && matter_id.is_a?(Integer)

      metadata = read_object(Paths.bill_metadata_file(external_id, sway_locale: sway_locale))
      metadata if metadata && metadata[:source].nil? &&
        metadata[:external_id] == external_id && metadata[:matter_id] == matter_id
    end

    def self.attachment_checked_at(matter, metadata)
      discovery = metadata&.[](:legistar_discovery)
      return unless discovery.is_a?(Hash) && discovery[:version] == VERSION && discovery[:matter] == matter_fingerprint(matter)

      checked_at = discovery[:checked_at]
      checked_at if checked_at.is_a?(Integer) && checked_at <= Time.current.to_i
    end

    def self.reusable_attachments?(checked_at)
      return false unless checked_at && (Time.current.to_i - checked_at).between?(0, DISCOVERY_MAX_AGE.to_i - 1)

      Traffic.cache_hit("legistar")
      true
    end

    def self.discovery(matter, primary)
      {
        version: VERSION,
        checked_at: Time.current.to_i,
        matter: matter_fingerprint(matter),
        attachment: primary ? fingerprint(primary) : nil
      }
    end

    def self.pdf_key(metadata)
      discovery = metadata[:legistar_discovery]
      return unless discovery.is_a?(Hash) && discovery[:attachment].present?

      fingerprint(metadata.slice(:external_id, :matter_id, :pdf_url, :pdf_filename).merge(attachment: discovery[:attachment]))
    end

    def self.read_object(path)
      data = JSON.parse(path.read, symbolize_names: true)
      data if data.is_a?(Hash)
    rescue JSON::ParserError, SystemCallError, IOError
      nil
    end

    def self.fingerprint(record)
      Digest::SHA256.hexdigest(JSON.generate(record.sort.to_h))
    end

    def self.matter_snapshot(matter)
      matter.slice(*MATTER_FIELDS, *MATTER_REVISION_FIELDS)
    end

    def self.matter_fingerprint(matter)
      fingerprint(matter_snapshot(matter))
    end

    private_class_method :read_object
  end
end
