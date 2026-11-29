# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"
require "stringio"
require "tmpdir"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/tailscale_mesh_ip"

RSpec.describe "scripts/deploy/tailscale_mesh_ip.rb" do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  expected_banner = <<~BANNER

    #############################################################################
    deploy.sh -> Probe for active Tailscale mesh IP
    #############################################################################

  BANNER

  it "prints SWAY_TAILSCALE_IP unchanged on stdout and skips probing when SWAY_TAILSCALE_IP is configured" do
    write_fake("tailscale", "exit 1")
    write_fake("ssh", "exit 1")

    result = run_deploy_entry_point(
      "scripts/deploy/tailscale_mesh_ip.rb",
      "--macos-app-path",
      "/nonexistent/Tailscale",
      settings: {
        "SWAY_TAILSCALE_IP" => "100.64.0.99",
        "SWAY_HOST" => "pi.local"
      }
    )

    expect(result.exit_status).to eq(0)
    expect(result.stdout).to eq("SWAY_TAILSCALE_IP=100.64.0.99\n")
    expect(result.stderr).to eq("#{expected_banner}  using configured SWAY_TAILSCALE_IP: 100.64.0.99\n")
    expect(calls_to("tailscale")).to be_empty
    expect(calls_to("ssh")).to be_empty
  end

  it "uses configured SWAY_TAILSCALE_IP even when --target is passed" do
    write_fake("tailscale", "exit 1")
    write_fake("ssh", "exit 1")

    result = run_deploy_entry_point(
      "scripts/deploy/tailscale_mesh_ip.rb",
      "--target",
      "spare",
      "--macos-app-path",
      "/nonexistent/Tailscale",
      settings: {
        "SWAY_TAILSCALE_IP" => "100.64.0.77",
        "SWAY_HOST" => "spare.local"
      }
    )

    expect(result.exit_status).to eq(0)
    expect(result.stdout).to eq("SWAY_TAILSCALE_IP=100.64.0.77\n")
    expect(result.stderr).to eq("#{expected_banner}  using configured SWAY_TAILSCALE_IP: 100.64.0.77\n")
    expect(calls_to("tailscale")).to be_empty
    expect(calls_to("ssh")).to be_empty
  end

  it "prints nothing on stdout and skips probing when --target is passed without SWAY_TAILSCALE_IP" do
    write_fake("tailscale", "exit 1")
    write_fake("ssh", "exit 1")

    result = run_deploy_entry_point(
      "scripts/deploy/tailscale_mesh_ip.rb",
      "--target",
      "spare",
      "--macos-app-path",
      "/nonexistent/Tailscale",
      settings: {
        "SWAY_TAILSCALE_IP" => "",
        "SWAY_HOST" => "100.100.1.2"
      }
    )

    expect(result.exit_status).to eq(0)
    expect(result.stdout).to eq("")
    expect(result.stderr).to eq("#{expected_banner}  skipped: practice run does not probe Tailscale.\n")
    expect(calls_to("tailscale")).to be_empty
    expect(calls_to("ssh")).to be_empty
  end

  it "prints SWAY_HOST without probing when SWAY_HOST is already in 100.64.0.0/10" do
    write_fake("tailscale", "exit 1")
    write_fake("ssh", "exit 1")

    result = run_deploy_entry_point(
      "scripts/deploy/tailscale_mesh_ip.rb",
      "--macos-app-path",
      "/nonexistent/Tailscale",
      settings: {"SWAY_HOST" => "100.100.1.2"}
    )

    expect(result.exit_status).to eq(0)
    expect(result.stdout).to eq("SWAY_TAILSCALE_IP=100.100.1.2\n")
    expect(result.stderr).to eq("#{expected_banner}  SWAY_HOST is already a Tailscale address: 100.100.1.2\n")
    expect(calls_to("tailscale")).to be_empty
    expect(calls_to("ssh")).to be_empty
  end

  it "probes local and remote Tailscale and prints the remote CGNAT IP when both are active" do
    write_fake("tailscale", <<~SH)
      case "$1" in
        status)
          exit 0
          ;;
        ip)
          printf '100.64.1.10\\nfd7a:115c:a1e0::1\\n'
          exit 0
          ;;
        *)
          exit 1
          ;;
      esac
    SH
    write_fake("ssh", <<~SH)
      printf '100.127.255.1\\n'
      exit 0
    SH

    result = run_deploy_entry_point(
      "scripts/deploy/tailscale_mesh_ip.rb",
      "--macos-app-path",
      "/nonexistent/Tailscale",
      settings: {"SWAY_HOST" => "pi.local"}
    )

    expect(result.exit_status).to eq(0)
    expect(result.stdout).to eq("SWAY_TAILSCALE_IP=100.127.255.1\n")
    expect(result.stderr).to eq(
      "#{expected_banner}" \
      "deploy.sh -> Probing for active Tailscale on pi.local...\n" \
      "  detected active Tailscale IP: 100.127.255.1\n"
    )
    expect(calls_to("tailscale").map(&:args)).to eq([
      ["status", "--peers=false"],
      ["ip", "-4"]
    ])

    ssh_call = calls_to("ssh").first || raise("expected a recorded ssh call")
    expect(ssh_call.args).to eq([
      "-o",
      "BatchMode=yes",
      "-o",
      "ConnectTimeout=2",
      "kamal@pi.local",
      "timeout 2 tailscale status --peers=false >/dev/null 2>&1 && timeout 2 tailscale ip -4 2>/dev/null"
    ])
  end

  it "passes -i with expanded SWAY_SSH_KEY, IdentitiesOnly=yes, and SWAY_DEPLOY_USER to ssh" do
    write_fake("tailscale", <<~SH)
      if [ "$1" = "ip" ]; then
        printf '100.64.0.10\\n'
      fi
      exit 0
    SH
    write_fake("ssh", "printf '100.64.0.20\\n'")

    Dir.mktmpdir("sway-ts-probe-home") do |fake_home|
      result = run_deploy_entry_point(
        "scripts/deploy/tailscale_mesh_ip.rb",
        "--macos-app-path",
        "/nonexistent/Tailscale",
        env: {"HOME" => fake_home},
        settings: {
          "SWAY_HOST" => "pi.example.internal",
          "SWAY_DEPLOY_USER" => "deploy-user",
          "SWAY_SSH_KEY" => "~/.ssh/sway_test_key"
        }
      )

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to eq("SWAY_TAILSCALE_IP=100.64.0.20\n")

      ssh_call = calls_to("ssh").first || raise("expected a recorded ssh call")
      expect(ssh_call.args).to eq([
        "-o",
        "BatchMode=yes",
        "-o",
        "ConnectTimeout=2",
        "-i",
        File.join(fake_home, ".ssh/sway_test_key"),
        "-o",
        "IdentitiesOnly=yes",
        "deploy-user@pi.example.internal",
        "timeout 2 tailscale status --peers=false >/dev/null 2>&1 && timeout 2 tailscale ip -4 2>/dev/null"
      ])
    end
  end

  it "falls back to --macos-app-path when tailscale is not on PATH" do
    write_fake("ssh", "printf '100.64.9.9\\n'")

    Dir.mktmpdir("sway-macos-tailscale", deploy_tmp_dir) do |dir|
      app_cli = File.join(dir, "Tailscale")
      File.write(app_cli, <<~SH)
        #!/usr/bin/env bash
        if [ "$1" = "ip" ]; then
          printf '100.64.9.1\\n'
        fi
        exit 0
      SH
      File.chmod(0o755, app_cli)

      result = run_deploy_entry_point(
        "scripts/deploy/tailscale_mesh_ip.rb",
        "--macos-app-path",
        app_cli,
        settings: {"SWAY_HOST" => "pi.local"},
        path: "#{deploy_fake_bin_dir}:/usr/bin:/bin"
      )

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to eq("SWAY_TAILSCALE_IP=100.64.9.9\n")
      expect(calls_to("ssh").length).to eq(1)
    end
  end

  it "falls back to LAN with empty stdout and exit 0 when local tailscale CLI is missing" do
    write_fake("ssh", "printf '100.64.0.20\\n'")

    result = run_deploy_entry_point(
      "scripts/deploy/tailscale_mesh_ip.rb",
      "--macos-app-path",
      "/nonexistent/Tailscale",
      settings: {"SWAY_HOST" => "pi.local"},
      path: "#{deploy_fake_bin_dir}:/usr/bin:/bin"
    )

    expect(result.exit_status).to eq(0)
    expect(result.stdout).to eq("")
    expect(result.stderr).to eq(
      "#{expected_banner}" \
      "deploy.sh -> Probing for active Tailscale on pi.local...\n" \
      "  Tailscale not active on both hosts; falling back to LAN-only SWAY_HOST (pi.local).\n"
    )
    expect(calls_to("ssh")).to be_empty
  end

  it "falls back to LAN with empty stdout and exit 0 when local tailscale is inactive" do
    write_fake("tailscale", "exit 1")
    write_fake("ssh", "printf '100.64.0.20\\n'")

    result = run_deploy_entry_point(
      "scripts/deploy/tailscale_mesh_ip.rb",
      "--macos-app-path",
      "/nonexistent/Tailscale",
      settings: {"SWAY_HOST" => "pi.local"}
    )

    expect(result.exit_status).to eq(0)
    expect(result.stdout).to eq("")
    expect(result.stderr).to eq(
      "#{expected_banner}" \
      "deploy.sh -> Probing for active Tailscale on pi.local...\n" \
      "  Tailscale not active on both hosts; falling back to LAN-only SWAY_HOST (pi.local).\n"
    )
    expect(calls_to("tailscale").map(&:args)).to eq([["status", "--peers=false"]])
    expect(calls_to("ssh")).to be_empty
  end

  it "falls back to LAN with empty stdout and exit 0 when remote IP is out of CGNAT range" do
    write_fake("tailscale", <<~SH)
      if [ "$1" = "ip" ]; then
        printf '100.64.0.10\\n'
      fi
      exit 0
    SH
    write_fake("ssh", "printf '192.168.1.5\\n'")

    result = run_deploy_entry_point(
      "scripts/deploy/tailscale_mesh_ip.rb",
      "--macos-app-path",
      "/nonexistent/Tailscale",
      settings: {"SWAY_HOST" => "pi.local"}
    )

    expect(result.exit_status).to eq(0)
    expect(result.stdout).to eq("")
    expect(result.stderr).to eq(
      "#{expected_banner}" \
      "deploy.sh -> Probing for active Tailscale on pi.local...\n" \
      "  Tailscale not active on both hosts; falling back to LAN-only SWAY_HOST (pi.local).\n"
    )
    expect(calls_to("ssh").length).to eq(1)
  end

  it "falls back to LAN with empty stdout and exit 0 when remote ssh returns empty output or fails" do
    write_fake("tailscale", <<~SH)
      if [ "$1" = "ip" ]; then
        printf '100.64.0.10\\n'
      fi
      exit 0
    SH
    write_fake("ssh", "exit 255")

    result = run_deploy_entry_point(
      "scripts/deploy/tailscale_mesh_ip.rb",
      "--macos-app-path",
      "/nonexistent/Tailscale",
      settings: {"SWAY_HOST" => "pi.local"}
    )

    expect(result.exit_status).to eq(0)
    expect(result.stdout).to eq("")
    expect(result.stderr).to eq(
      "#{expected_banner}" \
      "deploy.sh -> Probing for active Tailscale on pi.local...\n" \
      "  Tailscale not active on both hosts; falling back to LAN-only SWAY_HOST (pi.local).\n"
    )
  end

  it "falls back to LAN without calling ssh when local tailscale ip -4 is out of range" do
    write_fake("tailscale", <<~SH)
      if [ "$1" = "ip" ]; then
        printf '100.128.0.1\\n'
      fi
      exit 0
    SH
    write_fake("ssh", "printf '100.64.0.20\\n'")

    result = run_deploy_entry_point(
      "scripts/deploy/tailscale_mesh_ip.rb",
      "--macos-app-path",
      "/nonexistent/Tailscale",
      settings: {"SWAY_HOST" => "pi.local"}
    )

    expect(result.exit_status).to eq(0)
    expect(result.stdout).to eq("")
    expect(result.stderr).to include("  Tailscale not active on both hosts; falling back to LAN-only SWAY_HOST (pi.local).\n")
    expect(calls_to("ssh")).to be_empty
  end

  it "escapes SWAY_TAILSCALE_IP safely for shell eval when configured" do
    result = run_deploy_entry_point(
      "scripts/deploy/tailscale_mesh_ip.rb",
      settings: {"SWAY_TAILSCALE_IP" => "100.64.0.1; echo pwned"}
    )

    expect(result.exit_status).to eq(0)
    expect(result.stdout).to eq("SWAY_TAILSCALE_IP=#{Shellwords.escape("100.64.0.1; echo pwned")}\n")
  end

  it "exits 2 with empty stdout on invalid CLI options" do
    result = run_deploy_entry_point(
      "scripts/deploy/tailscale_mesh_ip.rb",
      "--unknown-flag"
    )

    expect(result.exit_status).to eq(2)
    expect(result.stdout).to eq("")
    expect(result.stderr).to include("tailscale_mesh_ip.rb:")
  end

  it "does not skip when --target is empty" do
    write_fake("tailscale", "exit 1")
    write_fake("ssh", "exit 1")

    result = run_deploy_entry_point(
      "scripts/deploy/tailscale_mesh_ip.rb",
      "--target",
      "",
      "--macos-app-path",
      "/nonexistent/Tailscale",
      settings: {"SWAY_HOST" => "100.100.1.2"}
    )

    expect(result.exit_status).to eq(0)
    expect(result.stdout).to eq("SWAY_TAILSCALE_IP=100.100.1.2\n")
  end

  it "falls back to LAN without invoking ssh when SWAY_HOST is blank" do
    write_fake("tailscale", <<~SH)
      if [ "$1" = "ip" ]; then
        printf '100.64.0.10\\n'
      fi
      exit 0
    SH
    write_fake("ssh", "printf '100.64.0.20\\n'")

    result = run_deploy_entry_point(
      "scripts/deploy/tailscale_mesh_ip.rb",
      "--macos-app-path",
      "/nonexistent/Tailscale",
      settings: {}
    )

    expect(result.exit_status).to eq(0)
    expect(result.stdout).to eq("")
    expect(result.stderr).to include("  Tailscale not active on both hosts; falling back to LAN-only SWAY_HOST ().")
    expect(calls_to("ssh")).to be_empty
  end
