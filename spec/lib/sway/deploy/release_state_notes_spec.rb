# frozen_string_literal: true

require "spec_helper"
require "stringio"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/release_state_notes"

RSpec.describe Sway::Deploy::ReleaseStateNotes do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  describe "scripts/deploy/release_state_notes.rb" do
    it "prints nothing and exits 0 when the working tree is clean and HEAD is on upstream" do
      write_fake("git", <<~SH)
        case "$1" in
          status)
            exit 0
            ;;
          merge-base)
            exit 0
            ;;
          *)
            exit 99
            ;;
        esac
      SH

      result = run_deploy_entry_point("scripts/deploy/release_state_notes.rb", chdir: deploy_fake_bin_dir)

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to eq("")
      expect(result.stderr).to eq("")
      expect(calls_to("git").map(&:args)).to eq([
        ["status", "--porcelain", "--untracked-files=no"],
        ["merge-base", "--is-ancestor", "HEAD", "@{upstream}"]
      ])
    end

    it "prints the uncommitted-changes note and exits 0 when tracked files are dirty" do
      write_fake("git", <<~SH)
        case "$1" in
          status)
            printf ' M app/foo.rb\\n'
            ;;
          merge-base)
            exit 0
            ;;
          rev-parse)
            printf 'abc1234\\n'
            ;;
          *)
            exit 99
            ;;
        esac
      SH

      result = run_deploy_entry_point("scripts/deploy/release_state_notes.rb", chdir: deploy_fake_bin_dir)

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to eq(
        "  note  uncommitted changes will ship under release abc1234, which does not contain them\n"
      )
      expect(result.stderr).to eq("")
    end

    it "prints the upstream note and exits 0 when HEAD is not on its upstream branch" do
      write_fake("git", <<~SH)
        case "$1" in
          status)
            exit 0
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

      result = run_deploy_entry_point("scripts/deploy/release_state_notes.rb", chdir: deploy_fake_bin_dir)

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to eq("  note  abc1234 is not on its upstream branch yet\n")
      expect(result.stderr).to eq("")
    end

    it "prints the upstream note and exits 0 when no upstream branch is configured" do
      write_fake("git", <<~SH)
        case "$1" in
          status)
            exit 0
            ;;
          merge-base)
            printf 'fatal: no upstream configured for branch\\n' >&2
            exit 128
            ;;
          rev-parse)
            printf 'abc1234\\n'
            ;;
          *)
            exit 99
            ;;
        esac
      SH

      result = run_deploy_entry_point("scripts/deploy/release_state_notes.rb", chdir: deploy_fake_bin_dir)

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to eq("  note  abc1234 is not on its upstream branch yet\n")
      expect(result.stderr).to eq("")
    end

    it "prints both notes in order and exits 0 when dirty and not on upstream" do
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

      result = run_deploy_entry_point("scripts/deploy/release_state_notes.rb", chdir: deploy_fake_bin_dir)

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to eq(
        "  note  uncommitted changes will ship under release abc1234, which does not contain them\n" \
        "  note  abc1234 is not on its upstream branch yet\n"
      )
      expect(result.stderr).to eq("")
    end
  end

  describe ".run" do
    it "forwards timeout and chdir to Command.run, writes to out, and returns 0" do
      out = StringIO.new
      dirty_result = Sway::Deploy::Command::Result.new(exit_status: 0, timed_out: false, output: " M app/foo.rb\n")
      sha_result = Sway::Deploy::Command::Result.new(exit_status: 0, timed_out: false, output: "deadbee\n")
      not_ancestor = Sway::Deploy::Command::Result.new(exit_status: 1, timed_out: false, output: "")

      allow(Sway::Deploy::Command).to receive(:run)
        .with(["git", "status", "--porcelain", "--untracked-files=no"], timeout: 5, chdir: "/tmp/repo")
        .and_return(dirty_result)
      allow(Sway::Deploy::Command).to receive(:run)
        .with(["git", "rev-parse", "--short", "HEAD"], timeout: 5, chdir: "/tmp/repo")
        .and_return(sha_result)
      allow(Sway::Deploy::Command).to receive(:run)
        .with(["git", "merge-base", "--is-ancestor", "HEAD", "@{upstream}"], timeout: 5, chdir: "/tmp/repo")
        .and_return(not_ancestor)

      exit_code = described_class.run(out: out, timeout: 5, chdir: "/tmp/repo")

      expect(exit_code).to eq(0)
      expect(out.string).to eq(
        "  note  uncommitted changes will ship under release deadbee, which does not contain them\n" \
        "  note  deadbee is not on its upstream branch yet\n"
      )
      expect(Sway::Deploy::Command).to have_received(:run).exactly(3).times
    end

    it "does not treat a failed git status output as uncommitted changes and still returns 0" do
      out = StringIO.new
      failed_status = Sway::Deploy::Command::Result.new(exit_status: 128, timed_out: false, output: "fatal: not a git repository\n")
      pushed_result = Sway::Deploy::Command::Result.new(exit_status: 0, timed_out: false, output: "")

      allow(Sway::Deploy::Command).to receive(:run)
        .with(["git", "status", "--porcelain", "--untracked-files=no"], timeout: described_class::DEFAULT_TIMEOUT, chdir: nil)
        .and_return(failed_status)
      allow(Sway::Deploy::Command).to receive(:run)
        .with(["git", "merge-base", "--is-ancestor", "HEAD", "@{upstream}"], timeout: described_class::DEFAULT_TIMEOUT, chdir: nil)
        .and_return(pushed_result)

      exit_code = described_class.run(out: out)

      expect(exit_code).to eq(0)
      expect(out.string).to eq("")
    end
  end
end
