# frozen_string_literal: true

module Legislation
  # @lat: [[hearing-fetch-pipeline#The shape of the per-bill artifact]]
  class DocketCityHearings
    def initialize(config)
      @jurisdiction = config.fetch(:docket_city_jurisdiction)
      @client = DocketCity.new(jurisdiction: @jurisdiction, client: config.fetch(:docket_city_client))
    end

    def call(bill)
      external_id = bill.external_id.to_s.strip.upcase(:ascii)
      matter = @client.matters.find { |row| row["MatterFile"] == external_id }
      slug = matter&.fetch("DocketCitySlug", nil)
      return :docket_city_incomplete unless slug.is_a?(String)

      meetings = events(@client.legislation_page(slug), external_id)
      if meetings.any?
        path = Paths.hearings_file(bill.external_id, sway_locale: bill.sway_locale&.name).sub_ext(".docket_city.json")
        payload = {"source" => "docket_city", "testimony_available" => false, "events" => meetings}
        ArtifactWriter.write(path, JSON.pretty_generate(payload), stage: "fetch_hearings")
      end
      :docket_city_incomplete
    rescue DocketCity::Error => e
      SwayLogging.warn("fetch_hearings.docket_city_unavailable", bill_id: bill.id, reason: e.message)
      :docket_city_incomplete
    end

    private

    def events(html, external_id)
      page = Nokogiri::HTML(html)
      return [] unless page.at_css("main .mono")&.text&.strip&.upcase(:ascii) == external_id

      page.css("main a.row").filter_map do |row|
        href = row["href"].to_s
        next unless href.match?(%r{\A/#{Regexp.escape(@jurisdiction)}/meeting/[1-9]\d*\z})

        body = row.at_css(".row-title")&.text&.strip
        date = row.at_css(".row-meta span")&.text&.strip
        next if body.blank? || date.blank?

        {
          "EventDate" => Date.strptime(date, "%b %e, %Y").iso8601,
          "EventBodyName" => body,
          "source_url" => "https://www.docketcity.com#{href}"
        }
      rescue Date::Error
        next
      end.uniq
    end
  end
end
