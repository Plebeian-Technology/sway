# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"
require "stringio"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/preflight"

# @lat: [[deploy-preflight#What the preflight checks]]
RSpec.describe Sway::Deploy::Preflight do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  describe "scripts/deploy/preflight.rb" do
    it "prints the banner, all four check outputs in order, and passed line with exit 0" do
      resolver = write_fake("fake_resolver", "exit 0")
      write_fake("docker", <<~SH)
        echo "manifest unknown" >&2
        exit 1
      SH
      write_fake("ssh", "exit 0")
      write_fake("git", <<~SH)
        case "$1" in
          status)
            printf ' M app/foo.rb\\n'
            ;;
          merge-base)
            exit 1
            ;;
          rev-parse)
            printf 'abc1234\\n'
            ;;
          *)
            exit 99
            ;;
        esac
      SH

      settings = {
        "SWAY_DEPLOY_USER" => "deploy-user",
        "SWAY_STORAGE_DIR" => "/mnt/ssd/sway/storage",
        "SWAY_REGISTRY" => "pi.example.internal:5000",
        "SWAY_HOST" => "pi.example.internal"
      }

      result = run_deploy_entry_point(
        "scripts/deploy/preflight.rb",
        "--resolver-cmd",
        resolver,
        settings: settings,
        chdir: deploy_fake_bin_dir
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")

      expected_prefix = <<~OUT

        #############################################################################
        deploy.sh -> Preflight: connections and readiness, before anything is built
        #############################################################################

          ok    pi.example.internal resolves
          ok    this machine's Docker reaches pi.example.internal:5000
          ok    pi.example.internal passed scripts/verify-pi.sh and reaches the image store
          note  uncommitted changes will ship under release abc1234, which does not contain them
          note  abc1234 is not on its upstream branch yet

      OUT

      expect(result.stdout).to start_with(expected_prefix)
      remainder = result.stdout.delete_prefix(expected_prefix)
      expect(remainder).to match(/\Adeploy\.sh -> Preflight passed in \d+s\.\n\z/)

      expect(calls_to("fake_resolver").map(&:args)).to eq([["pi.example.internal"]])
      expect(calls_to("docker").map(&:args)).to eq([["pull", "--quiet", "pi.example.internal:5000/sway:preflight-probe-absent"]])
      expect(calls_to("ssh").length).to eq(1)
    end

    it "prints FAILED lines on stderr, exits 1, and still prints the readiness result when local probe fails" do
      resolver = write_fake("fake_resolver", "exit 0")
      write_fake("docker", <<~SH)
        echo "Error response from daemon: connection refused" >&2
        exit 1
      SH
      write_fake("ssh", "exit 0")
      write_fake("git", "exit 0")

      settings = {
        "SWAY_DEPLOY_USER" => "deploy-user",
        "SWAY_STORAGE_DIR" => "/mnt/ssd/sway/storage",
        "SWAY_REGISTRY" => "pi.example.internal:5000",
        "SWAY_HOST" => "pi.example.internal"
      }

      result = run_deploy_entry_point(
        "scripts/deploy/preflight.rb",
        "--resolver-cmd",
        resolver,
        settings: settings,
        chdir: deploy_fake_bin_dir
      )

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to eq(<<~OUT)

        #############################################################################
        deploy.sh -> Preflight: connections and readiness, before anything is built
        #############################################################################

          ok    pi.example.internal resolves
          FAIL  this machine's Docker cannot reach pi.example.internal:5000; the build would fail at its upload:
                  Error response from daemon: connection refused
          ok    pi.example.internal passed scripts/verify-pi.sh and reaches the image store

      OUT
      expect(result.stderr).to match(
        /\Adeploy\.sh -> Preflight FAILED after \d+s\. Nothing was built or changed\.\n             Fix the FAIL lines above, or pass --skip-preflight\.\n\z/
      )
      expect(calls_to("ssh").length).to eq(1)
      expect(calls_to("git").length).to be >= 1
    end

    it "prints FAILED lines on stderr and exits 1 when serving-machine readiness fails" do
      resolver = write_fake("fake_resolver", "exit 0")
      write_fake("docker", <<~SH)
        echo "not found" >&2
        exit 1
      SH
      write_fake("ssh", <<~SH)
        echo "  FAIL  /mnt/ssd/sway/storage does not exist"
        exit 1
      SH
      write_fake("git", "exit 0")

      settings = {
        "SWAY_DEPLOY_USER" => "deploy-user",
        "SWAY_STORAGE_DIR" => "/mnt/ssd/sway/storage",
        "SWAY_REGISTRY" => "pi.example.internal:5000",
        "SWAY_HOST" => "pi.example.internal"
      }

      result = run_deploy_entry_point(
        "scripts/deploy/preflight.rb",
        "--resolver-cmd",
        resolver,
        settings: settings,
        chdir: deploy_fake_bin_dir
      )

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to eq(<<~OUT)

        #############################################################################
        deploy.sh -> Preflight: connections and readiness, before anything is built
        #############################################################################

          ok    pi.example.internal resolves
          ok    this machine's Docker reaches pi.example.internal:5000
          FAIL  pi.example.internal is not ready (scripts/verify-pi.sh):
            FAIL  /mnt/ssd/sway/storage does not exist

      OUT
      expect(result.stderr).to match(
        /\Adeploy\.sh -> Preflight FAILED after \d+s\. Nothing was built or changed\.\n             Fix the FAIL lines above, or pass --skip-preflight\.\n\z/
      )
      expect(calls_to("ssh").length).to eq(1)
      expect(calls_to("git").length).to be >= 1
    end

    it "runs serving-machine readiness and local image probe concurrently in under 2s when each sleeps 1s" do
      resolver = write_fake("fake_resolver", "exit 0")
      write_fake("docker", <<~SH)
        sleep 1
        echo "manifest unknown" >&2
        exit 1
      SH
      write_fake("ssh", <<~SH)
        sleep 1
        exit 0
      SH
      write_fake("git", "exit 0")

      settings = {
        "SWAY_DEPLOY_USER" => "deploy-user",
        "SWAY_STORAGE_DIR" => "/mnt/ssd/sway/storage",
        "SWAY_REGISTRY" => "pi.example.internal:5000",
        "SWAY_HOST" => "pi.example.internal"
      }

      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      result = run_deploy_entry_point(
        "scripts/deploy/preflight.rb",
        "--resolver-cmd",
        resolver,
        settings: settings,
        chdir: deploy_fake_bin_dir
      )
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(elapsed).to be < 2.0
      expect(elapsed).to be >= 0.9
    end

    it "prints the readiness skip line without calling ssh and exits 0 when --target spare is passed" do
      resolver = write_fake("fake_resolver", "exit 0")
      write_fake("docker", <<~SH)
        echo "manifest unknown" >&2
        exit 1
      SH
      write_fake("ssh", "exit 1")
      write_fake("git", "exit 0")

      result = run_deploy_entry_point(
        "scripts/deploy/preflight.rb",
        "--target",
        "spare",
        "--resolver-cmd",
        resolver,
        settings: {"SWAY_REGISTRY" => "localhost:5000"},
        chdir: deploy_fake_bin_dir
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(calls_to("ssh")).to be_empty
      expect(result.stdout).to match(/\A\n#+\ndeploy\.sh -> Preflight: connections and readiness, before anything is built\n#+\n\n  ok    localhost resolves\n  ok    this machine's Docker reaches localhost:5000\n  skip  scripts\/verify-pi\.sh: it runs only for a production redeploy\n\ndeploy\.sh -> Preflight passed in \d+s\.\n\z/)
    end

    it "prints the readiness skip line without calling ssh and exits 0 when --initial-deploy is passed" do
      resolver = write_fake("fake_resolver", "exit 0")
      write_fake("docker", <<~SH)
        echo "manifest unknown" >&2
        exit 1
      SH
      write_fake("ssh", "exit 1")
      write_fake("git", "exit 0")

      result = run_deploy_entry_point(
        "scripts/deploy/preflight.rb",
        "--initial-deploy",
        "--resolver-cmd",
        resolver,
        settings: {"SWAY_REGISTRY" => "pi.example.internal:5000"},
        chdir: deploy_fake_bin_dir
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(calls_to("ssh")).to be_empty
      expect(result.stdout).to include("  skip  scripts/verify-pi.sh: it runs only for a production redeploy\n")
      expect(result.stdout).to match(/deploy\.sh -> Preflight passed in \d+s\.\n\z/)
    end

    it "exits 1 with a missing-value message on stderr when SWAY_REGISTRY is absent" do
      write_fake("ssh", "exit 0")
      write_fake("docker", "exit 0")

      result = run_deploy_entry_point(
        "scripts/deploy/preflight.rb",
        "--target",
        "spare",
        settings: {},
        chdir: deploy_fake_bin_dir
      )

      expect(result.exit_status).to eq(1)
      expect(result.stderr).to include("SWAY_REGISTRY")
    end

    it "exits 1 on invalid CLI arguments without running checks" do
      write_fake("ssh", "exit 0")
      write_fake("docker", "exit 0")
      write_fake("git", "exit 0")

      result = run_deploy_entry_point(
        "scripts/deploy/preflight.rb",
        "--unknown-flag",
        settings: {},
        chdir: deploy_fake_bin_dir
      )

      expect(result.exit_status).to eq(1)
      expect(result.stderr).to include("invalid option")
      expect(calls_to("ssh")).to be_empty
      expect(calls_to("docker")).to be_empty
      expect(calls_to("git")).to be_empty
    end
  end

  describe ".run" do
    it "loads and runs under bare ruby without Rails" do
      preflight_rb = File.expand_path("../../../../lib/sway/deploy/preflight.rb", __dir__.to_s)
      resolver = write_fake("fake_resolver", "exit 0")
      write_fake("docker", <<~SH)
        echo "not found" >&2
        exit 1
      SH
      write_fake("ssh", "exit 1")
      write_fake("git", "exit 0")

      bare_script = <<~RUBY
        require "stringio"
        require_relative #{preflight_rb.inspect}
        abort "Rails unexpectedly defined" if defined?(Rails)
        out = StringIO.new
        err = StringIO.new
        status = Sway::Deploy::Preflight.run(
          target: "spare",
          out: out,
          err: err,
          resolver_cmd: #{resolver.inspect}
        )
        abort "unexpected status=\#{status} err=\#{err.string.inspect}" unless status == 0 && err.string.empty?
        abort "missing skip line: \#{out.string.inspect}" unless out.string.include?("  skip  scripts/verify-pi.sh: it runs only for a production redeploy\\n")
      RUBY

      env = {
        "PATH" => "#{deploy_fake_bin_dir}:#{ENV.fetch("PATH", "")}",
        "SWAY_REGISTRY" => "localhost:5000"
      }
      _stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, "-e", bare_script, chdir: deploy_fake_bin_dir)
      expect(status.exitstatus).to eq(0), "bare ruby failed: #{stderr}"
    end
  end
end
