# frozen_string_literal: true

require "spec_helper"
require "json"
require "tmpdir"
require_relative "env_helpers"
require_relative "deploy_entry_point_helper"

RSpec.describe DeployEntryPointHelper do
  # @type self: DeployEntryPointSpecContext
  include described_class

  it "records arguments and stdin for each fake while leaving stdin readable by the fake body" do
    fixture = "spec/fixtures/deploy_entry_point/sample_entry_point.rb"
    write_fake("probe", <<~SH)
      printf 'seen:'
      cat
    SH

    result = run_deploy_entry_point(fixture, "invoke-fakes")

    expect(result.success?).to be(true)
    expect(result.exit_status).to eq(0)
    expect(result.stdout).to include("probe_stdout=seen:stdin payload\nline two\n")
    expect(result.stdout).to include("probe_exit=0\n")

    recorded = calls_to("probe")
    expect(recorded.length).to eq(1)
    call = recorded.first || raise("expected a recorded call")
    expect(call.args).to eq(["first arg", "with spaces", "", "--flag=1"])
    expect(call.stdin).to eq("stdin payload\nline two\n")
  end

  it "records multiple calls in order, supports zero-argument calls, and handles fakes that ignore stdin" do
    fixture = "spec/fixtures/deploy_entry_point/sample_entry_point.rb"
    bin_path = write_fake("worker", "printf 'arg_count=%d\\n' \"$#\"")
    empty_path = write_fake("noop")

    expect(File.dirname(bin_path)).to eq(deploy_fake_bin_dir)
    expect(File.executable?(bin_path)).to be(true)
    expect(File.executable?(empty_path)).to be(true)

    first_run = run_deploy_entry_point(fixture, "invoke-extra", "worker", stdin: "ignored input\n")
    second_run = run_deploy_entry_point(fixture, "invoke-extra", "worker", "alpha", "beta gamma", stdin: "second\n")
    noop_run = run_deploy_entry_point(fixture, "invoke-extra", "noop", "only-arg")

    expect(first_run.stdout).to eq("arg_count=0\n")
    expect(second_run.stdout).to eq("arg_count=2\n")
    expect(noop_run.success?).to be(true)

    recorded = calls_to("worker")
    expect(recorded.map(&:args)).to eq([[], ["alpha", "beta gamma"]])
    expect(recorded.map(&:stdin)).to eq(["ignored input\n", "second\n"])
    expect(calls_to("noop").map(&:args)).to eq([["only-arg"]])
    expect(calls_to("never-called")).to eq([])
  end

  it "scrubs parent SWAY_* variables and passes settings through SWAY_DEPLOY_CONFIG_FILE" do
    fixture = "spec/fixtures/deploy_entry_point/sample_entry_point.rb"

    with_env("SWAY_HOST" => "parent-host.invalid", "SWAY_OTHER_PARENT_VAR" => "leaked-from-parent") do
      result = run_deploy_entry_point(
        fixture,
        "inspect-config",
        settings: {
          "SWAY_HOST" => "settings-host.invalid",
          "SWAY_STORAGE_DIR" => "/mnt/my disk/sway"
        }
      )

      expect(result.success?).to be(true)
      payload = JSON.parse(result.stdout)
      expect(payload["sway_host_env"]).to be_nil
      expect(payload["sway_other_env"]).to be_nil
      expect(payload["sway_deploy_config_file"]).to end_with(".env")
      expect(payload["config_host"]).to eq("settings-host.invalid")
      expect(payload["config_storage_dir"]).to eq("/mnt/my disk/sway")
    end
  end

  it "does not fall back to deploy/config/sway.test.env when settings are empty, and lets env override both" do
    fixture = "spec/fixtures/deploy_entry_point/sample_entry_point.rb"

    empty_result = run_deploy_entry_point(fixture, "inspect-config", settings: {})
    empty_payload = JSON.parse(empty_result.stdout)
    expect(empty_payload["config_host"]).to be_nil

    override_result = run_deploy_entry_point(
      fixture,
      "inspect-config",
      settings: {"SWAY_HOST" => "from-settings.invalid"},
      env: {"SWAY_HOST" => "from-env-override.invalid"}
    )
    override_payload = JSON.parse(override_result.stdout)
    expect(override_payload["sway_host_env"]).to eq("from-env-override.invalid")
    expect(override_payload["config_host"]).to eq("from-env-override.invalid")
  end

  it "returns stdout, stderr, exit_status, and Process::Status separately" do
    fixture = "spec/fixtures/deploy_entry_point/sample_entry_point.rb"

    result = run_deploy_entry_point(fixture, "streams-and-exit", "7")

    expect(result.stdout).to eq("out-line-1\nout-line-2\n")
    expect(result.stderr).to eq("err-line-1\n")
    expect(result.exit_status).to eq(7)
    expect(result.status).to be_a(Process::Status)
    expect(result.status.exitstatus).to eq(7)
    expect(result.success?).to be(false)
  end

  it "supports custom stdin, chdir, and path overrides while keeping fakes ahead on PATH" do
    fixture = "spec/fixtures/deploy_entry_point/sample_entry_point.rb"

    stdin_result = run_deploy_entry_point(fixture, "echo-stdin", stdin: "direct stdin\n")
    expect(stdin_result.stdout).to eq("direct stdin\n")

    Dir.mktmpdir("deploy-helper-chdir") do |other_dir|
      chdir_result = run_deploy_entry_point(fixture, "inspect-config", chdir: other_dir)
      expect(JSON.parse(chdir_result.stdout)["pwd"]).to eq(File.realpath(other_dir))
    end

    Dir.mktmpdir("deploy-helper-extra-bin", Pathname.new(File.expand_path("../..", __dir__.to_s)).join("tmp").tap(&:mkpath).to_s) do |extra_bin|
      tool_path = File.join(extra_bin, "custom_tool")
      File.write(tool_path, "#!/usr/bin/env bash\nexit 0\n")
      File.chmod(0o755, tool_path)

      with_env("PATH" => "#{extra_bin}:#{ENV.fetch("PATH")}") do
        default_run = run_deploy_entry_point(fixture, "check-command", "custom_tool")
        expect(default_run.success?).to be(true)

        write_fake("custom_fake", "exit 0")
        restricted_run = run_deploy_entry_point(fixture, "check-command", "custom_tool", path: "/usr/bin:/bin")
        expect(restricted_run.success?).to be(false)

        fake_still_runs = run_deploy_entry_point(fixture, "check-command", "custom_fake", path: "/usr/bin:/bin")
        expect(fake_still_runs.success?).to be(true)
      end
    end
  end

  describe "temporary directory cleanup" do
    tracked_paths = [] #: Array[String]

    around do |example|
      tracked_paths.clear
      example.run
      expect(tracked_paths).not_to be_empty
      tracked_paths.each do |path|
        expect(File.exist?(path)).to be(false)
      end
    end

    it "removes temporary directories and config files after each example" do
      fixture = "spec/fixtures/deploy_entry_point/sample_entry_point.rb"
      write_fake("ephemeral", "exit 0")
      result = run_deploy_entry_point(fixture, "inspect-config", settings: {"SWAY_HOST" => "x"})
      config_file = JSON.parse(result.stdout).fetch("sway_deploy_config_file").to_s

      expect(Dir.exist?(deploy_fake_bin_dir)).to be(true)
      expect(File.exist?(config_file)).to be(true)

      tracked_paths << deploy_fake_bin_dir
      tracked_paths << config_file
    end
  end
end

RSpec.describe "DeployEntryPointHelper auto-inclusion", type: :deploy_entry_point do
  it "includes DeployEntryPointHelper automatically for type: :deploy_entry_point" do
    fixture = "spec/fixtures/deploy_entry_point/sample_entry_point.rb"
    write_fake("tagged_cmd", "echo ok")

    result = run_deploy_entry_point(fixture, "invoke-extra", "tagged_cmd")

    expect(result.stdout).to eq("ok\n")
  end

  it "runs child entry points without Bundler so fake bundle stays ahead on PATH" do
    fixture = "spec/fixtures/deploy_entry_point/sample_entry_point.rb"
    write_fake("bundle", "printf 'fake-bundle-won\\n'")

    result = run_deploy_entry_point(fixture, "invoke-extra", "bundle")

    expect(result.exit_status).to eq(0)
    expect(result.stdout).to eq("fake-bundle-won\n")
    expect(calls_to("bundle").length).to eq(1)
  end
end
