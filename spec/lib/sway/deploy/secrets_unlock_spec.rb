# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"
require "shellwords"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/secrets_unlock"

# @lat: [[use-your-own-secret-store]]
RSpec.describe Sway::Deploy::SecretsUnlock do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  describe "scripts/deploy/secrets_unlock.rb" do
    it "unlocks a locked vault, syncs, and prints only BW_SESSION on stdout" do
      write_fake("bw", <<~SH)
        case "$1" in
          status)
            printf '{"status":"locked"}\\n'
            ;;
          unlock)
            printf 'new-session\\n'
            ;;
          sync)
            printf 'Syncing complete.\\n'
            ;;
          *)
            exit 99
            ;;
        esac
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/secrets_unlock.rb",
        env: {"SWAY_SECRETS_ADAPTER" => nil, "BW_SESSION" => nil}
      )

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to eq("BW_SESSION=new-session\n")
      expect(result.stderr).to include("Syncing complete.")
      expect(calls_to("bw").map(&:args)).to eq([
        ["unlock", "--raw"],
        ["sync"]
      ])
    end

    it "keeps an already unlocked session, syncs, and prints BW_SESSION on stdout" do
      write_fake("bw", <<~SH)
        case "$1" in
          status)
            printf '{"status":"%s"}\\n' "${FAKE_BW_STATUS:-locked}"
            ;;
          unlock)
            printf 'should-not-unlock\\n'
            exit 98
            ;;
          sync)
            printf 'Syncing complete.\\n'
            ;;
          *)
            exit 99
            ;;
        esac
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/secrets_unlock.rb",
        env: {"SWAY_SECRETS_ADAPTER" => nil, "BW_SESSION" => "kept", "FAKE_BW_STATUS" => "unlocked"}
      )

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to eq("BW_SESSION=kept\n")
      expect(result.stderr).to include("Syncing complete.")
      expect(calls_to("bw").map(&:args)).to eq([
        ["status"],
        ["sync"]
      ])
    end

    it "re-unlocks when the held session is stale and syncs" do
      write_fake("bw", <<~SH)
        case "$1" in
          status)
            printf '{"status":"locked"}\\n'
            ;;
          unlock)
            printf 'fresh-session\\n'
            ;;
          sync)
            printf 'Syncing complete.\\n'
            ;;
          *)
            exit 99
            ;;
        esac
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/secrets_unlock.rb",
        env: {"SWAY_SECRETS_ADAPTER" => nil, "BW_SESSION" => "stale"}
      )

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to eq("BW_SESSION=fresh-session\n")
      expect(calls_to("bw").map(&:args)).to eq([
        ["status"],
        ["unlock", "--raw"],
        ["sync"]
      ])
    end

    %w[1password env].each do |adapter|
      it "does not call bw and prints nothing on stdout for #{adapter} adapter" do
        write_fake("bw", "exit 99")

        result = run_deploy_entry_point(
          "scripts/deploy/secrets_unlock.rb",
          env: {"SWAY_SECRETS_ADAPTER" => adapter, "BW_SESSION" => nil}
        )

        expect(result.exit_status).to eq(0)
        expect(result.stdout).to eq("")
        expect(calls_to("bw")).to eq([])
      end
    end

    it "exits non-zero and prints no BW_SESSION on stdout when bw unlock fails" do
      write_fake("bw", <<~SH)
        case "$1" in
          unlock)
            printf 'Master password is incorrect.\\n' >&2
            exit 1
            ;;
          *)
            exit 99
            ;;
        esac
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/secrets_unlock.rb",
        env: {"SWAY_SECRETS_ADAPTER" => nil, "BW_SESSION" => nil}
      )

      expect(result.exit_status).not_to eq(0)
      expect(result.stdout).to eq("")
      expect(result.stderr).to include("Master password is incorrect.")
    end

    it "exits non-zero and prints no BW_SESSION on stdout when bw sync fails" do
      write_fake("bw", <<~SH)
        case "$1" in
          unlock)
            printf 'new-session\\n'
            ;;
          sync)
            printf 'Sync failed.\\n' >&2
            exit 1
            ;;
          *)
            exit 99
            ;;
        esac
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/secrets_unlock.rb",
        env: {"SWAY_SECRETS_ADAPTER" => nil, "BW_SESSION" => nil}
      )

      expect(result.exit_status).not_to eq(0)
      expect(result.stdout).to eq("")
      expect(result.stderr).to include("Sync failed.")
    end

    it "shell-escapes session values containing special characters" do
      special_session = "abc def$1'2\"3;echo pwned"
      write_fake("bw", <<~SH)
        case "$1" in
          unlock)
            printf '%s\\n' #{Shellwords.escape(special_session)}
            ;;
          sync)
            printf 'Syncing complete.\\n'
            ;;
          *)
            exit 99
            ;;
        esac
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/secrets_unlock.rb",
        env: {"SWAY_SECRETS_ADAPTER" => nil, "BW_SESSION" => nil}
      )

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to eq("BW_SESSION=#{Shellwords.escape(special_session)}\n")

      eval_stdout, eval_stderr, eval_status = Open3.capture3(
        {"BW_SESSION" => nil},
        "bash",
        "-c",
        'eval "$1"; printf "%s" "$BW_SESSION"',
        "bash",
        result.stdout
      )
      expect(eval_status.exitstatus).to eq(0), eval_stderr
      expect(eval_stdout).to eq(special_session)
    end
  end

  describe ".run" do
    it "defaults timeout to 300s and points to scripts/lib/secrets.sh" do
      expect(described_class::DEFAULT_TIMEOUT).to eq(300)
      expect(File.file?(described_class::DEFAULT_SECRETS_HELPER_PATH)).to be(true)
    end

    it "returns a Result with session and env_exports when unlocked" do
      write_fake("bw", <<~SH)
        case "$1" in
          unlock)
            printf 'in-process-session\\n'
            ;;
          sync)
            exit 0
            ;;
          *)
            exit 99
            ;;
        esac
      SH

      result = described_class.run(
        env: {
          "PATH" => "#{deploy_fake_bin_dir}:#{ENV.fetch("PATH", "")}",
          "SWAY_SECRETS_ADAPTER" => nil,
          "BW_SESSION" => nil
        }
      )

      expect(result).to be_a(Sway::Deploy::SecretsUnlock::Result)
      expect(result.success?).to be(true)
      expect(result.exit_status).to eq(0)
      expect(result.session).to eq("in-process-session")
      expect(result.env_exports).to eq("BW_SESSION" => "in-process-session")
    end

    it "returns nil session and empty env_exports for non-Bitwarden adapters" do
      write_fake("bw", "exit 99")

      result = described_class.run(
        env: {
          "PATH" => "#{deploy_fake_bin_dir}:#{ENV.fetch("PATH", "")}",
          "SWAY_SECRETS_ADAPTER" => "1password",
          "BW_SESSION" => nil
        }
      )

      expect(result.success?).to be(true)
      expect(result.exit_status).to eq(0)
      expect(result.session).to be_nil
      expect(result.env_exports).to eq({})
    end

    it "returns non-zero exit_status and nil session on timeout" do
      timed_out = Sway::Deploy::Command::Result.new(exit_status: nil, timed_out: true, output: "")
      allow(Sway::Deploy::Command).to receive(:run).and_return(timed_out)

      result = described_class.run

      expect(result.success?).to be(false)
      expect(result.exit_status).to eq(1)
      expect(result.session).to be_nil
      expect(result.env_exports).to eq({})
    end

    it "skips bw sync when sync: false" do
      write_fake("bw", <<~SH)
        case "$1" in
          status)
            printf '{"status":"unlocked"}\\n'
            ;;
          *)
            exit 99
            ;;
        esac
      SH

      result = described_class.run(
        sync: false,
        env: {
          "PATH" => "#{deploy_fake_bin_dir}:#{ENV.fetch("PATH", "")}",
          "SWAY_SECRETS_ADAPTER" => nil,
          "BW_SESSION" => "kept"
        }
      )

      expect(result.success?).to be(true)
      expect(result.session).to eq("kept")
      expect(calls_to("bw").map(&:args)).to eq([["status"]])
    end

    it "raises ArgumentError on invalid timeout" do
      expect { described_class.run(timeout: -1) }.to raise_error(ArgumentError)
    end

    it "loads and runs under bare ruby without Rails" do
      unlock_rb = File.expand_path("../../../../lib/sway/deploy/secrets_unlock.rb", __dir__.to_s)
      write_fake("bw", <<~SH)
        case "$1" in
          unlock)
            printf 'bare-session\\n'
            ;;
          sync)
            exit 0
            ;;
          *)
            exit 99
            ;;
        esac
      SH

      bare_script = <<~RUBY
        require_relative #{unlock_rb.inspect}
        abort "Rails unexpectedly defined" if defined?(Rails)
        result = Sway::Deploy::SecretsUnlock.run
        unless result.success? && result.session == "bare-session" && result.env_exports == {"BW_SESSION" => "bare-session"}
          abort "unexpected result: \#{result.inspect}"
        end
      RUBY

      env = {
        "PATH" => "#{deploy_fake_bin_dir}:#{ENV.fetch("PATH", "")}",
        "SWAY_SECRETS_ADAPTER" => nil,
        "BW_SESSION" => nil
      }
      _stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, "-e", bare_script)
      expect(status.exitstatus).to eq(0), "bare ruby failed: #{stderr}"
    end
  end
end
