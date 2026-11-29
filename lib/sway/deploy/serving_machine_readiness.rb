# frozen_string_literal: true

require "shellwords"
require_relative "command"
require_relative "../../sway_deploy_config"

module Sway
  module Deploy
    # @lat: [[deploy-preflight#What the preflight checks]]
    class ServingMachineReadiness
      DEFAULT_TIMEOUT = 30
      DEFAULT_VERIFY_PI_PATH = File.expand_path("../../../scripts/verify-pi.sh", __dir__.to_s)
      FAIL_LINE = /\A  FAIL  /
      NOTE_LINE = /\A  note  /
      FAIL_OR_NOTE_LINE = /\A  (?:FAIL|note)  /
      PRELUDE = <<~PRELUDE
        if [ ! -d "$SWAY_PI_STORAGE_DIR" ]; then
            echo "  FAIL  $SWAY_PI_STORAGE_DIR does not exist"
            exit 1
        fi
        SWAY_PI_MOUNT="$(findmnt -n -o TARGET --target "$SWAY_PI_STORAGE_DIR" 2>/dev/null)"
        if [ -z "$SWAY_PI_MOUNT" ] || [ "$SWAY_PI_MOUNT" = / ]; then
            echo "  FAIL  $SWAY_PI_STORAGE_DIR is not on a mounted disk, so the database would be written to the SD card"
            exit 1
        fi
        export SWAY_PI_MOUNT
        probe="$(timeout 15 docker pull --quiet "$SWAY_PI_REGISTRY/sway:preflight-probe-absent" 2>&1)"
        case "$probe" in
            *"not found"*|*"manifest unknown"*|*unauthorized*|*"no basic auth"*)
                echo "  ok    docker here reaches $SWAY_PI_REGISTRY" ;;
            *)
                echo "  FAIL  docker here cannot reach $SWAY_PI_REGISTRY, so the deploy could not pull: $(printf '%s' "$probe" | tail -n 1 | cut -c1-160)" ;;
        esac
      PRELUDE

      def self.run(
        target: nil,
        initial_deploy: false,
        timeout: DEFAULT_TIMEOUT,
        out: $stdout,
        verify_pi_path: DEFAULT_VERIFY_PI_PATH
      )
        new(
          target: target,
          initial_deploy: initial_deploy,
          timeout: timeout,
          out: out,
          verify_pi_path: verify_pi_path
        ).run
      end

      def initialize(
        target: nil,
        initial_deploy: false,
        timeout: DEFAULT_TIMEOUT,
        out: $stdout,
        verify_pi_path: DEFAULT_VERIFY_PI_PATH
      )
        raise ArgumentError, "timeout must be a non-negative Numeric" unless timeout.is_a?(Numeric) && timeout >= 0

        @target = target
        @initial_deploy = initial_deploy
        @timeout = timeout
        @out = out
        @verify_pi_path = verify_pi_path
      end

      def run
        # @lat: [[deploy-preflight#Why some checks are skipped]]
        if skip?
          @out.write("  skip  scripts/verify-pi.sh: it runs only for a production redeploy\n")
          return 0
        end

        deploy_user = SwayDeployConfig.fetch("SWAY_DEPLOY_USER")
        storage_dir = SwayDeployConfig.fetch("SWAY_STORAGE_DIR")
        registry = SwayDeployConfig.fetch("SWAY_REGISTRY")
        host = SwayDeployConfig.fetch("SWAY_HOST")
        ssh_key = SwayDeployConfig["SWAY_SSH_KEY"]

        argv = build_ssh_argv(
          deploy_user: deploy_user,
          storage_dir: storage_dir,
          registry: registry,
          host: host,
          ssh_key: ssh_key
        )
        payload = PRELUDE.b + File.binread(@verify_pi_path)
        result = Command.run(argv, timeout: @timeout, stdin: payload)
        report(result, deploy_user: deploy_user, host: host)
      end

      private

      def skip?
        target = @target
        @initial_deploy || (!target.nil? && !target.strip.empty?)
      end

      def build_ssh_argv(deploy_user:, storage_dir:, registry:, host:, ssh_key:)
        argv = ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5"]
        if ssh_key && !ssh_key.strip.empty?
          argv.push("-i", File.expand_path(ssh_key), "-o", "IdentitiesOnly=yes")
        end
        remote_command = [
          "SWAY_PI_STORAGE_DIR=#{Shellwords.escape(storage_dir)}",
          "SWAY_PI_REGISTRY=#{Shellwords.escape(registry)}",
          "SWAY_PI_DEPLOY_USER=#{Shellwords.escape(deploy_user)}",
          "bash -s"
        ].join(" ")
        argv.push("#{deploy_user}@#{host}", remote_command)
      end

      def report(result, deploy_user:, host:)
        lines = utf8_lines(result.output)

        if result.timed_out?
          @out.write("  FAIL  #{host} did not finish scripts/verify-pi.sh within #{timeout_label}s\n")
          1
        elsif result.exit_status == 0 && lines.none? { |line| line.match?(FAIL_LINE) }
          @out.write("  ok    #{host} passed scripts/verify-pi.sh and reaches the image store\n")
          lines.each do |line|
            @out.write("  #{line}\n") if line.match?(NOTE_LINE)
          end
          0
        elsif result.exit_status == 255
          @out.write("  FAIL  could not SSH to #{deploy_user}@#{host}:\n")
          lines.last(2).each do |line|
            @out.write("          #{line}\n")
          end
          @out.write(
            "          check SWAY_SSH_KEY, and accept the host key on a first connection: ssh #{deploy_user}@#{host} true\n"
          )
          1
        else
          @out.write("  FAIL  #{host} is not ready (scripts/verify-pi.sh):\n")
          lines.each do |line|
            @out.write("  #{line}\n") if line.match?(FAIL_OR_NOTE_LINE)
          end
          1
        end
      end

      def utf8_lines(output)
        text = output.dup.force_encoding(Encoding::UTF_8)
        normalized = text.valid_encoding? ? text : text.scrub
        normalized.lines(chomp: true)
      end

      def timeout_label
        whole = @timeout.to_int
        (@timeout == whole) ? whole.to_s : @timeout.to_s
      end
    end
  end
end
