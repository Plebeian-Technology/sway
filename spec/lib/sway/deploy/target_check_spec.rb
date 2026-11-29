# frozen_string_literal: true

require "spec_helper"
require "fileutils"
require "open3"
require "rbconfig"
require "stringio"
require "tmpdir"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/target_check"

RSpec.describe Sway::Deploy::TargetCheck do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  describe "scripts/deploy/target_check.rb" do
    it "exits 0 silently when the target config file exists" do
      Dir.mktmpdir("target-check-") do |config_dir|
        File.write(File.join(config_dir, "deploy.yml"), "service: sway\n")
        File.write(File.join(config_dir, "deploy.spare.yml"), "service: sway\n")

        result = run_deploy_entry_point(
          "scripts/deploy/target_check.rb",
          "spare",
          "--config-dir",
          config_dir
        )

        expect(result.exit_status).to eq(0)
        expect(result.stdout).to eq("")
        expect(result.stderr).to eq("")
      end
    end

    it "lists sorted available practice targets on stderr and exits 1 when target is missing" do
      Dir.mktmpdir("target-check-") do |config_dir|
        File.write(File.join(config_dir, "deploy.yml"), "service: sway\n")
        File.write(File.join(config_dir, "deploy.beta.yml"), "service: sway\n")
        File.write(File.join(config_dir, "deploy.alpha.yml"), "service: sway\n")

        result = run_deploy_entry_point(
          "scripts/deploy/target_check.rb",
          "--config-dir",
          config_dir,
          "missing"
        )

        expect(result.exit_status).to eq(1)
        expect(result.stdout).to eq("")
        expect(result.stderr).to eq(
          "deploy.sh: no config/deploy.missing.yml, so '--target missing' has nothing to read.\n" \
          "           Available targets:\n" \
          "             alpha\n" \
          "             beta\n"
        )
      end
    end

    it "prints the no-practice-machines message on stderr and exits 1 when only deploy.yml exists" do
      Dir.mktmpdir("target-check-") do |config_dir|
        File.write(File.join(config_dir, "deploy.yml"), "service: sway\n")

        result = run_deploy_entry_point(
          "scripts/deploy/target_check.rb",
          "missing",
          "--config-dir",
          config_dir
        )

        expect(result.exit_status).to eq(1)
        expect(result.stdout).to eq("")
        expect(result.stderr).to eq(
          "deploy.sh: no config/deploy.missing.yml, so '--target missing' has nothing to read.\n" \
          "           There are no practice machines. Sway has one machine and\n" \
          "           it serves the public, so every deploy goes there.\n"
        )
      end
    end

    it "exits 0 silently when no target is given" do
      Dir.mktmpdir("target-check-") do |config_dir|
        result = run_deploy_entry_point(
          "scripts/deploy/target_check.rb",
          "--config-dir",
          config_dir
        )

        expect(result.exit_status).to eq(0)
        expect(result.stdout).to eq("")
        expect(result.stderr).to eq("")
      end
    end

    it "exits 0 silently when target is empty" do
      Dir.mktmpdir("target-check-") do |config_dir|
        result = run_deploy_entry_point(
          "scripts/deploy/target_check.rb",
          "",
          "--config-dir",
          config_dir
        )

        expect(result.exit_status).to eq(0)
        expect(result.stdout).to eq("")
        expect(result.stderr).to eq("")
      end
    end

    it "defaults config_dir to config under the current working directory" do
      Dir.mktmpdir("target-check-root-") do |root|
        config_dir = File.join(root, "config")
        FileUtils.mkdir_p(config_dir)
        File.write(File.join(config_dir, "deploy.spare.yml"), "service: sway\n")

        result = run_deploy_entry_point(
          "scripts/deploy/target_check.rb",
          "spare",
          chdir: root
        )

        expect(result.exit_status).to eq(0)
        expect(result.stdout).to eq("")
        expect(result.stderr).to eq("")
      end
    end

    it "writes to stderr and exits 1 on unknown CLI options" do
      result = run_deploy_entry_point("scripts/deploy/target_check.rb", "--bogus")

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to eq("")
      expect(result.stderr).not_to be_empty
    end
  end

  describe ".run" do
    it "returns 0 silently when target is nil" do
      err = StringIO.new
      Dir.mktmpdir("target-check-") do |config_dir|
        status = described_class.run(nil, config_dir: config_dir, err: err)

        expect(status).to eq(0)
        expect(err.string).to eq("")
      end
    end

    it "loads and runs under bare ruby without Rails" do
      target_check_rb = File.expand_path("../../../../lib/sway/deploy/target_check.rb", __dir__.to_s)
      Dir.mktmpdir("target-check-") do |config_dir|
        File.write(File.join(config_dir, "deploy.spare.yml"), "service: sway\n")

        bare_script = <<~RUBY
          require "stringio"
          require_relative #{target_check_rb.inspect}
          abort "Rails unexpectedly defined" if defined?(Rails)
          err = StringIO.new
          status = Sway::Deploy::TargetCheck.run("spare", config_dir: #{config_dir.inspect}, err: err)
          abort "unexpected status: \#{status}" unless status == 0
          abort "unexpected stderr: \#{err.string}" unless err.string.empty?
        RUBY

        _stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-e", bare_script)
        expect(status.exitstatus).to eq(0), "bare ruby failed: #{stderr}"
      end
    end
  end
end
