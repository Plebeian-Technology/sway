# frozen_string_literal: true

require_relative "../../sway_deploy_config"
require_relative "command"

module Sway
  module Deploy
    # @lat: [[deploy-preflight#What the preflight checks]]
    class ImageStoreProbe
      DEFAULT_TIMEOUT = 15
      REGISTRY_SETTING = "SWAY_REGISTRY"
      PROBE_TAG = "sway:preflight-probe-absent"
      REACHABLE_PATTERN = /(?:not found|manifest unknown|unauthorized|no basic auth)/
      MAX_FAILURE_LINES = 2
      MAX_LINE_LENGTH = 200
      SUCCESS_EXIT = 0
      FAILURE_EXIT = 1

      def self.run(out: $stdout, timeout: DEFAULT_TIMEOUT, registry: nil)
        new(out: out, timeout: timeout, registry: registry).run
      end

      def initialize(out:, timeout:, registry:)
        raise ArgumentError, "timeout must be a non-negative Numeric" unless valid_timeout?(timeout)

        resolved_registry = registry || SwayDeployConfig.fetch(REGISTRY_SETTING)
        raise ArgumentError, "registry must not be blank" if resolved_registry.strip.empty?

        @out = out
        @timeout = timeout
        @registry = resolved_registry
      end

      def run
        result = Command.run(
          ["docker", "pull", "--quiet", "#{@registry}/#{PROBE_TAG}"],
          timeout: @timeout
        )
        output = result.output.scrub

        if output.match?(REACHABLE_PATTERN)
          write_line("  ok    this machine's Docker reaches #{@registry}")
          return SUCCESS_EXIT
        end

        if result.timed_out?
          write_line(
            "  FAIL  this machine's Docker did not reach #{@registry} " \
            "within #{formatted_timeout}s; the build would fail at its upload"
          )
          return FAILURE_EXIT
        end

        report_failure(output)
      rescue Errno::ENOENT => e
        report_failure(e.message)
      end

      private_class_method :new

      private

      def valid_timeout?(value)
        return false unless value.is_a?(Numeric) && !value.is_a?(Complex) && value >= 0

        seconds = Float(value)
        !seconds.nil? && seconds.finite?
      end

      def report_failure(output)
        write_line("  FAIL  this machine's Docker cannot reach #{@registry}; the build would fail at its upload:")
        failure_lines(output).each do |line|
          truncated = line.slice(0, MAX_LINE_LENGTH) || ""
          write_line("          #{truncated}")
        end
        FAILURE_EXIT
      end

      def failure_lines(output)
        output.sub(/(?:\r?\n)+\z/, "").lines(chomp: true).last(MAX_FAILURE_LINES)
      end

      def formatted_timeout
        float_timeout = Float(@timeout)
        whole = float_timeout.to_i
        (float_timeout == whole) ? whole.to_s : float_timeout.to_s
      end

      def write_line(text)
        @out.write("#{text}\n")
      end
    end
  end
end
