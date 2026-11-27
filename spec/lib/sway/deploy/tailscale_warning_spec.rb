# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"
require "tmpdir"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/tailscale"

RSpec.describe "scripts/deploy/tailscale_warning.rb" do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  it "prints nothing and exits 0 when Tailscale is not used, even without tailscale on PATH" do
    result = run_deploy_entry_point(
      "scripts/deploy/tailscale_warning.rb",
      "--macos-app-path",
      "/nonexistent/Tailscale",
      settings: {"SWAY_HOST" => "192.168.1.10"},
      path: "/usr/bin:/bin"
    )

    expect(result.exit_status).to eq(0)
    expect(result.stdout).to eq("")
    expect(result.stderr).to eq("")
  end

  it "prints a not-installed warning box to stderr and exits 0 when Tailscale is used but no CLI is found" do
    result = run_deploy_entry_point(
      "scripts/deploy/tailscale_warning.rb",
      "--macos-app-path",
      "/nonexistent/Tailscale",
      settings: {"SWAY_HOST" => "100.101.102.103"},
      path: "/usr/bin:/bin"
    )

    expect(result.exit_status).to eq(0)
    expect(result.stdout).to eq("")
    expect(result.stderr).to eq(<<~ERR)

      ==============================================================================
      WARNING: Tailscale is not installed on this machine.
      deploy/config/sway.env reaches 100.101.102.103 over Tailscale,
      so SSH, and an image store reached the same way, will fail.
      Start Tailscale (open the app, or run 'tailscale up') and run this again.
      ==============================================================================

    ERR
  end

  it "prints a not-active warning box to stderr and exits 0 when tailscale exits non-zero" do
    write_fake("tailscale", "exit 1")

    result = run_deploy_entry_point(
      "scripts/deploy/tailscale_warning.rb",
      "--macos-app-path",
      "/nonexistent/Tailscale",
      settings: {
        "SWAY_TAILSCALE_IP" => "100.64.0.5",
        "SWAY_HOST" => "pi.local"
      }
    )

    expect(result.exit_status).to eq(0)
    expect(result.stdout).to eq("")
    expect(result.stderr).to eq(<<~ERR)

      ==============================================================================
      WARNING: Tailscale is not active on this machine.
      deploy/config/sway.env reaches pi.local over Tailscale,
      so SSH, and an image store reached the same way, will fail.
      Start Tailscale (open the app, or run 'tailscale up') and run this again.
      ==============================================================================

    ERR
    expect(calls_to("tailscale").map(&:args)).to eq([["status", "--peers=false"]])
  end

  it "prints a not-active warning box to stderr and exits 0 well under 10s when tailscale hangs past the 3s timeout" do
    write_fake("tailscale", "sleep 10")

    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    result = run_deploy_entry_point(
      "scripts/deploy/tailscale_warning.rb",
      "--macos-app-path",
      "/nonexistent/Tailscale",
      settings: {"SWAY_HOST" => "100.64.0.5"}
    )
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

    expect(result.exit_status).to eq(0)
    expect(result.stdout).to eq("")
    expect(result.stderr).to include("WARNING: Tailscale is not active on this machine.")
    expect(elapsed).to be < 8.0
  end

  it "prints nothing and exits 0 when tailscale exits 0 after receiving status --peers=false" do
    write_fake("tailscale", "exit 0")

    result = run_deploy_entry_point(
      "scripts/deploy/tailscale_warning.rb",
      "--macos-app-path",
      "/nonexistent/Tailscale",
      settings: {"SWAY_HOST" => "100.127.255.1"}
    )

    expect(result.exit_status).to eq(0)
    expect(result.stdout).to eq("")
    expect(result.stderr).to eq("")
    expect(calls_to("tailscale").map(&:args)).to eq([["status", "--peers=false"]])
  end

  it "uses 'the serving machine' when SWAY_TAILSCALE_IP is set without SWAY_HOST" do
    result = run_deploy_entry_point(
      "scripts/deploy/tailscale_warning.rb",
      "--macos-app-path",
      "/nonexistent/Tailscale",
      settings: {"SWAY_TAILSCALE_IP" => "100.64.0.5"},
      path: "/usr/bin:/bin"
    )

    expect(result.exit_status).to eq(0)
    expect(result.stderr).to include("deploy/config/sway.env reaches the serving machine over Tailscale,")
  end

  it "falls back to --macos-app-path when tailscale is not on PATH" do
    Dir.mktmpdir("sway-macos-tailscale", deploy_tmp_dir) do |dir|
      app_cli = File.join(dir, "Tailscale")
      File.write(app_cli, "#!/usr/bin/env bash\nexit 0\n")
      File.chmod(0o755, app_cli)

      result = run_deploy_entry_point(
        "scripts/deploy/tailscale_warning.rb",
        "--macos-app-path",
        app_cli,
        settings: {"SWAY_HOST" => "100.64.0.10"},
        path: "/usr/bin:/bin"
      )

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to eq("")
      expect(result.stderr).to eq("")
    end
  end
end

RSpec.describe Sway::Deploy::Tailscale do
  it "matches only CGNAT 100.64.0.0/10 addresses in CGNAT_HOST_PREFIX and CGNAT_IPV4" do
    expect(described_class::CGNAT_HOST_PREFIX.match?("100.64.0.1")).to be(true)
    expect(described_class::CGNAT_HOST_PREFIX.match?("100.127.255.254")).to be(true)
    expect(described_class::CGNAT_HOST_PREFIX.match?("100.63.255.254")).to be(false)
    expect(described_class::CGNAT_HOST_PREFIX.match?("100.128.0.1")).to be(false)

    expect(described_class::CGNAT_IPV4.match?("100.64.0.1")).to be(true)
    expect(described_class::CGNAT_IPV4.match?("100.127.255.254")).to be(true)
    expect(described_class::CGNAT_IPV4.match?("100.64.0.1:8080")).to be(false)
    expect(described_class::CGNAT_IPV4.match?("100.63.0.1")).to be(false)
    expect(described_class::CGNAT_IPV4.match?("100.128.0.1")).to be(false)
  end

  it "determines uses_tailscale? from explicit host or tailscale_ip" do
    expect(described_class.uses_tailscale?(host: "192.168.1.10", tailscale_ip: nil)).to be(false)
    expect(described_class.uses_tailscale?(host: "100.63.0.1", tailscale_ip: "")).to be(false)
    expect(described_class.uses_tailscale?(host: "100.64.0.1", tailscale_ip: nil)).to be(true)
    expect(described_class.uses_tailscale?(host: "pi.local", tailscale_ip: "100.64.0.5")).to be(true)
  end

  it "loads under bare ruby without Rails" do
    tailscale_rb = File.expand_path("../../../../lib/sway/deploy/tailscale.rb", __dir__.to_s)
    bare_script = <<~RUBY
      require_relative #{tailscale_rb.inspect}
      abort "Rails unexpectedly defined" if defined?(Rails)
      abort "unexpected result" unless Sway::Deploy::Tailscale.uses_tailscale?(host: "100.64.0.1", tailscale_ip: nil)
    RUBY

    _stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-e", bare_script)
    expect(status.exitstatus).to eq(0), "bare ruby failed: #{stderr}"
  end
end
