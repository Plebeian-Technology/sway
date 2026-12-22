# frozen_string_literal: true

require "tmpdir"
require_relative "command"

module Sway
  module Deploy
    # @lat: [[use-your-own-secret-store]]
    class SecretsUnlock
      DEFAULT_TIMEOUT = 300
      DEFAULT_SECRETS_HELPER_PATH = File.expand_path("../../../scripts/lib/secrets.sh", __dir__.to_s)
      UNLOCK_SCRIPT = <<~BASH
        set -eu
        exec 3>"$2"
        exec 1>&2
        source "$1"
        if [ -n "${3:-}" ]; then
          sway_secrets_unlock "$3"
        else
          sway_secrets_unlock
        fi
        printf '%s' "${BW_SESSION:-}" >&3
      BASH

      class Result
        attr_reader :exit_status, :session

        def initialize(exit_status:, session:)
          @exit_status = exit_status
          @session = session
        end

        def success?
          @exit_status == 0
        end

        def env_exports
          session = @session
          session ? {"BW_SESSION" => session} : {}
        end
      end

      def self.run(
        timeout: DEFAULT_TIMEOUT,
        secrets_helper_path: DEFAULT_SECRETS_HELPER_PATH,
        env: {},
        sync: true
      )
        new(
          timeout: timeout,
          secrets_helper_path: secrets_helper_path,
          env: env,
          sync: sync
        ).run
      end

      def initialize(timeout:, secrets_helper_path:, env:, sync:)
        raise ArgumentError, "timeout must be a non-negative Numeric" unless valid_timeout?(timeout)

        @timeout = timeout
        @secrets_helper_path = secrets_helper_path
        @env = env
        @sync = sync
      end

      def run
        Dir.mktmpdir("sway-secrets-unlock") do |dir|
          session_file = File.join(dir, "session")
          File.new(session_file, File::CREAT | File::EXCL | File::WRONLY, 0o600).close

          argv = ["bash", "-c", UNLOCK_SCRIPT, "bash", @secrets_helper_path, session_file]
          argv << "--sync" if @sync

          command_result = Command.run(argv, timeout: @timeout, terminal: true, env: @env)
          build_result(command_result, session_file)
        end
      end

      private_class_method :new

      private

      def valid_timeout?(value)
        return false unless value.is_a?(Numeric) && !value.is_a?(Complex) && value >= 0

        seconds = Float(value)
        !seconds.nil? && seconds.finite?
      end

      def build_result(command_result, session_file)
        exit_status = resolved_exit_status(command_result)
        session = if command_result.success? && exit_status == 0
          raw_session = File.read(session_file)
          raw_session.empty? ? nil : raw_session
        end

        Result.new(exit_status: exit_status, session: session)
      end

      def resolved_exit_status(command_result)
        raw_status = command_result.exit_status
        return 1 if command_result.timed_out? && (raw_status.nil? || raw_status == 0)
        return raw_status unless raw_status.nil?

        1
      end
    end
  end
end
