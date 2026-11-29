# frozen_string_literal: true

require_relative "command"

module Sway
  module Deploy
    # @lat: [[system-shape#Deployment#First-deploy seeding runs inside the web container]]
    class FirstDeploySeed
      DEFAULT_TIMEOUT = 1800
      COMMANDS = [
        ["kamal", "app", "exec", "--reuse", "--roles", "web", "bin/rails db:seed:bills"].freeze,
        ["kamal", "app", "exec", "--reuse", "--roles", "web", "bin/rails sway:scores:recompute_all"].freeze
      ].freeze

      def self.run(out: $stdout, timeout: DEFAULT_TIMEOUT)
        new(out: out, timeout: timeout).run
      end

      def initialize(out:, timeout:)
        raise ArgumentError, "timeout must be a non-negative Numeric" unless valid_timeout?(timeout)

        @out = out
        @timeout = timeout
      end

      def run
        COMMANDS.each do |argv|
          result = Command.run(argv, timeout: @timeout, echo_to: @out)
          return result.exit_status || 1 unless result.success?
        end

        0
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
