# frozen_string_literal: true

require "time"

module Legislation
  # @lat: [[legislation-pipeline#The legislation pipeline#Newest bills are fetched first]]
  module BillOrdering
    class << self
      def sort_metadatas_newest_first(metadatas, prefer_matter_id: false)
        keyed = metadatas.map { |m| [metadata_key(m), m] }
        use_matter_id = prefer_matter_id && keyed.all? { |key, _item| key[3] >= 0 }
        keyed.sort { |a, b| compare_metadata_keys_desc(a[0], b[0], prefer_matter_id: use_matter_id) }
          .map { |_key, item| item }
      end

      def sort_legistar_matters_newest_first(matters)
        keyed = matters.map { |m| [legistar_matter_key(m), m] } #: Array[[Legislation::BillOrdering::legistar_key, Hash[String, untyped]]]
        keyed.sort { |a, b| compare_legistar_keys_desc(a[0], b[0]) }.map { |_key, item| item }
      end

      def sort_congress_entries_newest_first(entries)
        keyed = entries.each_with_index.map { |entry, index| [congress_entry_key(entry, index), entry] }
        keyed.sort { |a, b| compare_congress_keys_desc(a[0], b[0]) }.map { |_key, item| item }
      end

      def sort_bills_newest_first(bills)
        keyed = bills.map { |bill| [bill_key(bill), bill] } #: Array[[Legislation::BillOrdering::metadata_key, Bill]]
        keyed.sort { |a, b| compare_metadata_keys_desc(a[0], b[0]) }.map { |_key, item| item }
      end

      private

      def metadata_key(metadata)
        return bill_key(metadata) if metadata.is_a?(Bill)
        return [nil, [], "", -1, -1] unless metadata.is_a?(Hash)

        raw_date = metadata[:introduction_date]
        raw_date = metadata["introduction_date"] if raw_date.nil?
        ext_id = (metadata[:external_id] || metadata["external_id"]).to_s
        raw_matter_id = metadata[:matter_id]
        raw_matter_id = metadata["matter_id"] if raw_matter_id.nil?
        matter_id = raw_matter_id.is_a?(Integer) ? raw_matter_id : -1
        raw_bill_id = metadata[:id]
        raw_bill_id = metadata["id"] if raw_bill_id.nil?
        bill_id = raw_bill_id.is_a?(Integer) ? raw_bill_id : -1
        [parse_timestamp(raw_date), numeric_segments(ext_id), ext_id, matter_id, bill_id]
      end

      def legistar_matter_key(matter)
        return [nil, -1, [], ""] unless matter.is_a?(Hash)

        raw_id = matter["MatterId"]
        matter_id = raw_id.is_a?(Integer) ? raw_id : -1
        matter_file = matter["MatterFile"].to_s
        [parse_timestamp(matter["MatterIntroDate"]), matter_id, numeric_segments(matter_file), matter_file]
      end

      def congress_entry_key(entry, index)
        return [nil, -1, -1, index] unless entry.is_a?(Hash)

        [parse_timestamp(entry["introducedDate"]), entry["congress"].to_i, entry["number"].to_i, index]
      end

      def bill_key(bill)
        ext_id = bill.external_id.to_s
        [parse_timestamp(bill.introduced_date_time_utc), numeric_segments(ext_id), ext_id, -1, bill.id.to_i]
      end

      def parse_timestamp(raw)
        case raw
        when Time, ActiveSupport::TimeWithZone
          raw.to_f
        when Date
          Time.utc(raw.year, raw.month, raw.day).to_f
        when Integer, Float
          raw.to_f
        when String
          stripped = raw.strip
          return nil if stripped.empty?

          Time.zone&.parse(stripped)&.to_f
        end
      rescue ArgumentError, RangeError
        nil
      end

      def numeric_segments(external_id)
        external_id.to_s.scan(/\d+/).map { |part| part.is_a?(String) ? part.to_i : 0 }
      end

      def compare_timestamps_desc(ts_a, ts_b)
        return 0 if ts_a.nil? && ts_b.nil?
        return 1 if ts_a.nil?
        return -1 if ts_b.nil?

        (ts_b <=> ts_a) || 0
      end

      def compare_metadata_keys_desc(key_a, key_b, prefer_matter_id: false)
        cmp = compare_timestamps_desc(key_a[0], key_b[0])
        return cmp unless cmp == 0

        if prefer_matter_id
          cmp = (key_b[3] <=> key_a[3]) || 0
          return cmp unless cmp == 0
        end

        cmp = (key_b[1] <=> key_a[1]) || 0
        return cmp unless cmp == 0

        cmp = (key_b[2] <=> key_a[2]) || 0
        return cmp unless cmp == 0

        unless prefer_matter_id
          cmp = (key_b[3] <=> key_a[3]) || 0
          return cmp unless cmp == 0
        end

        (key_b[4] <=> key_a[4]) || 0
      end

      def compare_legistar_keys_desc(key_a, key_b)
        cmp = compare_timestamps_desc(key_a[0], key_b[0])
        return cmp unless cmp == 0

        cmp = (key_b[1] <=> key_a[1]) || 0
        return cmp unless cmp == 0

        cmp = (key_b[2] <=> key_a[2]) || 0
        return cmp unless cmp == 0

        (key_b[3] <=> key_a[3]) || 0
      end

      def compare_congress_keys_desc(key_a, key_b)
        cmp = compare_timestamps_desc(key_a[0], key_b[0])
        return cmp unless cmp == 0
        return (key_a[3] <=> key_b[3]) || 0 if key_a[0].nil? && key_b[0].nil?

        cmp = (key_b[1] <=> key_a[1]) || 0
        return cmp unless cmp == 0

        cmp = (key_b[2] <=> key_a[2]) || 0
        return cmp unless cmp == 0

        (key_a[3] <=> key_b[3]) || 0
      end
    end
  end
end
