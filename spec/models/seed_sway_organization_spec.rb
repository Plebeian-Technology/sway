# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db", "seeds", "models", "sway_organization")

RSpec.describe SeedSwayOrganization do
  describe ".run" do
    # @lat: [[domain-entities#Organizations and campaigns]]
    it "seeds one global house organization with the house icon" do
      expect { described_class.run }.to change(Organization, :count).by(1)

      organization = Organization.find_by!(name: described_class::NAME)
      expect(organization.sway_locale_id).to be_nil
      expect(organization.icon_url).to eq(described_class::ICON_URL)
      expect { described_class.run }.not_to change(Organization, :count)
    end

    it "defers creation if a local record needs review" do
      local = create(:organization, name: described_class::NAME)

      expect { described_class.run }.not_to change(Organization, :count)
      expect(local.reload.sway_locale_id).to be_present
    end

    it "keeps an icon somebody has changed" do
      organization = described_class.run
      organization.update!(icon_url: "/images/other.png")

      described_class.run

      expect(organization.reload.icon_url).to eq("/images/other.png")
    end
  end
end
