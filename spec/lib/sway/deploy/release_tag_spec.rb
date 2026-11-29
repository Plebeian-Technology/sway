# frozen_string_literal: true

require "spec_helper"
require "stringio"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/release_tag"

RSpec.describe Sway::Deploy::ReleaseTag do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  describe "scripts/deploy/release_tag.rb" do
    it "prints the banner, tags with the release message, pushes the tag, and exits 0" do
      write_fake("git", <<~SH)
        case "$1" in
          tag)
            exit 0
            ;;
          push)
            printf 'To origin\\n * [new tag]         release-42 -> release-42\\n' >&2
            exit 0
            ;;
          *)
            exit 99
            ;;
        esac
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/release_tag.rb",
        env: {
          "SWAY_RELEASE_VERSION" => "42",
          "SWAY_RELEASE_SHA" => "deadbeef",
          "SWAY_DEPLOYED_AT" => "2026-11-27T10:00:00Z"
        },
        chdir: deploy_fake_bin_dir
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(<<~OUT)

        #############################################################################
        deploy.sh -> Tag release-42 and push
        #############################################################################

        To origin
         * [new tag]         release-42 -> release-42
      OUT
      expect(calls_to("git").map(&:args)).to eq([
        ["tag", "-a", "release-42", "deadbeef", "-m", "Release 42 — 2026-11-27T10:00:00Z — deadbeef"],
        ["push", "origin", "release-42"]
      ])
    end

    it "prints the exact skip block, makes zero git calls, and exits 0 with --no-build" do
      write_fake("git", "exit 99")

      result = run_deploy_entry_point(
        "scripts/deploy/release_tag.rb",
        "--no-build",
        chdir: deploy_fake_bin_dir
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(
        "\n" \
        "#############################################################################\n" \
        "deploy.sh -> No release tag: --no-build did not create this image.\n" \
        "#############################################################################\n" \
        "  The release number is inside the image already. Tag by hand if you want\n" \
        "  one, using the number the app reports on /version.\n" \
        "\n"
      )
      expect(calls_to("git")).to be_empty
    end

    it "stops before push and exits non-zero when git tag fails" do
      write_fake("git", <<~SH)
        case "$1" in
          tag)
            printf "fatal: tag 'release-42' already exists\\n" >&2
            exit 128
            ;;
          push)
            exit 99
            ;;
          *)
            exit 99
            ;;
        esac
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/release_tag.rb",
        env: {
          "SWAY_RELEASE_VERSION" => "42",
          "SWAY_RELEASE_SHA" => "deadbeef",
          "SWAY_DEPLOYED_AT" => "2026-11-27T10:00:00Z"
        },
        chdir: deploy_fake_bin_dir
      )

      expect(result.exit_status).to eq(128)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(<<~OUT)

        #############################################################################
        deploy.sh -> Tag release-42 and push
        #############################################################################

        fatal: tag 'release-42' already exists
      OUT
      expect(calls_to("git").map(&:args)).to eq([
        ["tag", "-a", "release-42", "deadbeef", "-m", "Release 42 — 2026-11-27T10:00:00Z — deadbeef"]
      ])
    end

    it "exits non-zero when git push fails" do
      write_fake("git", <<~SH)
        case "$1" in
          tag)
            exit 0
            ;;
          push)
            printf "error: failed to push some refs to 'origin'\\n" >&2
            exit 1
            ;;
          *)
            exit 99
            ;;
        esac
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/release_tag.rb",
        env: {
          "SWAY_RELEASE_VERSION" => "42",
          "SWAY_RELEASE_SHA" => "deadbeef",
          "SWAY_DEPLOYED_AT" => "2026-11-27T10:00:00Z"
        },
        chdir: deploy_fake_bin_dir
      )

      expect(result.exit_status).to eq(1)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(<<~OUT)

        #############################################################################
        deploy.sh -> Tag release-42 and push
        #############################################################################

        error: failed to push some refs to 'origin'
      OUT
      expect(calls_to("git").map(&:args)).to eq([
        ["tag", "-a", "release-42", "deadbeef", "-m", "Release 42 — 2026-11-27T10:00:00Z — deadbeef"],
        ["push", "origin", "release-42"]
      ])
    end

    it "writes to stderr and exits 1 without calling git when release metadata is missing" do
      write_fake("git", "exit 99")

      result = run_deploy_entry_point(
        "scripts/deploy/release_tag.rb",
        env: {
          "SWAY_RELEASE_VERSION" => "42",
          "SWAY_RELEASE_SHA" => ""
        },
        chdir: deploy_fake_bin_dir
      )

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to eq("")
      expect(result.stderr).to include("SWAY_RELEASE_SHA")
      expect(result.stderr).to include("SWAY_DEPLOYED_AT")
      expect(calls_to("git")).to be_empty
    end

    it "writes to stderr and exits 1 on unknown CLI options" do
      write_fake("git", "exit 99")

      result = run_deploy_entry_point(
        "scripts/deploy/release_tag.rb",
        "--bogus",
        chdir: deploy_fake_bin_dir
      )

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to eq("")
      expect(result.stderr).not_to be_empty
      expect(calls_to("git")).to be_empty
    end
  end

  describe ".run" do
    it "exposes TAG_TIMEOUT and PUSH_TIMEOUT constants" do
      expect(described_class::TAG_TIMEOUT).to eq(30)
      expect(described_class::PUSH_TIMEOUT).to eq(120)
    end

    it "accepts explicit release metadata, IO targets, and chdir without ENV" do
      write_fake("git", "exit 0")
      out = StringIO.new
      err = StringIO.new
      original_path = ENV.fetch("PATH", "")

      begin
        ENV["PATH"] = "#{deploy_fake_bin_dir}#{File::PATH_SEPARATOR}#{original_path}"
        status = described_class.run(
          release_version: "7",
          release_sha: "cafebabe",
          deployed_at: "2026-11-27T12:00:00Z",
          out: out,
          err: err,
          chdir: deploy_fake_bin_dir
        )
      ensure
        ENV["PATH"] = original_path
      end

      expect(status).to eq(0)
      expect(err.string).to eq("")
      expect(out.string).to include("deploy.sh -> Tag release-7 and push")
      expect(calls_to("git").map(&:args)).to eq([
        ["tag", "-a", "release-7", "cafebabe", "-m", "Release 7 — 2026-11-27T12:00:00Z — cafebabe"],
        ["push", "origin", "release-7"]
      ])
    end
  end
end
