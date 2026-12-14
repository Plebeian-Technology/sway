# frozen_string_literal: true

class SeedSwayOrganization
  NAME = "Sway"
  ICON_URL = "/images/sway-us-light.png"

  # @lat: [[domain-entities#Organizations and campaigns]]
  def self.run
    organization = Organization.with_name(NAME).find_by(sway_locale_id: nil)
    return if organization.nil? && local_candidates.exists?

    organization ||= Organization.find_or_create_by!(name: NAME, sway_locale_id: nil)
    organization.update!(icon_url: ICON_URL) if organization.icon_url.blank?
    organization
  end

  def self.local_candidates
    Organization.with_name(NAME).where.not(sway_locale_id: nil)
  end
end
