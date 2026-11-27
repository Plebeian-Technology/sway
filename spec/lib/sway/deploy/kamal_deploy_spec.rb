# frozen_string_literal: true

require "spec_helper"
require "stringio"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/kamal_deploy"

RSpec.describe Sway::Deploy::KamalDeploy do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  describe "scripts/deploy/kamal_deploy.rb" do
    it "runs kamal redeploy --verbose for production default and exits 0" do
      write_fake("kamal", "echo 'deploying prod'")

      result = run_deploy_entry_point(
        "scripts/deploy/kamal_deploy.rb",
        env: {
          "BUILDKIT_PROGRESS" => nil,
          "SSHKIT_COLOR" => nil
        }
      )

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to include("deploying prod\n")
      expect(result.stderr).to eq("")
      expect(calls_to("kamal").map(&:args)).to eq([["redeploy", "--verbose"]])
    end

    it "runs kamal deploy --verbose when --initial-deploy is passed" do
      write_fake("kamal", "exit 0")

      result = run_deploy_entry_point(
        "scripts/deploy/kamal_deploy.rb",
        "--initial-deploy"
      )

      expect(result.exit_status).to eq(0)
      expect(calls_to("kamal").map(&:args)).to eq([["deploy", "--verbose"]])
    end

    it "runs kamal deploy -d NAME --verbose when --target NAME is passed" do
      write_fake("kamal", "exit 0")

      result = run_deploy_entry_point(
        "scripts/deploy/kamal_deploy.rb",
        "--target",
        "spare"
      )

      expect(result.exit_status).to eq(0)
      expect(calls_to("kamal").map(&:args)).to eq([["deploy", "-d", "spare", "--verbose"]])
    end

    it "treats an empty --target argument as unset" do
      write_fake("kamal", "exit 0")

      result = run_deploy_entry_point(
        "scripts/deploy/kamal_deploy.rb",
        "--target",
        ""
      )

      expect(result.exit_status).to eq(0)
      expect(calls_to("kamal").map(&:args)).to eq([["redeploy", "--verbose"]])
    end

    it "adds -P before --verbose and prints the notice when --no-build is passed" do
      write_fake("kamal", "echo 'started existing image'")

      result = run_deploy_entry_point(
        "scripts/deploy/kamal_deploy.rb",
        "--no-build"
      )

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to eq(
        "  --no-build: starting the image already built for this commit.\n" \
        "started existing image\n"
      )
      expect(calls_to("kamal").map(&:args)).to eq([["redeploy", "-P", "--verbose"]])
    end

    it "sets BUILDKIT_PROGRESS=plain and SSHKIT_COLOR=1 by default" do
      write_fake("kamal", <<~SH)
        printf 'BUILDKIT_PROGRESS=%s\n' "$BUILDKIT_PROGRESS"
        printf 'SSHKIT_COLOR=%s\n' "$SSHKIT_COLOR"
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/kamal_deploy.rb",
        env: {
          "BUILDKIT_PROGRESS" => nil,
          "SSHKIT_COLOR" => nil
        }
      )

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to include("BUILDKIT_PROGRESS=plain\n")
      expect(result.stdout).to include("SSHKIT_COLOR=1\n")
    end

    it "preserves existing non-empty BUILDKIT_PROGRESS and SSHKIT_COLOR values" do
      write_fake("kamal", <<~SH)
        printf 'BUILDKIT_PROGRESS=%s\n' "$BUILDKIT_PROGRESS"
        printf 'SSHKIT_COLOR=%s\n' "$SSHKIT_COLOR"
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/kamal_deploy.rb",
        env: {
          "BUILDKIT_PROGRESS" => "tty",
          "SSHKIT_COLOR" => "0"
        }
      )

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to include("BUILDKIT_PROGRESS=tty\n")
      expect(result.stdout).to include("SSHKIT_COLOR=0\n")
    end

    it "echoes stdout and stderr live to stdout and exits 1 when kamal fails" do
      write_fake("kamal", <<~SH)
        echo "step 1"
        echo "boom on stderr" >&2
        exit 2
      SH

      result = run_deploy_entry_point("scripts/deploy/kamal_deploy.rb")

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to include("step 1\n")
      expect(result.stdout).to include("boom on stderr\n")
      expect(result.stderr).to eq("")
    end
  end

  describe ".run" do
    it "returns Sway::Deploy::Command::Result with captured output and echoes to out" do
      write_fake("kamal", <<~SH)
        echo "line one"
        echo "line two" >&2
        exit 3
      SH

      out = StringIO.new
      err = StringIO.new
      result = described_class.run(
        out: out,
        err: err,
        env: {
          "PATH" => "#{deploy_fake_bin_dir}:#{ENV.fetch("PATH", "")}",
          "BUILDKIT_PROGRESS" => nil,
          "SSHKIT_COLOR" => nil
        }
      )

      expect(result).to be_a(Sway::Deploy::Command::Result)
      expect(result.success?).to be(false)
      expect(result.exit_status).to eq(3)
      expect(result.output).to eq("line one\nline two\n")
      expect(out.string).to eq("line one\nline two\n")
      expect(err.string).to eq("")
    end
  end

  describe "EHOSTUNREACH failure guidance" do
    it "prints the exact EHOSTUNREACH box and exits 1 when failure output contains ERROR (Errno::EHOSTUNREACH)" do
      write_fake("kamal", <<~SH)
        echo "step 1"
        echo "ERROR (Errno::EHOSTUNREACH): No route to host" >&2
        exit 2
      SH

      expected_box = <<~MESSAGE

        ==============================================================================
        DEPLOY FAILED: No route to host (EHOSTUNREACH)
        Your macOS routing table or firewall extension may have stale connections.

        To flush stale VPN connections, run your VPN's down/up commands, for example:
          sudo tailscale down && sudo tailscale up

        Alternatively, fully quit your VPN client and toggle Wi-Fi off and on, or
        restart your computer, then try again.
        ==============================================================================

      MESSAGE

      result = run_deploy_entry_point("scripts/deploy/kamal_deploy.rb")

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to eq("step 1\nERROR (Errno::EHOSTUNREACH): No route to host\n#{expected_box}")
      expect(result.stderr).to eq("")
    end

    it "prints no box and exits 1 for other failure output" do
      write_fake("kamal", <<~SH)
        echo "ERROR (SSHKit::Command::Failed)" >&2
        exit 2
      SH

      result = run_deploy_entry_point("scripts/deploy/kamal_deploy.rb")

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to eq("ERROR (SSHKit::Command::Failed)\n")
      expect(result.stderr).to eq("")
    end

    it "prints no box and exits 0 on success even if output mentions the marker" do
      write_fake("kamal", <<~SH)
        echo "Recovered after ERROR (Errno::EHOSTUNREACH)"
        exit 0
      SH

      result = run_deploy_entry_point("scripts/deploy/kamal_deploy.rb")

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to eq("Recovered after ERROR (Errno::EHOSTUNREACH)\n")
      expect(result.stderr).to eq("")
    end
  end
end
