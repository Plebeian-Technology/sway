# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("mobile", "scripts", "asc")

RSpec.describe AscClient do
  describe ".run_status" do
    it "reports the app and a missing draft without writing to App Store Connect" do
      allow(described_class).to receive(:resolve_app_id).with("vote.sway.app").and_return("1667044338")
      allow(described_class).to receive(:get)
        .with("/v1/apps/1667044338/appStoreVersions?filter[platform]=IOS&limit=10")
        .and_return("data" => [])
      expect(described_class).not_to receive(:post)

      expect { described_class.run_status("vote.sway.app") }
        .to output(/App: vote\.sway\.app \(id 1667044338\)\niOS Version: none/).to_stdout
    end
  end

  describe ".create_ios_version" do
    it "creates an iOS draft with manual release for the existing app" do
      payload = {
        data: {
          type: "appStoreVersions",
          attributes: {platform: "IOS", versionString: "1.0.0", releaseType: "MANUAL"},
          relationships: {app: {data: {type: "apps", id: "1667044338"}}}
        }
      }
      draft = {"id" => "ios-draft"}
      expect(described_class).to receive(:post).with("/v1/appStoreVersions", payload).and_return("data" => draft)

      expect(described_class.create_ios_version("1667044338", "1.0.0")).to eq(draft)
    end
  end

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
    it "checks RGB and alpha screenshot headers without contacting App Store Connect" do
      Dir.mktmpdir do |dir|
        shot = File.join(dir, "01.png")
        header = described_class::PNG_MAGIC + [13, "IHDR", 1290, 2796, 8].pack("Na4NNC")
        File.binwrite(shot, header + [2].pack("C"))
        upload = -> { described_class.run_upload_screenshots("vote.sway.app", dir, replace: false, dry_run: true) }
        expect(&upload).to output(/APP_IPHONE_67.*01.png \(1290x2796/m).to_stdout

        File.binwrite(shot, header + [6].pack("C"))
        expect { expect(&upload).to raise_error(SystemExit) }.to output(/alpha channel/).to_stderr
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
