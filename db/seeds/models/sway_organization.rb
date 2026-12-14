# frozen_string_literal: true

class SeedSwayOrganization
  NAME = Organization::HOUSE_NAME
  ICON_URL = "/images/sway-us-light.png"

  # @lat: [[domain-entities#Organizations and campaigns]]
  def self.run
    Organization.transaction do
      organization = Organization.find_by(house: true) || Organization.with_name(NAME).find_by(sway_locale_id: nil)
      next if organization.nil? && local_candidates.exists?

      organization ||= Organization.new(name: NAME)
      organization.house = true
      organization.icon_url = ICON_URL if organization.icon_url.blank?
      organization.save! if organization.changed?
      organization
    end
  end

  def self.local_candidates
    Organization.with_name(NAME).where.not(sway_locale_id: nil)
  end
end
