# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"
require "stringio"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/release_metadata"

RSpec.describe "scripts/deploy/release_metadata.rb" do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  expected_banner = <<~BANNER

    #############################################################################
    deploy.sh -> Compute release metadata (SWAY release tracking)
    #############################################################################

  BANNER

  it "computes next release version, SHAs, timestamp, and clean working tree from previous tag release-41" do
    write_fake("git", <<~SH)
      case "$1" in
        fetch)
          exit 0
          ;;
        tag)
          printf 'release-41\\nrelease-40\\n'
          exit 0
          ;;
        rev-list)
          if [ "$2" = "-n" ] && [ "$3" = "1" ] && [ "$4" = "release-41" ]; then
            printf 'aaa1111111111111111111111111111111111111\\n'
            exit 0
          fi
          exit 1
          ;;
        rev-parse)
          if [ "$2" = "HEAD" ]; then
            printf 'bbb2222222222222222222222222222222222222\\n'
            exit 0
          fi
          exit 1
          ;;
        *)
          exit 1
          ;;
      esac
    SH
    digest_script = write_fake("uncommitted_digest.sh", "exit 0")

    result = run_deploy_entry_point(
      "scripts/deploy/release_metadata.rb",
      "--digest-script",
      digest_script
    )

    expect(result.exit_status).to eq(0)

    lines = result.stdout.lines(chomp: true)
    expect(lines.length).to eq(5)
    expect(lines[0]).to eq("SWAY_RELEASE_VERSION=42")
    expect(lines[1]).to eq("SWAY_RELEASE_SHA=bbb2222222222222222222222222222222222222")
    expect(lines[2]).to eq("SWAY_PREVIOUS_SHA=aaa1111111111111111111111111111111111111")
    expect(lines[3]).to match(/\ASWAY_DEPLOYED_AT=\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\z/)
    expect(lines[4]).to eq("SWAY_UNCOMMITTED_DIGEST=''")

    deployed_at = lines[3].delete_prefix("SWAY_DEPLOYED_AT=")
    expected_stderr = <<~ERR
      #{expected_banner}  release version : 42 (previous tag: release-41)
        current sha     : bbb2222222222222222222222222222222222222
        previous sha    : aaa1111111111111111111111111111111111111
        deployed at     : #{deployed_at}
        working tree    : clean
    ERR
    expect(result.stderr).to eq(expected_stderr)

    expect(calls_to("git").map(&:args)).to eq(
      [
        ["fetch", "--tags", "--quiet"],
        ["tag", "--list", "release-*", "--sort=-v:refname"],
        ["rev-list", "-n", "1", "release-41"],
        ["rev-parse", "HEAD"]
      ]
    )
    expect(calls_to("uncommitted_digest.sh").length).to eq(1)
  end

  it "starts at version 1 with empty SWAY_PREVIOUS_SHA and <none> in stderr when no release tags exist" do
    write_fake("git", <<~SH)
      case "$1" in
        fetch)
          exit 0
          ;;
        tag)
          exit 0
          ;;
        rev-parse)
          printf 'ccc3333333333333333333333333333333333333\\n'
          exit 0
          ;;
        *)
          exit 1
          ;;
      esac
    SH
    digest_script = write_fake("uncommitted_digest.sh", "exit 0")

    result = run_deploy_entry_point(
      "scripts/deploy/release_metadata.rb",
      "--digest-script",
      digest_script
    )

    expect(result.exit_status).to eq(0)

    lines = result.stdout.lines(chomp: true)
    expect(lines[0]).to eq("SWAY_RELEASE_VERSION=1")
    expect(lines[1]).to eq("SWAY_RELEASE_SHA=ccc3333333333333333333333333333333333333")
    expect(lines[2]).to eq("SWAY_PREVIOUS_SHA=''")
    expect(lines[3]).to match(/\ASWAY_DEPLOYED_AT=\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\z/)
    expect(lines[4]).to eq("SWAY_UNCOMMITTED_DIGEST=''")

    deployed_at = lines[3].delete_prefix("SWAY_DEPLOYED_AT=")
    expected_stderr = <<~ERR
      #{expected_banner}  release version : 1 (previous tag: <none>)
        current sha     : ccc3333333333333333333333333333333333333
        previous sha    : <none>
        deployed at     : #{deployed_at}
        working tree    : clean
    ERR
    expect(result.stderr).to eq(expected_stderr)

    expect(calls_to("git").map(&:args)).to eq(
      [
        ["fetch", "--tags", "--quiet"],
        ["tag", "--list", "release-*", "--sort=-v:refname"],
        ["rev-parse", "HEAD"]
      ]
    )
  end

  it "exports SWAY_UNCOMMITTED_DIGEST and prints DIRTY warning lines when digest script outputs a digest" do
    write_fake("git", <<~SH)
      case "$1" in
        fetch)
          exit 0
          ;;
        tag)
          printf 'release-9\\n'
          exit 0
          ;;
        rev-list)
          printf 'ddd4444444444444444444444444444444444444\\n'
          exit 0
          ;;
        rev-parse)
          printf 'eee5555555555555555555555555555555555555\\n'
          exit 0
          ;;
        *)
          exit 1
          ;;
      esac
    SH
    digest_script = write_fake("uncommitted_digest.sh", "printf 'deadbeef\\n'")

    result = run_deploy_entry_point(
      "scripts/deploy/release_metadata.rb",
      "--digest-script",
      digest_script
    )

    expect(result.exit_status).to eq(0)

    lines = result.stdout.lines(chomp: true)
    expect(lines[0]).to eq("SWAY_RELEASE_VERSION=10")
    expect(lines[4]).to eq("SWAY_UNCOMMITTED_DIGEST=deadbeef")

    deployed_at = lines[3].delete_prefix("SWAY_DEPLOYED_AT=")
    expected_stderr = <<~ERR
      #{expected_banner}  release version : 10 (previous tag: release-9)
        current sha     : eee5555555555555555555555555555555555555
        previous sha    : ddd4444444444444444444444444444444444444
        deployed at     : #{deployed_at}
        working tree    : DIRTY (uncommitted digest deadbeef)
                          this image cannot be rebuilt from the commit above
    ERR
    expect(result.stderr).to eq(expected_stderr)
  end

  it "skips computation, prints skipped message on stderr, leaves stdout empty, and makes zero git calls when --no-build is passed" do
    write_fake("git", "exit 1")
    digest_script = write_fake("uncommitted_digest.sh", "exit 1")

    result = run_deploy_entry_point(
      "scripts/deploy/release_metadata.rb",
      "--no-build",
      "--digest-script",
      digest_script
    )

    expect(result.exit_status).to eq(0)
    expect(result.stdout).to eq("")

    expected_stderr = [
      expected_banner,
      "  skipped: --no-build starts an image that already exists, and its\n",
      "           release numbers were decided when it was built.\n"
    ].join
    expect(result.stderr).to eq(expected_stderr)
    expect(calls_to("git")).to be_empty
    expect(calls_to("uncommitted_digest.sh")).to be_empty
  end

  it "ignores a failing git fetch and still computes release metadata" do
    write_fake("git", <<~SH)
      case "$1" in
        fetch)
          printf 'fatal: unable to access remote\\n' >&2
          exit 128
          ;;
        tag)
          printf 'release-4\\n'
          exit 0
          ;;
        rev-list)
          printf '1110000000000000000000000000000000000000\\n'
          exit 0
          ;;
        rev-parse)
          printf '2220000000000000000000000000000000000000\\n'
          exit 0
          ;;
        *)
          exit 1
          ;;
      esac
    SH
    digest_script = write_fake("uncommitted_digest.sh", "exit 0")

    result = run_deploy_entry_point(
      "scripts/deploy/release_metadata.rb",
      "--digest-script",
      digest_script
    )

    expect(result.exit_status).to eq(0)
    lines = result.stdout.lines(chomp: true)
    expect(lines[0]).to eq("SWAY_RELEASE_VERSION=5")
    expect(lines[1]).to eq("SWAY_RELEASE_SHA=2220000000000000000000000000000000000000")
    expect(lines[2]).to eq("SWAY_PREVIOUS_SHA=1110000000000000000000000000000000000000")
    expect(lines[4]).to eq("SWAY_UNCOMMITTED_DIGEST=''")
    expect(result.stderr).to include("  release version : 5 (previous tag: release-4)\n")
  end

  it "exits non-zero with empty stdout when git rev-parse HEAD fails" do
    write_fake("git", <<~SH)
      case "$1" in
        fetch|tag)
          exit 0
          ;;
        rev-parse)
          printf 'fatal: not a git repository\\n' >&2
          exit 128
          ;;
        *)
          exit 1
          ;;
      esac
    SH
    digest_script = write_fake("uncommitted_digest.sh", "exit 0")

    result = run_deploy_entry_point(
      "scripts/deploy/release_metadata.rb",
      "--digest-script",
      digest_script
    )

    expect(result.exit_status).to eq(1)
    expect(result.stdout).to eq("")
    expect(calls_to("uncommitted_digest.sh")).to be_empty
  end

  it "exits non-zero with empty stdout when the digest script fails" do
    write_fake("git", <<~SH)
      case "$1" in
        fetch|tag)
          exit 0
          ;;
        rev-parse)
          printf '3330000000000000000000000000000000000000\\n'
          exit 0
          ;;
        *)
          exit 1
          ;;
      esac
    SH
    digest_script = write_fake("uncommitted_digest.sh", "exit 1")

    result = run_deploy_entry_point(
      "scripts/deploy/release_metadata.rb",
      "--digest-script",
      digest_script
    )

    expect(result.exit_status).to eq(1)
    expect(result.stdout).to eq("")
  end

  it "formats injected now timestamp as UTC ISO-8601 and loads under bare ruby without Rails" do
    release_metadata_rb = File.expand_path("../../../../lib/sway/deploy/release_metadata.rb", __dir__.to_s)
    bare_script = <<~RUBY
      require "stringio"
      require_relative #{release_metadata_rb.inspect}
      abort "Rails unexpectedly defined" if defined?(Rails)
      err = StringIO.new
      result = Sway::Deploy::ReleaseMetadata.run(no_build: true, now: Time.utc(2026, 11, 27, 10, 0, 0), err: err)
      abort "expected success" unless result.success? && result.skipped?
      abort "expected empty exports" unless result.env_exports == {} && result.to_shell_assignments == ""
      abort "unexpected stderr" unless err.string.include?("skipped: --no-build")
    RUBY

    _stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-e", bare_script)
    expect(status.exitstatus).to eq(0), "bare ruby failed: #{stderr}"
  end
end
