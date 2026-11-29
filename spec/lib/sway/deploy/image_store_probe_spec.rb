# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"
require "stringio"
require "tmpdir"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/image_store_probe"

# @lat: [[deploy-preflight#What the preflight checks]]
RSpec.describe "scripts/deploy/image_store_probe.rb" do
  %w[manifest\ unknown not\ found unauthorized no\ basic\ auth].each do |phrase|
    it "prints the ok line and exits 0 when docker exits 1 with #{phrase.inspect}" do
      write_fake("docker", <<~SH)
        echo "Error response from daemon: #{phrase}" >&2
        exit 1
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/image_store_probe.rb",
        settings: {"SWAY_REGISTRY" => "localhost:5000"}
      )

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to eq("  ok    this machine's Docker reaches localhost:5000\n")
      expect(result.stderr).to eq("")
      expect(calls_to("docker").map(&:args)).to eq(
        [["pull", "--quiet", "localhost:5000/sway:preflight-probe-absent"]]
      )
    end
  end

  it "prints the FAIL header and last 2 lines indented 10 spaces and truncated to 200 chars on connection failure" do
    long_line = "detail: #{"x" * 210}"
    write_fake("docker", <<~SH)
      echo "line one ignored"
      echo "earlier connection refused"
      echo "#{long_line}"
      echo "Error response from daemon: Get https://localhost:5000/v2/: dial tcp 127.0.0.1:5000: connect: connection refused" >&2
      exit 1
    SH

    result = run_deploy_entry_point(
      "scripts/deploy/image_store_probe.rb",
      settings: {"SWAY_REGISTRY" => "localhost:5000"}
    )

    expect(result.exit_status).to eq(1)
    expect(result.stdout).to eq(
      "  FAIL  this machine's Docker cannot reach localhost:5000; the build would fail at its upload:\n" \
      "          #{long_line.slice(0, 200)}\n" \
      "          Error response from daemon: Get https://localhost:5000/v2/: dial tcp 127.0.0.1:5000: connect: connection refused\n"
    )
    expect(result.stderr).to eq("")
    expect(calls_to("docker").map(&:args)).to eq(
      [["pull", "--quiet", "localhost:5000/sway:preflight-probe-absent"]]
    )
  end

  it "prints the timeout FAIL line, exits 1, and kills the fake docker when it sleeps past the deadline" do
    Dir.mktmpdir("sway-image-store-probe-timeout") do |dir|
      pid_file = File.join(dir, "docker.pid")
      write_fake("docker", <<~SH)
        printf '%s' "$$" > "$TEST_PID_FILE"
        sleep 30
      SH

      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      result = run_deploy_entry_point(
        "scripts/deploy/image_store_probe.rb",
        "--timeout",
        "0.5",
        env: {"TEST_PID_FILE" => pid_file},
        settings: {"SWAY_REGISTRY" => "localhost:5000"}
      )
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to eq(
        "  FAIL  this machine's Docker did not reach localhost:5000 within 0.5s; the build would fail at its upload\n"
      )
      expect(result.stderr).to eq("")
      expect(elapsed).to be < 5.0

      docker_pid = File.read(pid_file).to_i
      expect(docker_pid).to be > 0
      expect { Process.kill(0, docker_pid) }.to raise_error(Errno::ESRCH)
      expect(calls_to("docker").map(&:args)).to eq(
        [["pull", "--quiet", "localhost:5000/sway:preflight-probe-absent"]]
      )
    end
  end

  it "treats a reachable pattern printed before timing out as reachable" do
    write_fake("docker", <<~SH)
      echo "manifest unknown"
      sleep 30
    SH

    result = run_deploy_entry_point(
      "scripts/deploy/image_store_probe.rb",
      "--timeout",
      "0.5",
      settings: {"SWAY_REGISTRY" => "localhost:5000"}
    )

    expect(result.exit_status).to eq(0)
    expect(result.stdout).to eq("  ok    this machine's Docker reaches localhost:5000\n")
  end

  it "exits non-zero when SWAY_REGISTRY is missing" do
    result = run_deploy_entry_point(
      "scripts/deploy/image_store_probe.rb",
      settings: {}
    )

    expect(result.exit_status).not_to eq(0)
    expect(result.stderr).to include("SWAY_REGISTRY")
  end

  it "prints the FAIL message and exits 1 when docker is not on PATH" do
    result = run_deploy_entry_point(
      "scripts/deploy/image_store_probe.rb",
      path: "/nonexistent",
      settings: {"SWAY_REGISTRY" => "localhost:5000"}
    )

    expect(result.exit_status).to eq(1)
    expect(result.stdout).to start_with(
      "  FAIL  this machine's Docker cannot reach localhost:5000; the build would fail at its upload:\n" \
      "          "
    )
    expect(result.stderr).to eq("")
  end

  it "exits 2 on invalid CLI arguments without running docker" do
    write_fake("docker", "exit 0")

    result = run_deploy_entry_point(
      "scripts/deploy/image_store_probe.rb",
      "--timeout",
      "-1",
      settings: {"SWAY_REGISTRY" => "localhost:5000"}
    )

    expect(result.exit_status).to eq(2)
    expect(result.stderr).to include("image_store_probe.rb:")
    expect(calls_to("docker")).to eq([])
  end
end

RSpec.describe Sway::Deploy::ImageStoreProbe do
  describe ".run" do
    it "defaults timeout to 15s and formats the timeout FAIL line with 'within 15s'" do
      expect(described_class::DEFAULT_TIMEOUT).to eq(15)

      timed_out_result = Sway::Deploy::Command::Result.new(
        exit_status: nil,
        timed_out: true,
        output: ""
      )
      allow(Sway::Deploy::Command).to receive(:run).and_return(timed_out_result)

      out = StringIO.new
      status = described_class.run(out: out, registry: "localhost:5000")

      expect(status).to eq(1)
      expect(out.string).to eq(
        "  FAIL  this machine's Docker did not reach localhost:5000 within 15s; the build would fail at its upload\n"
      )
      expect(Sway::Deploy::Command).to have_received(:run).with(
        ["docker", "pull", "--quiet", "localhost:5000/sway:preflight-probe-absent"],
        timeout: 15
      )
    end

    it "loads and runs under bare ruby without Rails" do
      probe_rb = File.expand_path("../../../../lib/sway/deploy/image_store_probe.rb", __dir__.to_s)
      write_fake("docker", <<~SH)
        echo "not found"
        exit 1
      SH

      bare_script = <<~RUBY
        require "stringio"
        require_relative #{probe_rb.inspect}
        abort "Rails unexpectedly defined" if defined?(Rails)
        buf = StringIO.new
        status = Sway::Deploy::ImageStoreProbe.run(out: buf, registry: "localhost:5000")
        expected = "  ok    this machine's Docker reaches localhost:5000\\n"
        abort "unexpected: status=\#{status} buf=\#{buf.string.inspect}" unless status == 0 && buf.string == expected
      RUBY

      env = {"PATH" => "#{deploy_fake_bin_dir}:#{ENV.fetch("PATH", "")}"}
      _stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, "-e", bare_script)
      expect(status.exitstatus).to eq(0), "bare ruby failed: #{stderr}"
    end
  end
end