end

RSpec.describe Sway::Deploy::TailscaleMeshIp do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  it "defines LOCAL_TIMEOUT = 2 and SSH_TIMEOUT = 5" do
    expect(described_class::LOCAL_TIMEOUT).to eq(2)
    expect(described_class::SSH_TIMEOUT).to eq(5)
  end

  it "forwards LOCAL_TIMEOUT and SSH_TIMEOUT to Tailscale and Command" do
    err = StringIO.new
    allow(SwayDeployConfig).to receive(:[]).with("SWAY_TAILSCALE_IP").and_return(nil)
    allow(SwayDeployConfig).to receive(:[]).with("SWAY_HOST").and_return("pi.local")
    allow(SwayDeployConfig).to receive(:[]).with("SWAY_DEPLOY_USER").and_return(nil)
    allow(SwayDeployConfig).to receive(:[]).with("SWAY_SSH_KEY").and_return(nil)

    allow(Sway::Deploy::Tailscale).to receive(:cli_path).with(macos_app_path: "/custom/Tailscale").and_return("/usr/bin/tailscale")
    allow(Sway::Deploy::Tailscale).to receive(:active?).with(cli: "/usr/bin/tailscale", timeout: 2).and_return(true)

    local_ip_result = Sway::Deploy::Command::Result.new(exit_status: 0, timed_out: false, output: "100.64.0.5\n")
    remote_ip_result = Sway::Deploy::Command::Result.new(exit_status: 0, timed_out: false, output: "100.64.0.8\n")
    allow(Sway::Deploy::Command).to receive(:run)
      .with(["/usr/bin/tailscale", "ip", "-4"], timeout: 2)
      .and_return(local_ip_result)
    allow(Sway::Deploy::Command).to receive(:run)
      .with(
        [
          "ssh",
          "-o",
          "BatchMode=yes",
          "-o",
          "ConnectTimeout=2",
          "kamal@pi.local",
          "timeout 2 tailscale status --peers=false >/dev/null 2>&1 && timeout 2 tailscale ip -4 2>/dev/null"
        ],
        timeout: 5
      )
      .and_return(remote_ip_result)

    result = described_class.run(macos_app_path: "/custom/Tailscale", err: err)

    expect(result).to be_a(Sway::Deploy::TailscaleMeshIp::Result)
    expect(result.tailscale_ip).to eq("100.64.0.8")
    expect(result.exit_status).to eq(0)
  end

  it "times out hung ssh within ssh_timeout and returns Result with nil tailscale_ip and exit_status 0" do
    write_fake("tailscale", <<~SH)
      if [ "$1" = "ip" ]; then
        printf '100.64.0.10\\n'
      fi
      exit 0
    SH
    write_fake("ssh", "sleep 10")

    allow(SwayDeployConfig).to receive(:[]).with("SWAY_TAILSCALE_IP").and_return(nil)
    allow(SwayDeployConfig).to receive(:[]).with("SWAY_HOST").and_return("pi.local")
    allow(SwayDeployConfig).to receive(:[]).with("SWAY_DEPLOY_USER").and_return(nil)
    allow(SwayDeployConfig).to receive(:[]).with("SWAY_SSH_KEY").and_return(nil)

    err = StringIO.new
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    env_path = "#{deploy_fake_bin_dir}:#{ENV.fetch("PATH", "")}"
    allow(Sway::Deploy::Tailscale).to receive(:cli_path).and_return(File.join(deploy_fake_bin_dir, "tailscale"))

    old_path = ENV["PATH"]
    begin
      ENV["PATH"] = env_path
      result = described_class.run(macos_app_path: "/nonexistent/Tailscale", local_timeout: 1, ssh_timeout: 0.4, err: err)
    ensure
      ENV["PATH"] = old_path
    end
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

    expect(result.exit_status).to eq(0)
    expect(result.tailscale_ip).to be_nil
    expect(err.string).to include("  Tailscale not active on both hosts; falling back to LAN-only SWAY_HOST (pi.local).\n")
    expect(elapsed).to be < 4.0
  end

  it "loads and runs under bare ruby without Rails" do
    mesh_ip_rb = File.expand_path("../../../../lib/sway/deploy/tailscale_mesh_ip.rb", __dir__.to_s)
    bare_script = <<~RUBY
      require "stringio"
      require_relative #{mesh_ip_rb.inspect}
      abort "Rails unexpectedly defined" if defined?(Rails)
      err = StringIO.new
      result = Sway::Deploy::TailscaleMeshIp.run(target: "spare", err: err)
      abort "unexpected tailscale_ip" unless result.tailscale_ip.nil? && result.exit_status == 0
      abort "unexpected stderr: \#{err.string.inspect}" unless err.string.include?("skipped: practice run does not probe Tailscale.")
    RUBY

    env = {
      "RAILS_ENV" => nil,
      "RACK_ENV" => nil,
      "SWAY_TAILSCALE_IP" => nil,
      SwayDeployConfig::FILE_VARIABLE => "/nonexistent/sway.env"
    }
    _stdout, stderr, status = Bundler.with_unbundled_env { Open3.capture3(env, RbConfig.ruby, "-e", bare_script) }
    expect(status.exitstatus).to eq(0), "bare ruby failed: #{stderr}"
  end
end
