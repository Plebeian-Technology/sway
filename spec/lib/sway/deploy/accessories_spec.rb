# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"
require "stringio"
require "tmpdir"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/accessories"

RSpec.describe Sway::Deploy::Accessories do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  sway_test_env_path = File.expand_path("../../../../deploy/config/sway.test.env", __dir__.to_s)
  sway_test_settings = File.readlines(sway_test_env_path, chomp: true).each_with_object({}) do |line, values|
    stripped = line.strip
    next if stripped.empty? || stripped.start_with?("#")

    name, separator, raw = stripped.partition("=")
    next if separator.empty?

    values[name.strip] = raw.strip
  end #: Hash[String, String]

  expected_accessories = %w[cloudflare_tunnel litestream rails_pulse beszel beszel_agent auditd]

  describe "scripts/deploy/accessories.rb" do
    it "reboots every accessory in config/deploy.yml in order by default and exits 0" do
      write_fake("kamal", <<~SH)
        printf 'kamal %s\\n' "$*"
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/accessories.rb",
        settings: sway_test_settings
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(calls_to("kamal").map(&:args)).to eq(
        expected_accessories.map { |name| ["accessory", "reboot", name, "--verbose"] }
      )
      expected_accessories.each do |name|
        expect(result.stdout).to include("kamal accessory reboot #{name} --verbose\n")
      end
    end

    it "boots every accessory in config/deploy.yml in order when --initial-deploy is passed" do
      write_fake("kamal", <<~SH)
        printf 'kamal %s\\n' "$*"
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/accessories.rb",
        "--initial-deploy",
        settings: sway_test_settings
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(calls_to("kamal").map(&:args)).to eq(
        expected_accessories.map { |name| ["accessory", "boot", name, "--verbose"] }
      )
      expected_accessories.each do |name|
        expect(result.stdout).to include("kamal accessory boot #{name} --verbose\n")
      end
    end

    it "stops immediately and exits non-zero when an accessory call fails" do
      write_fake("kamal", <<~SH)
        if [ "$3" = "litestream" ]; then
          echo "litestream failed" >&2
          exit 7
        fi
        echo "ok $3"
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/accessories.rb",
        settings: sway_test_settings
      )

      expect(result.exit_status).to eq(7)
      expect(result.stdout).to include("ok cloudflare_tunnel\n")
      expect(result.stdout).to include("litestream failed\n")
      expect(calls_to("kamal").map(&:args)).to eq([
        ["accessory", "reboot", "cloudflare_tunnel", "--verbose"],
        ["accessory", "reboot", "litestream", "--verbose"]
      ])
    end

    it "reads accessory names from a custom ERB deploy config passed via --config" do
      write_fake("kamal", "exit 0")

      Dir.mktmpdir("sway-accessories-config") do |dir|
        custom_config = File.join(dir, "deploy.yml")
        File.write(custom_config, <<~YAML)
          <% first = "alpha" %>
          accessories:
            <%= first %>:
              image: example/alpha:latest
            beta:
              image: example/beta:latest
        YAML

        result = run_deploy_entry_point(
          "scripts/deploy/accessories.rb",
          "--config",
          custom_config
        )

        expect(result.exit_status).to eq(0)
        expect(calls_to("kamal").map(&:args)).to eq([
          ["accessory", "reboot", "alpha", "--verbose"],
          ["accessory", "reboot", "beta", "--verbose"]
        ])
      end
    end

    it "exits 1 without calling kamal when given an unknown option or positional argument" do
      write_fake("kamal", "exit 0")

      result = run_deploy_entry_point(
        "scripts/deploy/accessories.rb",
        "--bogus"
      )

      expect(result.exit_status).to eq(1)
      expect(result.stderr).not_to be_empty
      expect(calls_to("kamal")).to be_empty
    end
  end

  describe ".run" do
    it "defaults timeout to 300s and points to config/deploy.yml" do
      expect(described_class::DEFAULT_TIMEOUT).to eq(300)
      expect(File.file?(described_class::DEFAULT_DEPLOY_CONFIG_PATH)).to be(true)
      expect(File.basename(described_class::DEFAULT_DEPLOY_CONFIG_PATH)).to eq("deploy.yml")
    end

    it "raises ArgumentError on invalid timeout" do
      expect { described_class.run(timeout: -1) }.to raise_error(ArgumentError)
    end

    it "returns 1 when a command times out" do
      out = StringIO.new
      timed_out = Sway::Deploy::Command::Result.new(exit_status: nil, timed_out: true, output: "")
      allow(Sway::Deploy::Command).to receive(:run).and_return(timed_out)

      Dir.mktmpdir("sway-accessories-timeout") do |dir|
        config_path = File.join(dir, "deploy.yml")
        File.write(config_path, <<~YAML)
          accessories:
            one:
              image: example/one:latest
            two:
              image: example/two:latest
        YAML

        status = described_class.run(
          out: out,
          timeout: 15,
          deploy_config_path: config_path
        )

        expect(status).to eq(1)
        expect(Sway::Deploy::Command).to have_received(:run).once.with(
          ["kamal", "accessory", "reboot", "one", "--verbose"],
          timeout: 15,
          echo_to: out
        )
      end
    end

    it "loads and runs under bare ruby without Rails" do
      accessories_rb = File.expand_path("../../../../lib/sway/deploy/accessories.rb", __dir__.to_s)
      Dir.mktmpdir("sway-accessories-bare", deploy_tmp_dir) do |dir|
        bin_dir = File.join(dir, "bin")
        FileUtils.mkdir_p(bin_dir)
        fake_kamal = File.join(bin_dir, "kamal")
        File.write(fake_kamal, "#!/usr/bin/env sh\nexit 0\n")
        File.chmod(0o755, fake_kamal)

        config_path = File.join(dir, "deploy.yml")
        File.write(config_path, <<~YAML)
          accessories:
            only_one:
              image: example/only_one:latest
        YAML

        bare_script = <<~RUBY
          require "stringio"
          require_relative #{accessories_rb.inspect}
          abort "Rails unexpectedly defined" if defined?(Rails)
          status = Sway::Deploy::Accessories.run(
            out: StringIO.new,
            deploy_config_path: #{config_path.inspect}
          )
          abort "unexpected status: \#{status}" unless status == 0
        RUBY

        env = {"PATH" => "#{bin_dir}:#{ENV.fetch("PATH", "")}"}
        _stdout, stderr, status = Bundler.with_unbundled_env { Open3.capture3(env, RbConfig.ruby, "-e", bare_script) }
        expect(status.exitstatus).to eq(0), "bare ruby failed: #{stderr}"
      end
    end
  end
end
