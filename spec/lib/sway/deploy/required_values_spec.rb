# frozen_string_literal: true

require "spec_helper"
require "fileutils"
require "open3"
require "rbconfig"
require "stringio"
require "tmpdir"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/required_values"

RSpec.describe Sway::Deploy::RequiredValues do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  describe "scripts/deploy/required_values.rb" do
    it "exits 0 with empty stdout and stderr when both settings are set and config/credentials.yml.enc exists" do
      Dir.mktmpdir("sway-required-values") do |root|
        FileUtils.mkdir_p(File.join(root, "config"))
        File.write(File.join(root, "config", "credentials.yml.enc"), "encrypted")

        result = run_deploy_entry_point(
          "scripts/deploy/required_values.rb",
          settings: {
            "SWAY_REGISTRY" => "pi.example.internal:5000",
            "SWAY_GCS_BUCKET_ASSETS" => "sway-assets-example"
          },
          chdir: root
        )

        expect(result.exit_status).to eq(0)
        expect(result.stdout).to eq("")
        expect(result.stderr).to eq("")
      end
    end

    it "supports --root DIR when invoked from another working directory" do
      Dir.mktmpdir("sway-required-values") do |root|
        FileUtils.mkdir_p(File.join(root, "config"))
        File.write(File.join(root, "config", "credentials.yml.enc"), "encrypted")

        result = run_deploy_entry_point(
          "scripts/deploy/required_values.rb",
          "--root",
          root,
          settings: {
            "SWAY_REGISTRY" => "pi.example.internal:5000",
            "SWAY_GCS_BUCKET_ASSETS" => "sway-assets-example"
          },
          chdir: deploy_fake_bin_dir
        )

        expect(result.exit_status).to eq(0)
        expect(result.stdout).to eq("")
        expect(result.stderr).to eq("")
      end
    end

    it "exits 1 with a MissingValue message naming SWAY_REGISTRY when SWAY_REGISTRY is missing" do
      Dir.mktmpdir("sway-required-values") do |root|
        FileUtils.mkdir_p(File.join(root, "config"))
        File.write(File.join(root, "config", "credentials.yml.enc"), "encrypted")

        result = run_deploy_entry_point(
          "scripts/deploy/required_values.rb",
          "--root",
          root,
          settings: {
            "SWAY_GCS_BUCKET_ASSETS" => "sway-assets-example"
          }
        )

        expect(result.exit_status).to eq(1)
        expect(result.stdout).to eq("")
        expect(result.stderr).to include("SWAY_REGISTRY")
        expect(result.stderr).not_to include("SWAY_GCS_BUCKET_ASSETS")
      end
    end

    it "exits 1 with a MissingValue message naming SWAY_GCS_BUCKET_ASSETS when SWAY_GCS_BUCKET_ASSETS is missing" do
      Dir.mktmpdir("sway-required-values") do |root|
        FileUtils.mkdir_p(File.join(root, "config"))
        File.write(File.join(root, "config", "credentials.yml.enc"), "encrypted")

        result = run_deploy_entry_point(
          "scripts/deploy/required_values.rb",
          "--root",
          root,
          settings: {
            "SWAY_REGISTRY" => "pi.example.internal:5000"
          }
        )

        expect(result.exit_status).to eq(1)
        expect(result.stdout).to eq("")
        expect(result.stderr).to include("SWAY_GCS_BUCKET_ASSETS")
        expect(result.stderr).not_to include("SWAY_REGISTRY")
      end
    end

    it "exits 1 naming both settings when both SWAY_REGISTRY and SWAY_GCS_BUCKET_ASSETS are missing" do
      Dir.mktmpdir("sway-required-values") do |root|
        FileUtils.mkdir_p(File.join(root, "config"))
        File.write(File.join(root, "config", "credentials.yml.enc"), "encrypted")

        result = run_deploy_entry_point(
          "scripts/deploy/required_values.rb",
          "--root",
          root,
          settings: {}
        )

        expect(result.exit_status).to eq(1)
        expect(result.stdout).to eq("")
        expect(result.stderr).to include("SWAY_REGISTRY")
        expect(result.stderr).to include("SWAY_GCS_BUCKET_ASSETS")
      end
    end

    it "exits 1 with the exact missing-credentials message on stderr when config/credentials.yml.enc is absent" do
      Dir.mktmpdir("sway-required-values") do |root|
        result = run_deploy_entry_point(
          "scripts/deploy/required_values.rb",
          "--root",
          root,
          settings: {
            "SWAY_REGISTRY" => "pi.example.internal:5000",
            "SWAY_GCS_BUCKET_ASSETS" => "sway-assets-example"
          }
        )

        expect(result.exit_status).to eq(1)
        expect(result.stdout).to eq("")
        expect(result.stderr).to eq("deploy.sh: missing config/credentials.yml.enc (required by production boot)\n")
      end
    end

    it "exits 1 when config/credentials.yml.enc is a directory rather than a regular file" do
      Dir.mktmpdir("sway-required-values") do |root|
        FileUtils.mkdir_p(File.join(root, "config", "credentials.yml.enc"))

        result = run_deploy_entry_point(
          "scripts/deploy/required_values.rb",
          "--root",
          root,
          settings: {
            "SWAY_REGISTRY" => "pi.example.internal:5000",
            "SWAY_GCS_BUCKET_ASSETS" => "sway-assets-example"
          }
        )

        expect(result.exit_status).to eq(1)
        expect(result.stdout).to eq("")
        expect(result.stderr).to eq("deploy.sh: missing config/credentials.yml.enc (required by production boot)\n")
      end
    end

    it "exits 1 on invalid CLI options" do
      result = run_deploy_entry_point(
        "scripts/deploy/required_values.rb",
        "--unknown-flag",
        settings: {}
      )

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to eq("")
      expect(result.stderr).to include("invalid option")
    end
  end

  describe ".run" do
    it "exposes the required settings and credentials path constants" do
      expect(described_class::REQUIRED_SETTINGS).to eq(["SWAY_REGISTRY", "SWAY_GCS_BUCKET_ASSETS"])
      expect(described_class::REQUIRED_SETTINGS).to be_frozen
      expect(described_class::CREDENTIALS_RELATIVE_PATH).to eq("config/credentials.yml.enc")
    end

    it "writes MissingValue messages to err without doubling a trailing newline" do
      err = StringIO.new
      allow(SwayDeployConfig).to receive(:require_values!)
        .with("SWAY_REGISTRY", "SWAY_GCS_BUCKET_ASSETS")
        .and_raise(SwayDeployConfig::MissingValue, "missing value line\n")

      status = described_class.run(root: deploy_fake_bin_dir, err: err)

      expect(status).to eq(1)
      expect(err.string).to eq("missing value line\n")
    end

    it "appends a trailing newline when MissingValue message does not end with one" do
      err = StringIO.new
      allow(SwayDeployConfig).to receive(:require_values!)
        .with("SWAY_REGISTRY", "SWAY_GCS_BUCKET_ASSETS")
        .and_raise(SwayDeployConfig::MissingValue, "missing value line")

      status = described_class.run(root: deploy_fake_bin_dir, err: err)

      expect(status).to eq(1)
      expect(err.string).to eq("missing value line\n")
    end

    it "loads and runs under bare ruby without Rails" do
      required_values_rb = File.expand_path("../../../../lib/sway/deploy/required_values.rb", __dir__.to_s)

      Dir.mktmpdir("sway-required-values-bare") do |root|
        FileUtils.mkdir_p(File.join(root, "config"))
        File.write(File.join(root, "config", "credentials.yml.enc"), "encrypted")

        bare_script = <<~RUBY
          require "stringio"
          require_relative #{required_values_rb.inspect}
          abort "Rails unexpectedly defined" if defined?(Rails)
          err = StringIO.new
          status = Sway::Deploy::RequiredValues.run(root: #{root.inspect}, err: err)
          abort "unexpected status=\#{status} err=\#{err.string.inspect}" unless status == 0 && err.string.empty?
        RUBY

        env = {
          "SWAY_REGISTRY" => "pi.example.internal:5000",
          "SWAY_GCS_BUCKET_ASSETS" => "sway-assets-example"
        }
        stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, "-e", bare_script)
        expect(status.exitstatus).to eq(0), "bare ruby failed: stdout=#{stdout} stderr=#{stderr}"
      end
    end
  end
end
