# frozen_string_literal: true

require_relative "command"

module Sway
  module Deploy
    class BundleInstall
      DEFAULT_TIMEOUT = 900
      BANNER = "\n" \
        "#############################################################################\n" \
        "deploy.sh -> RAILS_ENV=production bundle install\n" \
        "#############################################################################\n\n"

      def self.run(out: $stdout, timeout: DEFAULT_TIMEOUT)
        new(out: out, timeout: timeout).run
      end

      def initialize(out:, timeout:)
        raise ArgumentError, "timeout must be a non-negative Numeric" unless valid_timeout?(timeout)

        @out = out
        @timeout = timeout
      end

      def run
        out = @out
        out.write(BANNER)
        out.flush if out.is_a?(IO)

        result = Command.run(
          ["bundle", "install"],
          timeout: @timeout,
          env: {"RAILS_ENV" => "production"},
          echo_to: out
        )
        return 0 if result.success?

        result.exit_status || 1
      end

      private_class_method :new

      private

      def valid_timeout?(value)
        return false unless value.is_a?(Numeric) && !value.is_a?(Complex) && value >= 0

        seconds = Float(value)
        !seconds.nil? && seconds.finite?
      end
    end
  end
end
