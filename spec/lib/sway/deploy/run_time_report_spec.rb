# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"
require "stringio"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/run_time_report"

RSpec.describe Sway::Deploy::RunTimeReport do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  describe "scripts/deploy/run_time_report.rb" do
    it "prints the exact run-time report block for a run started 125s ago with exit code 1" do
      started_at = "2026-11-27T10:00:00Z"
      started_epoch = Time.now.to_i - 125

      result = run_deploy_entry_point(
        "scripts/deploy/run_time_report.rb",
        started_at,
        started_epoch.to_s,
        "1"
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")

      border = "#" * 77
      expected_pattern = /\A\n#{border}\ndeploy\.sh -> started 2026-11-27T10:00:00Z\ndeploy\.sh -> ended   \d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\ndeploy\.sh -> took    2m [56]s \(exit 1\)\n#{border}\n\n\z/
      expect(result.stdout).to match(expected_pattern)
    end

    it "prints deterministic byte-for-byte framing when --now-epoch is given" do
      started_at = "2026-11-27T10:00:00Z"
      started_epoch = Time.utc(2026, 11, 27, 10, 0, 0).to_i
      now_epoch = started_epoch + 125

      result = run_deploy_entry_point(
        "scripts/deploy/run_time_report.rb",
        "--now-epoch",
        now_epoch.to_s,
        started_at,
        started_epoch.to_s,
        "1"
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(
        "\n" \
        "#############################################################################\n" \
        "deploy.sh -> started 2026-11-27T10:00:00Z\n" \
        "deploy.sh -> ended   2026-11-27T10:02:05Z\n" \
        "deploy.sh -> took    2m 5s (exit 1)\n" \
        "#############################################################################\n" \
        "\n"
      )
    end

    it "prints 0m 0s (exit 0) when elapsed time is 0s and exit code is 0" do
      started_at = "2026-11-27T10:00:00Z"
      started_epoch = Time.utc(2026, 11, 27, 10, 0, 0).to_i

      result = run_deploy_entry_point(
        "scripts/deploy/run_time_report.rb",
        "--now-epoch",
        started_epoch.to_s,
        started_at,
        started_epoch.to_s,
        "0"
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(
        "\n" \
        "#############################################################################\n" \
        "deploy.sh -> started 2026-11-27T10:00:00Z\n" \
        "deploy.sh -> ended   2026-11-27T10:00:00Z\n" \
        "deploy.sh -> took    0m 0s (exit 0)\n" \
        "#############################################################################\n" \
        "\n"
      )
    end

    it "writes to stderr and exits 1 when positional arguments are missing or invalid" do
      result = run_deploy_entry_point("scripts/deploy/run_time_report.rb", "2026-11-27T10:00:00Z")

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to eq("")
      expect(result.stderr).not_to be_empty
    end
  end

  describe ".run" do
    it "prints byte-for-byte report to out and returns 0 for 125s elapsed with exit code 1" do
      out = StringIO.new
      now = Time.utc(2026, 11, 27, 10, 2, 5)
      started_epoch = now.to_i - 125

      status = described_class.run(
        started_at: "2026-11-27T10:00:00Z",
        started_epoch: started_epoch,
        exit_code: 1,
        out: out,
        now: now
      )

      expect(status).to eq(0)
      expect(out.string).to eq(
        "\n" \
        "#############################################################################\n" \
        "deploy.sh -> started 2026-11-27T10:00:00Z\n" \
        "deploy.sh -> ended   2026-11-27T10:02:05Z\n" \
        "deploy.sh -> took    2m 5s (exit 1)\n" \
        "#############################################################################\n" \
        "\n"
      )
    end

    it "prints 0m 0s (exit 0) when started 0s ago and clamps negative elapsed time to 0" do
      out = StringIO.new
      now = Time.utc(2026, 11, 27, 10, 0, 0)

      status = described_class.run(
        started_at: "2026-11-27T10:00:00Z",
        started_epoch: now.to_i + 10,
        exit_code: 0,
        out: out,
        now: now
      )

      expect(status).to eq(0)
      expect(out.string).to include("deploy.sh -> took    0m 0s (exit 0)\n")
    end

    it "loads and runs under bare ruby without Rails" do
      report_rb = File.expand_path("../../../../lib/sway/deploy/run_time_report.rb", __dir__.to_s)

      bare_script = <<~RUBY
        require "stringio"
        require_relative #{report_rb.inspect}
        abort "Rails unexpectedly defined" if defined?(Rails)
        out = StringIO.new
        now = Time.utc(2026, 11, 27, 10, 2, 5)
        status = Sway::Deploy::RunTimeReport.run(
          started_at: "2026-11-27T10:00:00Z",
          started_epoch: now.to_i - 125,
          exit_code: 1,
          out: out,
          now: now
        )
        abort "unexpected status: \#{status}" unless status == 0
        abort "unexpected output: \#{out.string}" unless out.string.include?("took    2m 5s (exit 1)")
      RUBY

      _stdout, stderr, status = Open3.capture3({"RAILS_ENV" => nil}, RbConfig.ruby, "-e", bare_script)
      expect(status.exitstatus).to eq(0), "bare ruby failed: #{stderr}"
    end
  end
end
