# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"
require "shellwords"
require "stringio"
require "tmpdir"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/image_builder"

RSpec.describe Sway::Deploy::ImageBuilder do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  describe "scripts/deploy/image_builder.rb" do
    it "skips creating the builder and exits 0 when docker buildx inspect succeeds" do
      write_fake("docker", <<~SH)
        case "$1 $2" in
          "buildx inspect")
            exit 0
            ;;
          *)
            exit 99
            ;;
        esac
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/image_builder.rb",
        settings: {"SWAY_REGISTRY" => "pi.local:5000"}
      )

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to eq("deploy.sh -> skip building local kamal docker container.\n")
      expect(result.stderr).to eq("")
      expect(calls_to("docker").map(&:args)).to eq([
        ["buildx", "inspect", "kamal-local-docker-container"]
      ])
    end

    it "writes the buildkitd config, creates the builder, and removes the temp file when buildx inspect fails" do
      Dir.mktmpdir("sway-image-builder-spec") do |dir|
        captured_config_path = File.join(dir, "captured-buildkitd.toml")
        recorded_arg_path = File.join(dir, "config-arg-path.txt")

        write_fake("docker", <<~SH)
          case "$1 $2" in
            "buildx inspect")
              echo "ERROR: no builder" >&2
              exit 1
              ;;
            "buildx create")
              config_file=""
              while [ "$#" -gt 0 ]; do
                if [ "$1" = "--config" ]; then
                  shift
                  config_file="$1"
                  break
                fi
                shift
              done
              printf '%s' "$config_file" > #{Shellwords.escape(recorded_arg_path)}
              cp "$config_file" #{Shellwords.escape(captured_config_path)}
              echo "bootstrapped builder"
              exit 0
              ;;
            *)
              exit 99
              ;;
          esac
        SH

        result = run_deploy_entry_point(
          "scripts/deploy/image_builder.rb",
          settings: {"SWAY_REGISTRY" => "pi.local:5000"}
        )

        expect(result.exit_status).to eq(0)
        expect(result.stdout).to eq(
          "deploy.sh -> building local kamal docker container.\n" \
          "bootstrapped builder\n"
        )
        expect(result.stderr).to eq("")

        config_path = File.read(recorded_arg_path)
        expect(config_path).not_to be_empty
        expect(File.exist?(config_path)).to be(false)
        expect(File.read(captured_config_path)).to eq(
          "[registry.\"pi.local:5000\"]\n" \
          "http = true\n" \
          "insecure = true\n"
        )

        expect(calls_to("docker").map(&:args)).to eq([
          ["buildx", "inspect", "kamal-local-docker-container"],
          [
            "buildx",
            "create",
            "--name",
            "kamal-local-docker-container",
            "--driver",
            "docker-container",
            "--config",
            config_path,
            "--bootstrap"
          ]
        ])
      end
    end

    it "exits non-zero and cleans up the temp file when docker buildx create fails" do
      Dir.mktmpdir("sway-image-builder-fail-spec") do |dir|
        recorded_arg_path = File.join(dir, "config-arg-path.txt")

        write_fake("docker", <<~SH)
          case "$1 $2" in
            "buildx inspect")
              exit 1
              ;;
            "buildx create")
              while [ "$#" -gt 0 ]; do
                if [ "$1" = "--config" ]; then
                  shift
                  printf '%s' "$1" > #{Shellwords.escape(recorded_arg_path)}
                  break
                fi
                shift
              done
              echo "create failed" >&2
              exit 17
              ;;
            *)
              exit 99
              ;;
          esac
        SH

        result = run_deploy_entry_point(
          "scripts/deploy/image_builder.rb",
          settings: {"SWAY_REGISTRY" => "pi.local:5000"}
        )

        expect(result.exit_status).to eq(17)
        expect(result.stdout).to eq(
          "deploy.sh -> building local kamal docker container.\n" \
          "create failed\n"
        )
        expect(result.stderr).to eq("")

        config_path = File.read(recorded_arg_path)
        expect(config_path).not_to be_empty
        expect(File.exist?(config_path)).to be(false)
      end
    end
  end

  describe ".run" do
    it "exposes the expected builder and timeout constants" do
      expect(described_class::BUILDER_NAME).to eq("kamal-local-docker-container")
      expect(described_class::INSPECT_TIMEOUT).to eq(30)
      expect(described_class::CREATE_TIMEOUT).to eq(300)
    end

    it "returns 1 when buildx create times out with nil exit_status" do
      inspect_failed = Sway::Deploy::Command::Result.new(exit_status: 1, timed_out: false, output: "")
      create_timed_out = Sway::Deploy::Command::Result.new(exit_status: nil, timed_out: true, output: "")

      allow(Sway::Deploy::Command).to receive(:run).and_return(inspect_failed, create_timed_out)

      out = StringIO.new
      status = described_class.run(out: out, registry: "pi.local:5000")

      expect(status).to eq(1)
      expect(out.string).to eq("deploy.sh -> building local kamal docker container.\n")
    end

    it "loads and runs under bare ruby without Rails" do
      image_builder_rb = File.expand_path("../../../../lib/sway/deploy/image_builder.rb", __dir__.to_s)
      write_fake("docker", <<~SH)
        case "$1 $2" in
          "buildx inspect")
            exit 0
            ;;
          *)
            exit 99
            ;;
        esac
      SH

      bare_script = <<~RUBY
        require "stringio"
        require_relative #{image_builder_rb.inspect}
        abort "Rails unexpectedly defined" if defined?(Rails)
        buf = StringIO.new
        status = Sway::Deploy::ImageBuilder.run(out: buf, registry: "pi.local:5000")
        expected = "deploy.sh -> skip building local kamal docker container.\\n"
        abort "unexpected: status=\#{status} buf=\#{buf.string.inspect}" unless status == 0 && buf.string == expected
      RUBY

      env = {"PATH" => "#{deploy_fake_bin_dir}:#{ENV.fetch("PATH", "")}"}
      _stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, "-e", bare_script)
      expect(status.exitstatus).to eq(0), "bare ruby failed: #{stderr}"
    end
  end
end
