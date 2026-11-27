# frozen_string_literal: true

require_relative "command"

module Sway
  module Deploy
    # @lat: [[deploy-rehearsal#Why production uses redeploy and a practice run uses deploy]]
    class KamalDeploy
      DEFAULT_TIMEOUT = 3600
      NO_BUILD_NOTICE = "  --no-build: starting the image already built for this commit.\n"
      EHOSTUNREACH_MARKER = "ERROR (Errno::EHOSTUNREACH)"
      EHOSTUNREACH_MESSAGE = <<~MESSAGE

        ==============================================================================
        DEPLOY FAILED: No route to host (EHOSTUNREACH)
        Your macOS routing table or firewall extension may have stale connections.

        To flush stale VPN connections, run your VPN's down/up commands, for example:
          sudo tailscale down && sudo tailscale up

        Alternatively, fully quit your VPN client and toggle Wi-Fi off and on, or
        restart your computer, then try again.
        ==============================================================================

      MESSAGE
      DEFAULT_ENV = {
        "BUILDKIT_PROGRESS" => "plain",
        "SSHKIT_COLOR" => "1"
      }.freeze

      def self.run(
        target: nil,
        initial_deploy: false,
        no_build: false,
        out: $stdout,
        err: $stderr,
        timeout: DEFAULT_TIMEOUT,
        env: {}
      )
        new(
          target: target,
          initial_deploy: initial_deploy,
          no_build: no_build,
          out: out,
          err: err,
          timeout: timeout,
          env: env
        ).run
      end

      def initialize(
        target: nil,
        initial_deploy: false,
        no_build: false,
        out: $stdout,
        err: $stderr,
        timeout: DEFAULT_TIMEOUT,
        env: {}
      )
        raise ArgumentError, "timeout must be a non-negative Numeric" unless timeout.is_a?(Numeric) && timeout >= 0

        @target = target
        @initial_deploy = initial_deploy
        @no_build = no_build
        @out = out
        @err = err
        @timeout = timeout
        @env = env
      end

      def run
        result = Command.run(
          build_argv,
          timeout: @timeout,
          env: build_child_env,
          echo_to: @out
        )
        write_ehostunreach_guidance(result)
        result
      end

      private

      # @lat: [[troubleshoot-deploys#No route to host (EHOSTUNREACH)]]
      def write_ehostunreach_guidance(result)
        return if result.success?
        return unless result.output.include?(EHOSTUNREACH_MARKER)

        @out.write(EHOSTUNREACH_MESSAGE)
      end

      def build_argv
        target = @target
        argv = if target.is_a?(String) && target != ""
          ["kamal", "deploy", "-d", target]
        elsif @initial_deploy
          ["kamal", "deploy"]
        else
          ["kamal", "redeploy"]
        end

        if @no_build
          @out.write(NO_BUILD_NOTICE)
          argv << "-P"
        end

        argv << "--verbose"
        argv
      end

      def build_child_env
        child_env = {} #: Hash[String, String?]
        DEFAULT_ENV.each do |key, default_value|
          existing = @env.key?(key) ? @env[key] : ENV[key]
          child_env[key] = default_value if existing.to_s == ""
        end
        child_env.merge!(@env) unless @env.empty?
        child_env
      end
    end
  end
end
