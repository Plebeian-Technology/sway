# frozen_string_literal: true

require "base64"
require "json"

module Legislation
  module Exchange
    # @lat: [[bill-exchange#Public bill exchange]]
    class Catalog
      class Conflict < StandardError; end

      attr_reader :locale, :session

      def initialize(locale:, session:, bills: Bill, records: BillExchangeEntry)
        raise Conflict unless locale.id && session.id && session.sway_locale_id == locale.id

        @locale = locale
        @session = session
        @bills = bills.unscoped.where(sway_locale_id: locale.id)
        @records = records.where(legislative_session_id: session.id)
      end

      def apply(entries, dry_run: true)
        raise ArgumentError unless [true, false].include?(dry_run)

        results = {created: 0, revised: 0, unchanged: 0}
        seen = {}
        @records.transaction do
          entries.each do |entry|
            check_scope(entry)
            number = entry.fetch("number").upcase
            raise Conflict if seen[number]
            seen[number] = true
            record = find(number)
            timestamp = entry.fetch("verified_at") { record ? record.verified_at : Time.now.utc }
            entry = entry.except("verified_at")
            entry = entry.merge("files" => normalized(entry.fetch("files")))
            previous = record && decode(record)
            action = classify(previous, entry)
            raise Conflict if record && action == :revised && timestamp < record.verified_at

            results[action] += 1
            next if dry_run
            if action == :unchanged
              record.update!(verified_at: timestamp) if timestamp > record.verified_at
              next
            end

            row = record || @records.new(external_id: number)
            row.update!(payload: encode(entry), verified_at: timestamp)
          end
        end
        results
      end

      def lookup(number)
        record = find(number.upcase)
        return unless record

        decode(record).merge("verified_at" => record.verified_at.utc)
      end

      private

      def check_scope(entry)
        raise Conflict unless entry.fetch("jurisdiction") == @locale.name && entry.fetch("session") == @session.name
      end

      def find(number)
        matches = @bills.where("UPPER(external_id) = ?", number).limit(2).pluck(:legislative_session_id, :archived_at)
        raise Conflict unless matches.empty? || matches == [[@session.id, nil]]

        @records.find_by(external_id: number)
      end

      def normalized(files)
        files.to_h do |kind, bytes|
          [kind, (kind == "pdf") ? bytes.b : bytes.dup.force_encoding("UTF-8")]
        end
      end

      def encode(entry)
        encoded = entry.fetch("files").transform_values { |data| Base64.strict_encode64(data) }
        JSON.generate(entry.merge("files" => encoded))
      end

      def decode(record)
        entry = JSON.parse(record.payload)
        check_scope(entry)
        entry.fetch("files").transform_values! { |data| Base64.strict_decode64(data) }
        entry.merge("files" => normalized(entry.fetch("files")))
      end

      def classify(previous, entry)
        return :created unless previous
        return :unchanged if previous == entry

        old = previous.fetch("revision")
        revision = entry.fetch("revision")
        raise Conflict if revision < old
        return :revised if revision > old

        raise Conflict unless previous.except("files", "versions", "inputs") == entry.except("files", "versions", "inputs")
        old_files = previous.fetch("files")
        files = entry.fetch("files")
        raise Conflict unless old_files.except("summary", "positions") == files.except("summary", "positions")

        %w[summary positions].each do |kind|
          next unless old_files.key?(kind) && old_files[kind] != files[kind]
          next if previous.dig("versions", kind) != entry.dig("versions", kind)
          next if previous.dig("inputs", kind) != entry.dig("inputs", kind)

          raise Conflict
        end
        :revised
      end
    end
  end
end
