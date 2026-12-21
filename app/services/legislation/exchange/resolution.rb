# frozen_string_literal: true

module Legislation
  module Exchange
    # @lat: [[bill-exchange#Public bill exchange]]
    class Resolution
      def initialize(catalog:, versions:, clock: -> { Time.now.utc })
        @catalog = catalog
        @versions = versions.dup.freeze
        @clock = clock
      end

      def fetch(number:, kind:, revision:, production: nil, input_digest: nil)
        return production if production&.bytesize&.positive?

        entry = current(number, revision)
        value = entry && artifact(entry, kind, input_digest)
        value || yield
      end

      def covered_bill(locale, number, revision)
        return unless locale.id == @catalog.locale.id && revision.is_a?(Integer) && revision.positive?

        bill = Bill.find_by(sway_locale_id: locale.id, legislative_session_id: @catalog.session.id,
          external_id: number, archived_at: nil)
        accepted = [revision.to_s, "v#{revision}"]
        return unless bill && accepted.include?(bill.external_version.to_s)

        entry = current(number, revision)
        return unless entry && entry["source"] == bill.link && entry["title"] == bill.title
        return bill unless bill.extracted_text.to_s.strip.empty?

        text = artifact(entry, "text", nil)
        return unless text && !text.strip.empty?

        bill.with_lock do
          next unless bill.archived_at.nil? && accepted.include?(bill.external_version.to_s) &&
            bill.sway_locale_id == locale.id && bill.legislative_session_id == @catalog.session.id &&
            bill.external_id == number && bill.link == entry["source"] && bill.title == entry["title"]

          if bill.extracted_text.to_s.strip.empty?
            raise Catalog::Conflict unless bill.update_columns(extracted_text: text.dup.force_encoding("UTF-8"))
          end
          bill
        end
      end

      private

      def current(number, revision)
        entry = @catalog.lookup(number)
        return unless entry && entry["revision"] == revision && entry["number"] == number
        return unless (@clock.call - entry.fetch("verified_at")).between?(0, 86_400)

        entry
      end

      def artifact(entry, kind, input_digest)
        value = entry.fetch("files")[kind]
        return unless value && Batch::KINDS.include?(kind)

        versions = entry.fetch("versions")
        if Batch::DERIVED.include?(kind)
          return unless input_digest && input_digest == entry.dig("inputs", kind)
          return unless Batch.input_digest(entry.except("verified_at"), kind) == input_digest

          relevant = versions.except(*(Batch::DERIVED - [kind]))
          return unless @versions.except(*(Batch::DERIVED - [kind])) == relevant
        else
          stage = {"text" => "extract", "parsed_text" => "parse", "diff" => "diff"}[kind]
          if stage
            return unless versions.key?(stage) && versions[stage] == @versions[stage]
            return unless versions.fetch("extract") == @versions["extract"]
            return if kind == "diff" && versions["parse"] != @versions["parse"]
          end
        end
        value
      end
    end
  end
end
