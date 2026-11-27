# frozen_string_literal: true

require "spec_helper"
require "fileutils"
require "stringio"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/file_upload"

RSpec.describe Sway::Deploy::FileUpload do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  describe "scripts/deploy/file_upload.rb" do
    it "runs both gcloud storage copies in order with banners and absolute local paths, then exits 0" do
      work_dir = File.join(deploy_fake_bin_dir, "workspace")
      FileUtils.mkdir_p(work_dir)
      expected_root = File.realpath(work_dir)

      write_fake("gcloud", <<~SH)
        printf 'copied %s -> %s\n' "$4" "$5"
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/file_upload.rb",
        settings: {"SWAY_GCS_BUCKET_ASSETS" => "my-assets-bucket"},
        chdir: expected_root
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")

      geojson_src = File.join(expected_root, "storage", "geojson")
      seeds_src = File.join(expected_root, "db", "seeds", "data")

      expect(result.stdout).to eq(<<~OUT)

        #############################################################################
        deploy.sh -> Copy geojson files to google cloud gs://my-assets-bucket/
        #############################################################################

        copied #{geojson_src} -> gs://my-assets-bucket/

        #############################################################################
        deploy.sh -> Copy seed file data to google cloud gs://my-assets-bucket/seeds/
        #############################################################################

        copied #{seeds_src} -> gs://my-assets-bucket/seeds/
      OUT

      expect(calls_to("gcloud").map(&:args)).to eq([
        ["storage", "cp", "--recursive", geojson_src, "gs://my-assets-bucket/"],
        ["storage", "cp", "--recursive", seeds_src, "gs://my-assets-bucket/seeds/"]
      ])
    end

    it "prints nothing, makes zero gcloud calls, and exits 0 with --skip-file-upload" do
      write_fake("gcloud", "exit 99")

      result = run_deploy_entry_point(
        "scripts/deploy/file_upload.rb",
        "--skip-file-upload",
        settings: {"SWAY_GCS_BUCKET_ASSETS" => "my-assets-bucket"}
      )

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to eq("")
      expect(result.stderr).to eq("")
      expect(calls_to("gcloud")).to eq([])
    end

    it "prints nothing, makes zero gcloud calls, and exits 0 with --skip-file-uploads" do
      write_fake("gcloud", "exit 99")

      result = run_deploy_entry_point(
        "scripts/deploy/file_upload.rb",
        "--skip-file-uploads",
        settings: {"SWAY_GCS_BUCKET_ASSETS" => "my-assets-bucket"}
      )

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to eq("")
      expect(result.stderr).to eq("")
      expect(calls_to("gcloud")).to eq([])
    end

    it "stops immediately without running the second copy and exits non-zero when the first copy fails" do
      work_dir = File.join(deploy_fake_bin_dir, "workspace")
      FileUtils.mkdir_p(work_dir)
      expected_root = File.realpath(work_dir)

      write_fake("gcloud", <<~SH)
        echo "upload failed" >&2
        exit 7
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/file_upload.rb",
        settings: {"SWAY_GCS_BUCKET_ASSETS" => "my-assets-bucket"},
        chdir: expected_root
      )

      expect(result.exit_status).to eq(7)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(<<~OUT)

        #############################################################################
        deploy.sh -> Copy geojson files to google cloud gs://my-assets-bucket/
        #############################################################################

        upload failed
      OUT

      expect(calls_to("gcloud").map(&:args)).to eq([
        ["storage", "cp", "--recursive", File.join(expected_root, "storage", "geojson"), "gs://my-assets-bucket/"]
      ])
    end

    it "exits non-zero when the second copy fails" do
      work_dir = File.join(deploy_fake_bin_dir, "workspace")
      FileUtils.mkdir_p(work_dir)
      expected_root = File.realpath(work_dir)

      write_fake("gcloud", <<~SH)
        case "$5" in
          */seeds/)
            echo "seed upload failed" >&2
            exit 5
            ;;
          *)
            exit 0
            ;;
        esac
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/file_upload.rb",
        settings: {"SWAY_GCS_BUCKET_ASSETS" => "my-assets-bucket"},
        chdir: expected_root
      )

      expect(result.exit_status).to eq(5)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(<<~OUT)

        #############################################################################
        deploy.sh -> Copy geojson files to google cloud gs://my-assets-bucket/
        #############################################################################


        #############################################################################
        deploy.sh -> Copy seed file data to google cloud gs://my-assets-bucket/seeds/
        #############################################################################

        seed upload failed
      OUT

      expect(calls_to("gcloud").map(&:args)).to eq([
        ["storage", "cp", "--recursive", File.join(expected_root, "storage", "geojson"), "gs://my-assets-bucket/"],
        ["storage", "cp", "--recursive", File.join(expected_root, "db", "seeds", "data"), "gs://my-assets-bucket/seeds/"]
      ])
    end

    it "exits 1 with an error on stderr when SWAY_GCS_BUCKET_ASSETS is missing" do
      result = run_deploy_entry_point("scripts/deploy/file_upload.rb")

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to eq("")
      expect(result.stderr).to include("SWAY_GCS_BUCKET_ASSETS")
    end

    it "exits 1 with an error on stderr when given an unknown option" do
      result = run_deploy_entry_point("scripts/deploy/file_upload.rb", "--bogus")

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to eq("")
      expect(result.stderr).to include("--bogus")
    end
  end

  describe ".run" do
    it "expands a relative repo_root into absolute local paths" do
      out = StringIO.new
      captured_argvs = [] #: Array[Array[String]]
      ok_result = Sway::Deploy::Command::Result.new(exit_status: 0, timed_out: false, output: "")

      allow(SwayDeployConfig).to receive(:fetch).with("SWAY_GCS_BUCKET_ASSETS").and_return("my-assets-bucket")
      allow(Sway::Deploy::Command).to receive(:run) do |argv, timeout:, echo_to:|
        expect(timeout).to eq(Sway::Deploy::FileUpload::DEFAULT_TIMEOUT)
        expect(echo_to).to eq(out)
        captured_argvs << argv
        ok_result
      end

      status = described_class.run(out: out, repo_root: "relative/root")

      expected_root = File.expand_path("relative/root")
      expect(status).to eq(0)
      expect(captured_argvs).to eq([
        ["gcloud", "storage", "cp", "--recursive", File.join(expected_root, "storage", "geojson"), "gs://my-assets-bucket/"],
        ["gcloud", "storage", "cp", "--recursive", File.join(expected_root, "db", "seeds", "data"), "gs://my-assets-bucket/seeds/"]
      ])
    end

    it "returns 1 when a command times out even if exit_status is nil" do
      out = StringIO.new
      timed_out_result = Sway::Deploy::Command::Result.new(exit_status: nil, timed_out: true, output: "")

      allow(SwayDeployConfig).to receive(:fetch).with("SWAY_GCS_BUCKET_ASSETS").and_return("my-assets-bucket")
      allow(Sway::Deploy::Command).to receive(:run).and_return(timed_out_result)

      status = described_class.run(out: out, timeout: 1)

      expect(status).to eq(1)
    end

    it "raises ArgumentError for a negative timeout" do
      expect { described_class.run(timeout: -1) }.to raise_error(ArgumentError)
    end
  end
end
