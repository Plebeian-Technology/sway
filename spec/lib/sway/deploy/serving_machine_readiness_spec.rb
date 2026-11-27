# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"
require "shellwords"
require "stringio"
require "tmpdir"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/serving_machine_readiness"

RSpec.describe Sway::Deploy::ServingMachineReadiness do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  describe "scripts/deploy/serving_machine_readiness.rb" do
    it "streams the prelude and verify-pi.sh over ssh with SWAY_PI_ vars and ssh options" do
      write_fake("ssh", "exit 0")

      settings = {
        "SWAY_DEPLOY_USER" => "deploy-user",
        "SWAY_STORAGE_DIR" => "/mnt/my disk/sway/storage",
        "SWAY_REGISTRY" => "pi.local:5000",
        "SWAY_HOST" => "pi.example.internal"
      }

      result = run_deploy_entry_point(
        "scripts/deploy/serving_machine_readiness.rb",
        settings: settings
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq("  ok    pi.example.internal passed scripts/verify-pi.sh and reaches the image store\n")

      recorded = calls_to("ssh")
      expect(recorded.length).to eq(1)
      call = recorded.first || raise("expected a recorded ssh call")

      expected_remote_cmd = [
        "SWAY_PI_STORAGE_DIR=#{Shellwords.escape("/mnt/my disk/sway/storage")}",
        "SWAY_PI_REGISTRY=#{Shellwords.escape("pi.local:5000")}",
        "SWAY_PI_DEPLOY_USER=#{Shellwords.escape("deploy-user")}",
        "bash -s"
      ].join(" ")

      expect(call.args).to eq([
        "-o",
        "BatchMode=yes",
        "-o",
        "ConnectTimeout=5",
        "deploy-user@pi.example.internal",
        expected_remote_cmd
      ])

      expected_prelude = <<~PRELUDE
        if [ ! -d "$SWAY_PI_STORAGE_DIR" ]; then
            echo "  FAIL  $SWAY_PI_STORAGE_DIR does not exist"
            exit 1
        fi
        SWAY_PI_MOUNT="$(findmnt -n -o TARGET --target "$SWAY_PI_STORAGE_DIR" 2>/dev/null)"
        if [ -z "$SWAY_PI_MOUNT" ] || [ "$SWAY_PI_MOUNT" = / ]; then
            echo "  FAIL  $SWAY_PI_STORAGE_DIR is not on a mounted disk, so the database would be written to the SD card"
            exit 1
        fi
        export SWAY_PI_MOUNT
        probe="$(timeout 15 docker pull --quiet "$SWAY_PI_REGISTRY/sway:preflight-probe-absent" 2>&1)"
        case "$probe" in
            *"not found"*|*"manifest unknown"*|*unauthorized*|*"no basic auth"*)
                echo "  ok    docker here reaches $SWAY_PI_REGISTRY" ;;
            *)
                echo "  FAIL  docker here cannot reach $SWAY_PI_REGISTRY, so the deploy could not pull: $(printf '%s' "$probe" | tail -n 1 | cut -c1-160)" ;;
        esac
      PRELUDE

      verify_pi_path = File.expand_path("../../../../scripts/verify-pi.sh", __dir__.to_s)
      expected_stdin = expected_prelude.b + File.binread(verify_pi_path)
      expect(call.stdin.b).to eq(expected_stdin)
    end

    it "adds -i with tilde expansion and IdentitiesOnly=yes when SWAY_SSH_KEY is set" do
      write_fake("ssh", "exit 0")

      Dir.mktmpdir("sway-readiness-home") do |fake_home|
        result = run_deploy_entry_point(
          "scripts/deploy/serving_machine_readiness.rb",
          env: {"HOME" => fake_home},
          settings: {
            "SWAY_DEPLOY_USER" => "kamal",
            "SWAY_STORAGE_DIR" => "/mnt/ssd/sway/storage",
            "SWAY_REGISTRY" => "100.64.0.5:5000",
            "SWAY_HOST" => "100.64.0.5",
            "SWAY_SSH_KEY" => "~/.ssh/test_key"
          }
        )

        expect(result.exit_status).to eq(0)
        call = calls_to("ssh").first || raise("expected a recorded ssh call")
        expect(call.args[0..7]).to eq([
          "-o",
          "BatchMode=yes",
          "-o",
          "ConnectTimeout=5",
          "-i",
          File.join(fake_home, ".ssh/test_key"),
          "-o",
          "IdentitiesOnly=yes"
        ])
        expect(call.args[8]).to eq("kamal@100.64.0.5")
      end
    end

    it "omits -i and IdentitiesOnly when SWAY_SSH_KEY is blank" do
      write_fake("ssh", "exit 0")

      result = run_deploy_entry_point(
        "scripts/deploy/serving_machine_readiness.rb",
        settings: {
          "SWAY_DEPLOY_USER" => "kamal",
          "SWAY_STORAGE_DIR" => "/mnt/ssd/sway/storage",
          "SWAY_REGISTRY" => "100.64.0.5:5000",
          "SWAY_HOST" => "100.64.0.5",
          "SWAY_SSH_KEY" => ""
        }
      )

      expect(result.exit_status).to eq(0)
      call = calls_to("ssh").first || raise("expected a recorded ssh call")
      expect(call.args).not_to include("-i")
      expect(call.args).not_to include("IdentitiesOnly=yes")
    end

    it "prints ok and indents note lines by two more spaces when ssh exits 0 with notes" do
      write_fake("ssh", <<~SH)
        cat <<'OUT'
        == the disk ==
          ok    /mnt/ssd is mounted
          note  no nofail — a missing disk will stop this machine booting
          note  docker does not wait for /mnt/ssd
          10 passed, 0 failed, 2 worth reading
        OUT
        exit 0
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/serving_machine_readiness.rb",
        settings: {
          "SWAY_DEPLOY_USER" => "kamal",
          "SWAY_STORAGE_DIR" => "/mnt/ssd/sway/storage",
          "SWAY_REGISTRY" => "100.64.0.5:5000",
          "SWAY_HOST" => "pi.example.internal"
        }
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(
        "  ok    pi.example.internal passed scripts/verify-pi.sh and reaches the image store\n" \
        "    note  no nofail — a missing disk will stop this machine booting\n" \
        "    note  docker does not wait for /mnt/ssd\n"
      )
    end

    it "prints the not-ready block and exits 1 when ssh exits 0 but output contains a FAIL line" do
      write_fake("ssh", <<~SH)
        cat <<'OUT'
          ok    /mnt/ssd/sway/storage exists
          FAIL  docker here cannot reach 100.64.0.5:5000, so the deploy could not pull: connection refused
          note  something worth reading
        OUT
        exit 0
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/serving_machine_readiness.rb",
        settings: {
          "SWAY_DEPLOY_USER" => "kamal",
          "SWAY_STORAGE_DIR" => "/mnt/ssd/sway/storage",
          "SWAY_REGISTRY" => "100.64.0.5:5000",
          "SWAY_HOST" => "pi.example.internal"
        }
      )

      expect(result.exit_status).to eq(1)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(
        "  FAIL  pi.example.internal is not ready (scripts/verify-pi.sh):\n" \
        "    FAIL  docker here cannot reach 100.64.0.5:5000, so the deploy could not pull: connection refused\n" \
        "    note  something worth reading\n"
      )
    end

    it "prints the could-not-SSH block with last 2 lines indented 10 spaces and exits 1 on exit 255" do
      write_fake("ssh", <<~SH)
        echo "Warning: Permanently added 'pi.example.internal' to the list of known hosts." >&2
        echo "kamal@pi.example.internal: Permission denied (publickey)." >&2
        echo "Connection closed by 100.64.0.5 port 22" >&2
        exit 255
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/serving_machine_readiness.rb",
        settings: {
          "SWAY_DEPLOY_USER" => "kamal",
          "SWAY_STORAGE_DIR" => "/mnt/ssd/sway/storage",
          "SWAY_REGISTRY" => "100.64.0.5:5000",
          "SWAY_HOST" => "pi.example.internal"
        }
      )

      expect(result.exit_status).to eq(1)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(
        "  FAIL  could not SSH to kamal@pi.example.internal:\n" \
        "          kamal@pi.example.internal: Permission denied (publickey).\n" \
        "          Connection closed by 100.64.0.5 port 22\n" \
        "          check SWAY_SSH_KEY, and accept the host key on a first connection: ssh kamal@pi.example.internal true\n"
      )
    end

    it "prints the could-not-SSH header and host-key hint when exit 255 produces no output" do
      write_fake("ssh", "exit 255")

      result = run_deploy_entry_point(
        "scripts/deploy/serving_machine_readiness.rb",
        settings: {
          "SWAY_DEPLOY_USER" => "kamal",
          "SWAY_STORAGE_DIR" => "/mnt/ssd/sway/storage",
          "SWAY_REGISTRY" => "100.64.0.5:5000",
          "SWAY_HOST" => "pi.example.internal"
        }
      )

      expect(result.exit_status).to eq(1)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(
        "  FAIL  could not SSH to kamal@pi.example.internal:\n" \
        "          check SWAY_SSH_KEY, and accept the host key on a first connection: ssh kamal@pi.example.internal true\n"
      )
    end

    it "exits 1 with a missing-value message on stderr when a required deploy setting is absent" do
      write_fake("ssh", "exit 0")

      result = run_deploy_entry_point(
        "scripts/deploy/serving_machine_readiness.rb",
        settings: {
          "SWAY_DEPLOY_USER" => "kamal",
          "SWAY_STORAGE_DIR" => "/mnt/ssd/sway/storage",
          "SWAY_REGISTRY" => "100.64.0.5:5000"
        }
      )

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to eq("")
      expect(result.stderr).to include("SWAY_HOST")
      expect(calls_to("ssh")).to be_empty
    end

    it "exits 1 with an error on stderr when --timeout is not a non-negative number" do
      write_fake("ssh", "exit 0")

      result = run_deploy_entry_point(
        "scripts/deploy/serving_machine_readiness.rb",
        "--timeout",
        "not-a-number",
        settings: {}
      )

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to eq("")
      expect(result.stderr).to include("invalid argument")
      expect(calls_to("ssh")).to be_empty
    end

    it "prints the not-ready block with indented FAIL and note lines and exits 1 when ssh exits 1" do
      write_fake("ssh", <<~SH)
        cat <<'OUT'
        == the storage folder ==
          ok    /mnt/ssd/sway/storage exists
          FAIL  owned by 1000:1000, but the app runs as 100:101
          note  mode is 750 (755 is what provisioning sets)

          NOT ready. Fix the FAIL lines above, then run this again.
        OUT
        exit 1
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/serving_machine_readiness.rb",
        settings: {
          "SWAY_DEPLOY_USER" => "kamal",
          "SWAY_STORAGE_DIR" => "/mnt/ssd/sway/storage",
          "SWAY_REGISTRY" => "100.64.0.5:5000",
          "SWAY_HOST" => "pi.example.internal"
        }
      )

      expect(result.exit_status).to eq(1)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(
        "  FAIL  pi.example.internal is not ready (scripts/verify-pi.sh):\n" \
        "    FAIL  owned by 1000:1000, but the app runs as 100:101\n" \
        "    note  mode is 750 (755 is what provisioning sets)\n"
      )
    end

    it "reports timeout and exits 1 when ssh runs past --timeout" do
      write_fake("ssh", "sleep 10")

      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      result = run_deploy_entry_point(
        "scripts/deploy/serving_machine_readiness.rb",
        "--timeout",
        "0.5",
        settings: {
          "SWAY_DEPLOY_USER" => "kamal",
          "SWAY_STORAGE_DIR" => "/mnt/ssd/sway/storage",
          "SWAY_REGISTRY" => "100.64.0.5:5000",
          "SWAY_HOST" => "pi.example.internal"
        }
      )
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

      expect(result.exit_status).to eq(1)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq("  FAIL  pi.example.internal did not finish scripts/verify-pi.sh within 0.5s\n")
      expect(elapsed).to be < 4.0
    end

    it "prints skip and never calls ssh when --target is passed" do
      write_fake("ssh", "exit 1")

      result = run_deploy_entry_point(
        "scripts/deploy/serving_machine_readiness.rb",
        "--target",
        "spare",
        settings: {}
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq("  skip  scripts/verify-pi.sh: it runs only for a production redeploy\n")
      expect(calls_to("ssh")).to be_empty
    end

    it "prints skip and never calls ssh when --initial-deploy is passed" do
      write_fake("ssh", "exit 1")

      result = run_deploy_entry_point(
        "scripts/deploy/serving_machine_readiness.rb",
        "--initial-deploy",
        settings: {}
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq("  skip  scripts/verify-pi.sh: it runs only for a production redeploy\n")
      expect(calls_to("ssh")).to be_empty
    end

    it "does not skip when --target is empty" do
      write_fake("ssh", "exit 0")

      result = run_deploy_entry_point(
        "scripts/deploy/serving_machine_readiness.rb",
        "--target",
        "",
        settings: {
          "SWAY_DEPLOY_USER" => "kamal",
          "SWAY_STORAGE_DIR" => "/mnt/ssd/sway/storage",
          "SWAY_REGISTRY" => "100.64.0.5:5000",
          "SWAY_HOST" => "pi.example.internal"
        }
      )

      expect(result.exit_status).to eq(0)
      expect(calls_to("ssh").length).to eq(1)
    end
  end

  describe ".run" do
    it "uses a 30s default timeout label when the command times out" do
      expect(described_class::DEFAULT_TIMEOUT).to eq(30)

      allow(SwayDeployConfig).to receive(:fetch).with("SWAY_DEPLOY_USER").and_return("kamal")
      allow(SwayDeployConfig).to receive(:fetch).with("SWAY_STORAGE_DIR").and_return("/mnt/ssd/sway/storage")
      allow(SwayDeployConfig).to receive(:fetch).with("SWAY_REGISTRY").and_return("100.64.0.5:5000")
      allow(SwayDeployConfig).to receive(:fetch).with("SWAY_HOST").and_return("pi.example.internal")
      allow(SwayDeployConfig).to receive(:[]).with("SWAY_SSH_KEY").and_return(nil)

      timed_out_result = Sway::Deploy::Command::Result.new(exit_status: nil, timed_out: true, output: "")
      allow(Sway::Deploy::Command).to receive(:run).and_return(timed_out_result)

      out = StringIO.new
      status = described_class.run(out: out)

      expect(status).to eq(1)
      expect(out.string).to eq("  FAIL  pi.example.internal did not finish scripts/verify-pi.sh within 30s\n")
    end

    it "streams custom verify_pi_path bytes after the prelude" do
      allow(SwayDeployConfig).to receive(:fetch).with("SWAY_DEPLOY_USER").and_return("kamal")
      allow(SwayDeployConfig).to receive(:fetch).with("SWAY_STORAGE_DIR").and_return("/mnt/ssd/sway/storage")
      allow(SwayDeployConfig).to receive(:fetch).with("SWAY_REGISTRY").and_return("100.64.0.5:5000")
      allow(SwayDeployConfig).to receive(:fetch).with("SWAY_HOST").and_return("pi.example.internal")
      allow(SwayDeployConfig).to receive(:[]).with("SWAY_SSH_KEY").and_return(nil)

      seen_stdin = nil #: String?
      ok_result = Sway::Deploy::Command::Result.new(exit_status: 0, timed_out: false, output: "")
      allow(Sway::Deploy::Command).to receive(:run) do |_argv, **kwargs|
        seen_stdin = kwargs[:stdin].to_s
        ok_result
      end

      Dir.mktmpdir("sway-custom-verify-pi") do |dir|
        custom_path = File.join(dir, "custom-verify.sh")
        custom_body = +"#!/usr/bin/env bash\necho '  ok    custom'\n"
        File.binwrite(custom_path, custom_body)

        out = StringIO.new
        status = described_class.run(out: out, verify_pi_path: custom_path)

        expect(status).to eq(0)
        expect(seen_stdin&.b).to eq(described_class::PRELUDE.b + custom_body.b)
      end
    end

    it "loads and runs under bare ruby without Rails" do
      readiness_rb = File.expand_path("../../../../lib/sway/deploy/serving_machine_readiness.rb", __dir__.to_s)
      bare_script = <<~RUBY
        require "stringio"
        require_relative #{readiness_rb.inspect}
        abort "Rails unexpectedly defined" if defined?(Rails)
        out = StringIO.new
        status = Sway::Deploy::ServingMachineReadiness.run(target: "spare", out: out)
        expected = "  skip  scripts/verify-pi.sh: it runs only for a production redeploy\\n"
        abort "unexpected output: \#{out.string.inspect}" unless status == 0 && out.string == expected
      RUBY

      _stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-e", bare_script)
      expect(status.exitstatus).to eq(0), "bare ruby failed: #{stderr}"
    end
  end
end
