# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("mobile", "scripts", "asc")

RSpec.describe AscClient do
  describe ".parse_listing_markdown" do
    let(:markdown) do
      <<~MD
        # App Store Listing — Sway (vote.sway.app)

        ## App Information

        - **App Name:** Sway
        - **Subtitle (30 chars):** Vote on bills your reps see
        - **Copyright:** © 2026 Plebeian Technologies Incorporated

        ## Promotional Text (170 chars, editable post-release)

        Vote on the same bills your elected officials are voting on.

        ## Description (4000 chars max)

        First paragraph.

        Second paragraph.

        ## Keywords (100 chars, comma-separated)

        vote,bill,legislation,civic

        ## URLs

        - **Marketing URL:** https://sway.vote
        - **Support URL:** https://sway.vote/support (or mailto:support@sway.vote if /support not yet live)
        - **Privacy Policy URL:** https://sway.vote/privacy
      MD
    end

    it "extracts listing fields and trims parenthetical URL hints" do
      parsed = described_class.parse_listing_markdown(markdown)

      expect(parsed).to eq(
        subtitle: "Vote on bills your reps see",
        copyright: "© 2026 Plebeian Technologies Incorporated",
        promotional_text: "Vote on the same bills your elected officials are voting on.",
        description: "First paragraph.\n\nSecond paragraph.",
        keywords: "vote,bill,legislation,civic",
        marketing_url: "https://sway.vote",
        support_url: "https://sway.vote/support",
        privacy_policy_url: "https://sway.vote/privacy"
      )
    end
  end

  describe ".png_info and .display_type_for_dimensions" do
    it "reads dimensions and rejects alpha on generated iOS store screenshots" do
      shots = Rails.root.glob("mobile/assets/store/ios-screenshots/*.png").sort
      expect(shots).not_to be_empty

      shots.each do |shot|
        info = described_class.png_info(shot)
        expect(info[:has_alpha]).to be(false)
        expect(described_class.display_type_for_dimensions(info[:width], info[:height])).to eq("APP_IPHONE_67")
      end
    end

    it "maps supported iPhone dimensions to App Store Connect display types" do
      expect(described_class.display_type_for_dimensions(1290, 2796)).to eq("APP_IPHONE_67")
      expect(described_class.display_type_for_dimensions(1320, 2868)).to eq("APP_IPHONE_67")
      expect(described_class.display_type_for_dimensions(1179, 2556)).to eq("APP_IPHONE_61")
      expect(described_class.display_type_for_dimensions(1242, 2208)).to eq("APP_IPHONE_55")
      expect(described_class.display_type_for_dimensions(100, 100)).to be_nil
    end
  end
end
