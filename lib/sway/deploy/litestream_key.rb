# frozen_string_literal: true

require_relative "../../sway_deploy_config"
require_relative "command"

module Sway
  module Deploy
    # @lat: [[litestream-credential#Why the destination is read out of the deploy configuration]]
    class LitestreamKey
      DEFAULT_TIMEOUT = 300
      DEFAULT_SCRIPT_PATH = File.expand_path("../../../scripts/provision-litestream-key.sh", __dir__.to_s)
      BANNER = "\n" \
        "#############################################################################\n" \
        "deploy.sh -> Provision Litestream GCS keyfile on the replication host\n" \
        "#############################################################################\n" \
        "\n"

      def self.run(
        target: nil,
        out: $stdout,
        timeout: DEFAULT_TIMEOUT,
        script_path: DEFAULT_SCRIPT_PATH,
        env: {}
      )
        new(
          target: target,
          out: out,
          timeout: timeout,
          script_path: script_path,
          env: env
        ).run
      end

      def initialize(
        target: nil,
        out: $stdout,
        timeout: DEFAULT_TIMEOUT,
        script_path: DEFAULT_SCRIPT_PATH,
        env: {}
      )
        raise ArgumentError, "timeout must be a non-negative Numeric" unless valid_timeout?(timeout)

        @target = target
        @out = out
        @timeout = timeout
        @script_path = script_path
        @env = env
      end

      def run
        @out.write(BANNER)

        if skip?
          @out.write("  skipped: practice run does not run Litestream.\n")
          return 0
        end

        if SwayDeployConfig.litestream_s3_endpoint
          @out.write("  skipped: private replica uses a separate writer file.\n")
          return 0
        end

        result = Command.run([@script_path], timeout: @timeout, env: @env, echo_to: @out)
        return 0 if result.success?

        status = result.exit_status
        return 1 if status.nil? || status == 0

        status
      end

      private

      def skip?
        target = @target
        !target.nil? && !target.strip.empty?
      end

      def valid_timeout?(value)
        return false unless value.is_a?(Numeric) && !value.is_a?(Complex) && value >= 0

        seconds = Float(value)
        !seconds.nil? && seconds.finite?
      end
    end
  end
end
