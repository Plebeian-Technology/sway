# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"
require "stringio"
require "tmpdir"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/litestream_key"

# @lat: [[litestream-credential#Why the destination is read out of the deploy configuration]]
RSpec.describe Sway::Deploy::LitestreamKey do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  describe "scripts/deploy/litestream_key.rb" do
    it "skips the provisioning script for a validated private replica" do
      result = run_deploy_entry_point(
        "scripts/deploy/litestream_key.rb", "--script-path", "/usr/bin/false",
        env: {SwayDeployConfig::FILE_VARIABLE => File.expand_path(SwayDeployConfig::TEST_FILE)}
      )

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to include("skipped: private replica")
      expect(result.stderr).to eq("")
    end

    it "refuses a misconfigured private replica before provisioning" do
      result = run_deploy_entry_point(
        "scripts/deploy/litestream_key.rb", "--script-path", "/usr/bin/true",
        settings: {"SWAY_LITESTREAM_BACKEND" => "s3"}
      )

      expect(result.exit_status).not_to eq(0)
      expect(result.stderr).to include("SWAY_BACKUP_S3_ENDPOINT")
    end

    it "runs the provisioning script once in production, preserves its output, and exits 0" do
      Dir.mktmpdir("sway-litestream-key-ok", deploy_tmp_dir) do |dir|
        runs_log = File.join(dir, "runs.log")
        fixture_script = File.join(dir, "provision-litestream-key.sh")
        File.write(fixture_script, <<~SH)
          #!/usr/bin/env bash
          set -euo pipefail
          printf 'run\\n' >> "#{runs_log}"
          printf 'provisioned litestream key\\n'
          printf 'stderr line\\n' >&2
        SH
        File.chmod(0o755, fixture_script)

        result = run_deploy_entry_point(
          "scripts/deploy/litestream_key.rb",
          "--script-path",
          fixture_script
        )

        expected_output = "\n" \
          "#############################################################################\n" \
          "deploy.sh -> Provision Litestream GCS keyfile on the replication host\n" \
          "#############################################################################\n\n" \
          "provisioned litestream key\n" \
          "stderr line\n"

        expect(result.exit_status).to eq(0)
        expect(result.stderr).to eq("")
        expect(result.stdout).to eq(expected_output)
        expect(File.readlines(runs_log).length).to eq(1)
      end
    end

    it "treats an empty --target as production and runs the provisioning script" do
      Dir.mktmpdir("sway-litestream-key-empty-target", deploy_tmp_dir) do |dir|
        runs_log = File.join(dir, "runs.log")
        fixture_script = File.join(dir, "provision-litestream-key.sh")
        File.write(fixture_script, <<~SH)
          #!/usr/bin/env bash
          set -euo pipefail
          printf 'run\\n' >> "#{runs_log}"
          printf 'ran for empty target\\n'
        SH
        File.chmod(0o755, fixture_script)

        result = run_deploy_entry_point(
          "scripts/deploy/litestream_key.rb",
          "--target",
          "",
          "--script-path",
          fixture_script
        )

        expect(result.exit_status).to eq(0)
        expect(result.stdout).to include("ran for empty target\n")
        expect(File.readlines(runs_log).length).to eq(1)
      end
    end

    it "prints the skip line, does not run the script, and exits 0 when --target spare is passed" do
      Dir.mktmpdir("sway-litestream-key-skip", deploy_tmp_dir) do |dir|
        marker_file = File.join(dir, "ran")
        fixture_script = File.join(dir, "provision-litestream-key.sh")
        File.write(fixture_script, <<~SH)
          #!/usr/bin/env bash
          touch "#{marker_file}"
          exit 99
        SH
        File.chmod(0o755, fixture_script)

        result = run_deploy_entry_point(
          "scripts/deploy/litestream_key.rb",
          "--target",
          "spare",
          "--script-path",
          fixture_script
        )

        expected_output = "\n" \
          "#############################################################################\n" \
          "deploy.sh -> Provision Litestream GCS keyfile on the replication host\n" \
          "#############################################################################\n\n" \
          "  skipped: practice run does not run Litestream.\n"

        expect(result.exit_status).to eq(0)
        expect(result.stderr).to eq("")
        expect(result.stdout).to eq(expected_output)
        expect(File.exist?(marker_file)).to be(false)
      end
    end

    it "exits with the failing script's non-zero status and preserves its output" do
      Dir.mktmpdir("sway-litestream-key-fail", deploy_tmp_dir) do |dir|
        fixture_script = File.join(dir, "provision-litestream-key.sh")
        File.write(fixture_script, <<~SH)
          #!/usr/bin/env bash
          printf 'bw item missing\\n' >&2
          exit 23
        SH
        File.chmod(0o755, fixture_script)

        result = run_deploy_entry_point(
          "scripts/deploy/litestream_key.rb",
          "--script-path",
          fixture_script
        )

        expect(result.exit_status).to eq(23)
        expect(result.stdout).to include("deploy.sh -> Provision Litestream GCS keyfile on the replication host")
        expect(result.stdout).to include("bw item missing\n")
      end
    end
  end

  describe ".run" do
    it "defaults timeout to 300s and points to scripts/provision-litestream-key.sh" do
      expect(described_class::DEFAULT_TIMEOUT).to eq(300)
      expect(File.file?(described_class::DEFAULT_SCRIPT_PATH)).to be(true)
    end

    it "passes env and timeout to Command.run and returns 1 on timeout" do
      out = StringIO.new
      allow(SwayDeployConfig).to receive(:litestream_s3_endpoint).and_return(nil)
      timed_out = Sway::Deploy::Command::Result.new(exit_status: nil, timed_out: true, output: "")
      allow(Sway::Deploy::Command).to receive(:run).and_return(timed_out)

      status = described_class.run(
        out: out,
        timeout: 45,
        script_path: "/tmp/fake-provision.sh",
        env: {"CUSTOM_VAR" => "1"}
      )

      expect(status).to eq(1)
      expect(Sway::Deploy::Command).to have_received(:run).with(
        ["/tmp/fake-provision.sh"],
        timeout: 45,
        env: {"CUSTOM_VAR" => "1"},
        echo_to: out
      )
    end

    it "raises ArgumentError on invalid timeout" do
      expect { described_class.run(timeout: -1) }.to raise_error(ArgumentError)
    end

    it "loads and runs under bare ruby without Rails" do
      litestream_key_rb = File.expand_path("../../../../lib/sway/deploy/litestream_key.rb", __dir__.to_s)
      bare_script = <<~RUBY
        require "stringio"
        require_relative #{litestream_key_rb.inspect}
        abort "Rails unexpectedly defined" if defined?(Rails)
        status = Sway::Deploy::LitestreamKey.run(target: "spare", out: StringIO.new)
        abort "unexpected status: \#{status}" unless status == 0
      RUBY

      _stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-e", bare_script)
      expect(status.exitstatus).to eq(0), "bare ruby failed: #{stderr}"
    end
  end
end
