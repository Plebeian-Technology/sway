# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"
require "shellwords"
require "tmpdir"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/arguments"

RSpec.describe Sway::Deploy::Arguments do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  describe "scripts/deploy/arguments.rb" do
    it "prints default shell assignments and exits 0 when given no arguments" do
      result = run_deploy_entry_point("scripts/deploy/arguments.rb")

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(<<~SHELL)
        TARGET=''
        SKIP_FILE_UPLOADS=0
        NO_BUILD=0
        INITIAL_DEPLOY=0
        PREFLIGHT_ONLY=0
        SKIP_PREFLIGHT=0
      SHELL

      eval_out, eval_err, eval_status = Open3.capture3(
        "sh",
        "-c",
        'eval "$1"; printf "%s|%s|%s|%s|%s|%s" "$TARGET" "$SKIP_FILE_UPLOADS" "$NO_BUILD" "$INITIAL_DEPLOY" "$PREFLIGHT_ONLY" "$SKIP_PREFLIGHT"',
        "_",
        result.stdout
      )
      expect(eval_status.exitstatus).to eq(0), "sh eval failed: #{eval_err}"
      expect(eval_out).to eq("|0|0|0|0|0")
    end

    it "parses --target NAME" do
      result = run_deploy_entry_point("scripts/deploy/arguments.rb", "--target", "spare")

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(<<~SHELL)
        TARGET=spare
        SKIP_FILE_UPLOADS=0
        NO_BUILD=0
        INITIAL_DEPLOY=0
        PREFLIGHT_ONLY=0
        SKIP_PREFLIGHT=0
      SHELL
    end

    it "parses --target=NAME" do
      result = run_deploy_entry_point("scripts/deploy/arguments.rb", "--target=spare")

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(<<~SHELL)
        TARGET=spare
        SKIP_FILE_UPLOADS=0
        NO_BUILD=0
        INITIAL_DEPLOY=0
        PREFLIGHT_ONLY=0
        SKIP_PREFLIGHT=0
      SHELL
    end

    it "consumes the next argument as target value even if it looks like a flag" do
      result = run_deploy_entry_point("scripts/deploy/arguments.rb", "--target", "--no-build")

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(<<~SHELL)
        TARGET=--no-build
        SKIP_FILE_UPLOADS=0
        NO_BUILD=0
        INITIAL_DEPLOY=0
        PREFLIGHT_ONLY=0
        SKIP_PREFLIGHT=0
      SHELL
    end

    it "parses --skip-file-upload and --skip-file-uploads" do
      singular = run_deploy_entry_point("scripts/deploy/arguments.rb", "--skip-file-upload")
      plural = run_deploy_entry_point("scripts/deploy/arguments.rb", "--skip-file-uploads")

      expected = <<~SHELL
        TARGET=''
        SKIP_FILE_UPLOADS=1
        NO_BUILD=0
        INITIAL_DEPLOY=0
        PREFLIGHT_ONLY=0
        SKIP_PREFLIGHT=0
      SHELL

      expect(singular.exit_status).to eq(0)
      expect(singular.stderr).to eq("")
      expect(singular.stdout).to eq(expected)

      expect(plural.exit_status).to eq(0)
      expect(plural.stderr).to eq("")
      expect(plural.stdout).to eq(expected)
    end

    it "parses --no-build" do
      result = run_deploy_entry_point("scripts/deploy/arguments.rb", "--no-build")

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(<<~SHELL)
        TARGET=''
        SKIP_FILE_UPLOADS=0
        NO_BUILD=1
        INITIAL_DEPLOY=0
        PREFLIGHT_ONLY=0
        SKIP_PREFLIGHT=0
      SHELL
    end

    it "parses --preflight-only" do
      result = run_deploy_entry_point("scripts/deploy/arguments.rb", "--preflight-only")

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(<<~SHELL)
        TARGET=''
        SKIP_FILE_UPLOADS=0
        NO_BUILD=0
        INITIAL_DEPLOY=0
        PREFLIGHT_ONLY=1
        SKIP_PREFLIGHT=0
      SHELL
    end

    it "parses --skip-preflight" do
      result = run_deploy_entry_point("scripts/deploy/arguments.rb", "--skip-preflight")

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(<<~SHELL)
        TARGET=''
        SKIP_FILE_UPLOADS=0
        NO_BUILD=0
        INITIAL_DEPLOY=0
        PREFLIGHT_ONLY=0
        SKIP_PREFLIGHT=1
      SHELL
    end

    it "parses --initial-deploy, --initial-deploy=1, and --initial-deploy=true as 1" do
      expected = <<~SHELL
        TARGET=''
        SKIP_FILE_UPLOADS=0
        NO_BUILD=0
        INITIAL_DEPLOY=1
        PREFLIGHT_ONLY=0
        SKIP_PREFLIGHT=0
      SHELL

      bare = run_deploy_entry_point("scripts/deploy/arguments.rb", "--initial-deploy")
      numeric = run_deploy_entry_point("scripts/deploy/arguments.rb", "--initial-deploy=1")
      boolean = run_deploy_entry_point("scripts/deploy/arguments.rb", "--initial-deploy=true")

      expect(bare.exit_status).to eq(0)
      expect(bare.stderr).to eq("")
      expect(bare.stdout).to eq(expected)

      expect(numeric.exit_status).to eq(0)
      expect(numeric.stderr).to eq("")
      expect(numeric.stdout).to eq(expected)

      expect(boolean.exit_status).to eq(0)
      expect(boolean.stderr).to eq("")
      expect(boolean.stdout).to eq(expected)
    end

    it "parses --initial-deploy=0 and --initial-deploy=false as 0 and allows later flags to override earlier ones" do
      expected = <<~SHELL
        TARGET=''
        SKIP_FILE_UPLOADS=0
        NO_BUILD=0
        INITIAL_DEPLOY=0
        PREFLIGHT_ONLY=0
        SKIP_PREFLIGHT=0
      SHELL

      zero = run_deploy_entry_point("scripts/deploy/arguments.rb", "--initial-deploy=0")
      false_val = run_deploy_entry_point("scripts/deploy/arguments.rb", "--initial-deploy=false")
      overridden = run_deploy_entry_point("scripts/deploy/arguments.rb", "--initial-deploy", "--initial-deploy=false")

      expect(zero.exit_status).to eq(0)
      expect(zero.stderr).to eq("")
      expect(zero.stdout).to eq(expected)

      expect(false_val.exit_status).to eq(0)
      expect(false_val.stderr).to eq("")
      expect(false_val.stdout).to eq(expected)

      expect(overridden.exit_status).to eq(0)
      expect(overridden.stderr).to eq("")
      expect(overridden.stdout).to eq(expected)
    end

    it "parses all flags combined" do
      result = run_deploy_entry_point(
        "scripts/deploy/arguments.rb",
        "--target=staging",
        "--skip-file-upload",
        "--no-build",
        "--initial-deploy=true",
        "--preflight-only",
        "--skip-preflight"
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(<<~SHELL)
        TARGET=staging
        SKIP_FILE_UPLOADS=1
        NO_BUILD=1
        INITIAL_DEPLOY=1
        PREFLIGHT_ONLY=1
        SKIP_PREFLIGHT=1
      SHELL
    end

    it "exits 1 with exact error on stderr when --target has no name" do
      result = run_deploy_entry_point("scripts/deploy/arguments.rb", "--target")

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to eq("")
      expect(result.stderr).to eq("deploy.sh: --target needs a name, e.g. --target spare\n")
    end

    it "exits 1 with exact error on stderr when --target receives an empty string" do
      result = run_deploy_entry_point("scripts/deploy/arguments.rb", "--target", "")

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to eq("")
      expect(result.stderr).to eq("deploy.sh: --target needs a name, e.g. --target spare\n")
    end

    it "exits 1 with exact error on stderr when --target= is empty" do
      result = run_deploy_entry_point("scripts/deploy/arguments.rb", "--target=")

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to eq("")
      expect(result.stderr).to eq("deploy.sh: --target needs a name, e.g. --target=spare\n")
    end

    it "exits 1 with exact error on stderr when --initial-deploy= receives an invalid value" do
      maybe = run_deploy_entry_point("scripts/deploy/arguments.rb", "--initial-deploy=maybe")
      empty = run_deploy_entry_point("scripts/deploy/arguments.rb", "--initial-deploy=")

      expect(maybe.exit_status).to eq(1)
      expect(maybe.stdout).to eq("")
      expect(maybe.stderr).to eq("deploy.sh: --initial-deploy expects true or false (got 'maybe')\n")

      expect(empty.exit_status).to eq(1)
      expect(empty.stdout).to eq("")
      expect(empty.stderr).to eq("deploy.sh: --initial-deploy expects true or false (got '')\n")
    end

    it "prints unknown argument error, blank line, and usage on stderr and exits 1" do
      result = run_deploy_entry_point("scripts/deploy/arguments.rb", "--taget")

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to eq("")
      expect(result.stderr).to eq("deploy.sh: unknown argument '--taget'\n\n#{Sway::Deploy::Arguments::USAGE}")
    end

    it "prints exact usage on stdout and exits 10 for -h and --help" do
      short_help = run_deploy_entry_point("scripts/deploy/arguments.rb", "-h")
      long_help = run_deploy_entry_point("scripts/deploy/arguments.rb", "--help")
      trailing_help = run_deploy_entry_point("scripts/deploy/arguments.rb", "--help", "--unknown-after")

      expect(short_help.exit_status).to eq(10)
      expect(short_help.stderr).to eq("")
      expect(short_help.stdout).to eq(Sway::Deploy::Arguments::USAGE)

      expect(long_help.exit_status).to eq(10)
      expect(long_help.stderr).to eq("")
      expect(long_help.stdout).to eq(Sway::Deploy::Arguments::USAGE)

      expect(trailing_help.exit_status).to eq(10)
      expect(trailing_help.stderr).to eq("")
      expect(trailing_help.stdout).to eq(Sway::Deploy::Arguments::USAGE)
    end

    it "shell-escapes target names with spaces, quotes, and command substitution so eval cannot run them" do
      Dir.mktmpdir("sway-deploy-args-escape") do |dir|
        sentinel = File.join(dir, "pwn")
        payload = "spare; $(touch #{sentinel}) 'x'"

        result = run_deploy_entry_point("scripts/deploy/arguments.rb", "--target", payload)

        expect(result.exit_status).to eq(0)
        expect(result.stderr).to eq("")

        eval_out, eval_err, eval_status = Open3.capture3(
          "sh",
          "-c",
          'eval "$1"; printf "%s" "$TARGET"',
          "_",
          result.stdout
        )
        expect(eval_status.exitstatus).to eq(0), "sh eval failed: #{eval_err}"
        expect(eval_out).to eq(payload)
        expect(File.exist?(sentinel)).to be(false)
      end
    end

    it "shell-escapes --target= values containing spaces, quotes, and command substitution" do
      Dir.mktmpdir("sway-deploy-args-escape-eq") do |dir|
        sentinel = File.join(dir, "pwn")
        payload = "spare; $(touch #{sentinel}) 'x'"

        result = run_deploy_entry_point("scripts/deploy/arguments.rb", "--target=#{payload}")

        expect(result.exit_status).to eq(0)
        expect(result.stderr).to eq("")

        eval_out, eval_err, eval_status = Open3.capture3(
          "sh",
          "-c",
          'eval "$1"; printf "%s" "$TARGET"',
          "_",
          result.stdout
        )
        expect(eval_status.exitstatus).to eq(0), "sh eval failed: #{eval_err}"
        expect(eval_out).to eq(payload)
        expect(File.exist?(sentinel)).to be(false)
      end
    end
  end

  describe "USAGE" do
    it "keeps the deploy.sh usage text word for word" do
      expected_usage = <<~USAGE
        Deploy Sway.

            ./scripts/deploy.sh [--target <name>] [--skip-file-upload] [--no-build] [--initial-deploy]
                                [--preflight-only] [--skip-preflight]

            --target <name>      Deploy to a practice machine instead of production.
                                 Reads config/deploy.<name>.yml layered on top of
                                 config/deploy.yml. There are no practice machines
                                 today, so this has nothing to read until you add one.
            --skip-file-upload   Do not re-upload the map and seed files to cloud
                                 storage. They rarely change and the upload is slow.
            --no-build           Do not build anything. Start the image that was
                                 already built and uploaded for this commit, instead
                                 of making a new one. Fails if there is no such image.
            --initial-deploy     Run a first-time production deploy (`kamal deploy`
                                 instead of `kamal redeploy`), boot accessories instead
                                 of rebooting them, and run `db:seed:bills` and
                                 `sway:scores:recompute_all` inside the web container
                                 (`db:seed` runs on container startup). Defaults to
                                 false.
            --preflight-only     Run the checks that come before the build, then stop.
                                 They take seconds: whether this machine's Docker and
                                 the serving machine's Docker reach the image store,
                                 and the serving machine's readiness check.
            --skip-preflight     Do not run those checks. For when one of them is wrong
                                 and you have confirmed the deploy will work anyway.
            -h, --help           Show this and stop.

        With no --target this deploys production, which is the normal case.

        A --target also SKIPS three steps that act on production, because doing them
        from a practice run would cause real damage. Each one says why at the point it
        is skipped: the release tag, the accessory restarts, and the Litestream keyfile
        push.

        --no-build is for when the build already happened: `kamal build push` earlier,
        or a deploy that got as far as uploading and then failed. It keeps the slow
        part out of a maintenance window, and it guarantees the thing being started is
        the thing that was tested, rather than a rebuild that might differ.

        It does NOT tag a release, because the release number is decided when the image
        is built and baked into it — a tag written now could name a different number
        than the one the running app reports. Tag by hand if you want one.
      USAGE

      expect(described_class::USAGE).to eq(expected_usage)
      expect(described_class::HELP_EXIT_CODE).to eq(10)
    end
  end

  describe ".parse" do
    it "returns a Result with boolean readers and predicates without mutating frozen argv" do
      argv = ["--target", "spare", "--no-build", "--initial-deploy"].freeze
      parsed = described_class.parse(argv)

      expect(parsed).to be_a(Sway::Deploy::Arguments::Result)
      expect(parsed.target).to eq("spare")
      expect(parsed.skip_file_uploads).to be(false)
      expect(parsed.skip_file_uploads?).to be(false)
      expect(parsed.no_build).to be(true)
      expect(parsed.no_build?).to be(true)
      expect(parsed.initial_deploy).to be(true)
      expect(parsed.initial_deploy?).to be(true)
      expect(parsed.preflight_only).to be(false)
      expect(parsed.preflight_only?).to be(false)
      expect(parsed.skip_preflight).to be(false)
      expect(parsed.skip_preflight?).to be(false)
      expect(parsed.help).to be(false)
      expect(parsed.help?).to be(false)
    end

    it "marks ParseError include_usage? true only for unknown arguments" do
      expect {
        described_class.parse(["--target"])
      }.to raise_error(Sway::Deploy::Arguments::ParseError) { |err|
        expect(err.message).to eq("deploy.sh: --target needs a name, e.g. --target spare")
        expect(err.include_usage?).to be(false)
      }

      expect {
        described_class.parse(["--taget"])
      }.to raise_error(Sway::Deploy::Arguments::ParseError) { |err|
        expect(err.message).to eq("deploy.sh: unknown argument '--taget'")
        expect(err.include_usage?).to be(true)
      }
    end

    it "loads and runs under bare ruby without Rails" do
      arguments_rb = File.expand_path("../../../../lib/sway/deploy/arguments.rb", __dir__.to_s)
      bare_script = <<~RUBY
        require_relative #{arguments_rb.inspect}
        abort "Rails unexpectedly defined" if defined?(Rails)
        parsed = Sway::Deploy::Arguments.parse(["--target", "spare", "--preflight-only"])
        abort "unexpected target" unless parsed.target == "spare"
        abort "unexpected preflight_only" unless parsed.preflight_only?
      RUBY

      _stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-e", bare_script)
      expect(status.exitstatus).to eq(0), "bare ruby failed: #{stderr}"
    end
  end
end
