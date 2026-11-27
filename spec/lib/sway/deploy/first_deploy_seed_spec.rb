# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"
require "stringio"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/first_deploy_seed"

RSpec.describe Sway::Deploy::FirstDeploySeed do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  describe "scripts/deploy/first_deploy_seed.rb" do
    it "runs both kamal app exec commands in exact order, never calls bundle or rails on host, and exits 0" do
      write_fake("kamal", <<~SH)
        printf 'fake-kamal %s\n' "$*"
      SH
      write_fake("bundle", "exit 99")
      write_fake("rails", "exit 99")

      result = run_deploy_entry_point("scripts/deploy/first_deploy_seed.rb")

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(
        "fake-kamal app exec --reuse --roles web bin/rails db:seed:bills\n" \
        "fake-kamal app exec --reuse --roles web bin/rails sway:scores:recompute_all\n"
      )
      expect(calls_to("kamal").map(&:args)).to eq([
        ["app", "exec", "--reuse", "--roles", "web", "bin/rails db:seed:bills"],
        ["app", "exec", "--reuse", "--roles", "web", "bin/rails sway:scores:recompute_all"]
      ])
      expect(calls_to("bundle")).to eq([])
      expect(calls_to("rails")).to eq([])
    end

    it "stops immediately without calling the second command and exits non-zero when the first command fails" do
      write_fake("kamal", <<~SH)
        case "${6:-}" in
          "bin/rails db:seed:bills")
            printf 'bill seeding failed\n' >&2
            exit 3
            ;;
          *)
            printf 'should not run\n'
            exit 0
            ;;
        esac
      SH

      result = run_deploy_entry_point("scripts/deploy/first_deploy_seed.rb")

      expect(result.exit_status).to eq(3)
      expect(result.stdout).to eq("bill seeding failed\n")
      expect(calls_to("kamal").map(&:args)).to eq([
        ["app", "exec", "--reuse", "--roles", "web", "bin/rails db:seed:bills"]
      ])
    end

    it "exits non-zero when the second command fails" do
      write_fake("kamal", <<~SH)
        case "${6:-}" in
          "bin/rails db:seed:bills")
            printf 'seeded bills\n'
            exit 0
            ;;
          "bin/rails sway:scores:recompute_all")
            printf 'score recompute failed\n' >&2
            exit 4
            ;;
        esac
      SH

      result = run_deploy_entry_point("scripts/deploy/first_deploy_seed.rb")

      expect(result.exit_status).to eq(4)
      expect(result.stdout).to eq("seeded bills\nscore recompute failed\n")
      expect(calls_to("kamal").map(&:args)).to eq([
        ["app", "exec", "--reuse", "--roles", "web", "bin/rails db:seed:bills"],
        ["app", "exec", "--reuse", "--roles", "web", "bin/rails sway:scores:recompute_all"]
      ])
    end
  end

  describe ".run" do
    it "defaults timeout to 1800s" do
      expect(described_class::DEFAULT_TIMEOUT).to eq(1800)
    end

    it "returns 1 and stops immediately when Command.run times out without an exit status" do
      out = StringIO.new
      timed_out = Sway::Deploy::Command::Result.new(exit_status: nil, timed_out: true, output: "")
      expect(Sway::Deploy::Command).to receive(:run)
        .with(
          ["kamal", "app", "exec", "--reuse", "--roles", "web", "bin/rails db:seed:bills"],
          timeout: 42,
          echo_to: out
        )
        .once
        .and_return(timed_out)

      exit_code = described_class.run(out: out, timeout: 42)

      expect(exit_code).to eq(1)
    end

    it "loads and runs under bare ruby without Rails" do
      first_deploy_seed_rb = File.expand_path("../../../../lib/sway/deploy/first_deploy_seed.rb", __dir__.to_s)
      write_fake("kamal", <<~SH)
        printf 'bare-kamal %s\n' "$*"
      SH

      bare_script = <<~RUBY
        require "stringio"
        require_relative #{first_deploy_seed_rb.inspect}
        abort "Rails unexpectedly defined" if defined?(Rails)
        out = StringIO.new
        status = Sway::Deploy::FirstDeploySeed.run(out: out)
        abort "unexpected status: \#{status}" unless status == 0
        expected = "bare-kamal app exec --reuse --roles web bin/rails db:seed:bills\n" \
          "bare-kamal app exec --reuse --roles web bin/rails sway:scores:recompute_all\n"
        abort "unexpected output: \#{out.string.inspect}" unless out.string == expected
      RUBY

      env = {"PATH" => "#{deploy_fake_bin_dir}:#{ENV.fetch("PATH", "")}"}
      _stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, "-e", bare_script)
      expect(status.exitstatus).to eq(0), "bare ruby failed: #{stderr}"
    end
  end
end
