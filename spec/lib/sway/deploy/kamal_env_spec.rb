# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"
require "shellwords"
require "stringio"
require "tmpdir"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/kamal_env"

RSpec.describe Sway::Deploy::KamalEnv do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  describe "scripts/deploy/kamal_env.rb" do
    it "parses plain, double-quoted, single-quoted, export, and spaced values for shell eval" do
      Dir.mktmpdir("sway-kamal-env") do |dir|
        env_path = File.join(dir, ".env.kamal")
        File.write(env_path, <<~ENV_FILE)
          # Top comment
            # Indented comment

          PLAIN_KEY=plain_value
          DOUBLE_QUOTED="hello world"
          SINGLE_QUOTED='single value'
          export EXPORTED_KEY="exported value"
          CONTAINS_EQUALS=a=b=c
          EMPTY_UNQUOTED=
          EMPTY_QUOTED=""
          INNER_QUOTES="'kept'"
          SKIPPED_LINE_WITHOUT_EQUALS
        ENV_FILE

        result = run_deploy_entry_point("scripts/deploy/kamal_env.rb", env_path)

        expect(result.exit_status).to eq(0)
        expect(result.stderr).to eq("")

        eval_script = <<~SH
          eval "$1"
          printf '%s\n' "$PLAIN_KEY"
          printf '%s\n' "$DOUBLE_QUOTED"
          printf '%s\n' "$SINGLE_QUOTED"
          printf '%s\n' "$EXPORTED_KEY"
          printf '%s\n' "$CONTAINS_EQUALS"
          printf '[%s]\n' "$EMPTY_UNQUOTED"
          printf '[%s]\n' "$EMPTY_QUOTED"
          printf '%s\n' "$INNER_QUOTES"
        SH

        eval_stdout, eval_stderr, eval_status = Open3.capture3("bash", "-c", eval_script, "bash", result.stdout)
        expect(eval_status.exitstatus).to eq(0), eval_stderr
        expect(eval_stdout).to eq(
          "plain_value\n" \
          "hello world\n" \
          "single value\n" \
          "exported value\n" \
          "a=b=c\n" \
          "[]\n" \
          "[]\n" \
          "'kept'\n"
        )
      end
    end

    it "supports --file and defaults to .env.kamal in the working directory" do
      Dir.mktmpdir("sway-kamal-env-default") do |dir|
        default_path = File.join(dir, ".env.kamal")
        custom_path = File.join(dir, "custom.env")
        File.write(default_path, "FROM_DEFAULT=yes\n")
        File.write(custom_path, "FROM_CUSTOM=yes\n")

        default_result = run_deploy_entry_point("scripts/deploy/kamal_env.rb", chdir: dir)
        expect(default_result.exit_status).to eq(0)
        expect(default_result.stdout).to eq("export FROM_DEFAULT=yes\n")

        flag_result = run_deploy_entry_point("scripts/deploy/kamal_env.rb", "--file", custom_path)
        expect(flag_result.exit_status).to eq(0)
        expect(flag_result.stdout).to eq("export FROM_CUSTOM=yes\n")
      end
    end

    it "overwrites and exports pre-existing environment variables after eval in a child shell" do
      Dir.mktmpdir("sway-kamal-env-overwrite") do |dir|
        env_path = File.join(dir, ".env.kamal")
        File.write(env_path, "EXISTING_VAR=\"new value\"\nNEW_VAR=added\n")

        result = run_deploy_entry_point("scripts/deploy/kamal_env.rb", env_path)
        expect(result.exit_status).to eq(0)

        eval_script = <<~SH
          eval "$1"
          sh -c 'printf "%s|%s" "$EXISTING_VAR" "$NEW_VAR"'
        SH

        eval_stdout, eval_stderr, eval_status = Open3.capture3(
          {"EXISTING_VAR" => "old value"},
          "bash",
          "-c",
          eval_script,
          "bash",
          result.stdout
        )
        expect(eval_status.exitstatus).to eq(0), eval_stderr
        expect(eval_stdout).to eq("new value|added")
      end
    end

    it "safely escapes shell metacharacters so eval produces the literal value without executing commands" do
      Dir.mktmpdir("sway-kamal-env-escape") do |dir|
        marker_file = File.join(dir, "pwned")
        env_path = File.join(dir, ".env.kamal")
        subshell_value = "$(touch #{marker_file})"
        metachar_value = "a'b\"c;touch #{marker_file};$HOME"
        File.write(env_path, "SUBSHELL_VAR=\"#{subshell_value}\"\nMETA_VAR=#{metachar_value}\n")

        result = run_deploy_entry_point("scripts/deploy/kamal_env.rb", env_path)
        expect(result.exit_status).to eq(0)

        eval_script = <<~SH
          eval "$1"
          printf '%s\n%s\n' "$SUBSHELL_VAR" "$META_VAR"
        SH

        eval_stdout, eval_stderr, eval_status = Open3.capture3("bash", "-c", eval_script, "bash", result.stdout)
        expect(eval_status.exitstatus).to eq(0), eval_stderr
        expect(eval_stdout).to eq("#{subshell_value}\n#{metachar_value}\n")
        expect(File.exist?(marker_file)).to be(false)
      end
    end

    it "exits 1 with an error on stderr when the file is missing" do
      Dir.mktmpdir("sway-kamal-env-missing") do |dir|
        missing_path = File.join(dir, "does-not-exist.env")

        result = run_deploy_entry_point("scripts/deploy/kamal_env.rb", missing_path)

        expect(result.exit_status).to eq(1)
        expect(result.stdout).to eq("")
        expect(result.stderr).to include(missing_path)
      end
    end

    it "exits 1 with an error on stderr when a key is not a valid shell identifier" do
      Dir.mktmpdir("sway-kamal-env-bad-key") do |dir|
        env_path = File.join(dir, ".env.kamal")
        File.write(env_path, "VALID_KEY=ok\nBAD;KEY=nope\n")

        result = run_deploy_entry_point("scripts/deploy/kamal_env.rb", env_path)

        expect(result.exit_status).to eq(1)
        expect(result.stdout).to eq("")
        expect(result.stderr).to include("BAD;KEY")
      end
    end
  end

  describe ".parse" do
    it "returns an ordered hash with whitespace stripped and one matching quote pair removed" do
      Dir.mktmpdir("sway-kamal-env-parse") do |dir|
        env_path = File.join(dir, ".env.kamal")
        File.write(env_path, <<~ENV_FILE)
          # comment
            SPACED_KEY = "  padded  "
          export EXPORTED = 'single'
          UNMATCHED="left-only
          SECOND=two
        ENV_FILE

        parsed = described_class.parse(env_path)

        expect(parsed.keys).to eq(["SPACED_KEY", "EXPORTED", "UNMATCHED", "SECOND"])
        expect(parsed).to eq(
          "SPACED_KEY" => "  padded  ",
          "EXPORTED" => "single",
          "UNMATCHED" => "\"left-only",
          "SECOND" => "two"
        )
      end
    end

    it "raises Errno::ENOENT when the file is missing" do
      expect { described_class.parse("/nonexistent/sway/.env.kamal") }.to raise_error(Errno::ENOENT)
    end
  end

  describe ".to_shell_assignments" do
    it "formats each entry as an exported shell-escaped assignment" do
      output = described_class.to_shell_assignments("FOO" => "hello world", "BAR" => "a'b")

      expect(output).to eq(
        "export FOO=#{Shellwords.escape("hello world")}\n" \
        "export BAR=#{Shellwords.escape("a'b")}\n"
      )
    end

    it "raises ArgumentError for malformed keys" do
      ["", "1BAD", "BAD-KEY", "BAD;KEY", "FOO BAR"].each do |bad_key|
        expect { described_class.to_shell_assignments(bad_key => "val") }.to raise_error(ArgumentError)
      end
    end
  end

  describe ".run" do
    it "defaults DEFAULT_PATH to .env.kamal" do
      expect(described_class::DEFAULT_PATH).to eq(".env.kamal")
    end

    it "writes assignments to out and returns 0" do
      Dir.mktmpdir("sway-kamal-env-run") do |dir|
        env_path = File.join(dir, ".env.kamal")
        File.write(env_path, "ALPHA=one\n")
        out = StringIO.new
        err = StringIO.new

        status = described_class.run(path: env_path, out: out, err: err)

        expect(status).to eq(0)
        expect(out.string).to eq("export ALPHA=one\n")
        expect(err.string).to eq("")
      end
    end

    it "writes to err and returns 1 when the file is missing" do
      out = StringIO.new
      err = StringIO.new

      status = described_class.run(path: "/nonexistent/sway/.env.kamal", out: out, err: err)

      expect(status).to eq(1)
      expect(out.string).to eq("")
      expect(err.string).to include("/nonexistent/sway/.env.kamal")
    end

    it "loads and runs under bare ruby without Rails" do
      kamal_env_rb = File.expand_path("../../../../lib/sway/deploy/kamal_env.rb", __dir__.to_s)
      Dir.mktmpdir("sway-kamal-env-bare") do |dir|
        env_path = File.join(dir, ".env.kamal")
        File.write(env_path, "BARE_TEST=\"hello world\"\n")

        bare_script = <<~RUBY
          require "stringio"
          require_relative #{kamal_env_rb.inspect}
          abort "Rails unexpectedly defined" if defined?(Rails)
          out = StringIO.new
          err = StringIO.new
          status = Sway::Deploy::KamalEnv.run(path: #{env_path.inspect}, out: out, err: err)
          abort "unexpected status: \#{status} err=\#{err.string}" unless status == 0 && out.string == "export BARE_TEST=hello\\\\ world\\n"
        RUBY

        _stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-e", bare_script)
        expect(status.exitstatus).to eq(0), "bare ruby failed: #{stderr}"
      end
    end
  end
end
