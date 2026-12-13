# frozen_string_literal: true

module Legislation
  # @lat: [[hearing-fetch-pipeline#The shape of the per-bill artifact]]
  class DocketCityHearings
    Coverage = Data.define(:summary)

    def initialize(config)
      @jurisdiction = config.fetch(:docket_city_jurisdiction)
      @client = DocketCity.new(jurisdiction: @jurisdiction, client: config.fetch(:docket_city_client))
    end

    def call(bill)
      external_id = bill.external_id.to_s.strip.upcase(:ascii)
      matter = @client.matters.find { |row| row["MatterFile"] == external_id }
      slug = matter&.fetch("DocketCitySlug", nil)
      return Coverage.new(summary: nil) unless slug.is_a?(String)

      meetings = events(@client.legislation_page(slug), external_id)
      return Coverage.new(summary: nil) if meetings.empty?

      path = Paths.docket_city_hearings_file(bill.external_id, sway_locale: bill.sway_locale&.name)
      payload = {"source" => "docket_city", "testimony_available" => false, "events" => meetings}
      ArtifactWriter.write(path, JSON.pretty_generate(payload), stage: "fetch_hearings")
      Coverage.new(summary: meeting_summary(meetings))
    rescue DocketCity::Error => e
      SwayLogging.warn("fetch_hearings.docket_city_unavailable", bill_id: bill.id, reason: e.message)
      Coverage.new(summary: nil)
    end

    private

    def meeting_summary(meetings)
      latest = meetings.max_by { |meeting| meeting.fetch("EventDate") }
      return unless latest

      body = latest.fetch("EventBodyName").gsub(/\p{Cf}/, "").gsub(/[[:cntrl:]]/, " ").squish.truncate(120)
      detail = " (#{body})" if body.present?
      count = meetings.map { |meeting| meeting.fetch("source_url") }.uniq.size
      "DocketCity found #{count} #{"meeting".pluralize(count)}. " \
        "Latest listed meeting on #{latest.fetch("EventDate")}#{detail}."
    end

    def events(html, external_id)
      page = Nokogiri::HTML(html)
      return [] unless page.at_css("main .mono")&.text&.strip&.upcase(:ascii) == external_id

      page.css("main a.row").filter_map do |row|
        href = row["href"].to_s
        next unless href.match?(%r{\A/#{Regexp.escape(@jurisdiction)}/meeting/[1-9]\d*\z})

        body = row.at_css(".row-title")&.text&.strip
        date = row.at_css(".row-meta span")&.text&.strip
        next if body.blank? || date.blank?

        parsed_date = begin
          Date.strptime(date, "%b %e, %Y")
        rescue ArgumentError
          next
        end
        {
          "EventDate" => parsed_date.iso8601,
          "EventBodyName" => body,
          "source_url" => "https://www.docketcity.com#{href}",
          "action" => row.at_css(".row-meta span.dot")&.text&.strip.presence,
          "outcome" => row.at_css(".row-meta span.pill")&.text&.strip.presence
        }.compact
      end.uniq
    end
  end
end
