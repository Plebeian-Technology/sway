# frozen_string_literal: true

require "rbconfig"
require_relative "command"
require_relative "../../sway_deploy_config"

module Sway
  module Deploy
    # @lat: [[deploy-preflight#What the preflight checks]]
    class NameLookupNote
      DEFAULT_TIMEOUT = 4
      DEFAULT_SLOW_THRESHOLD = 2.0
      TROUBLESHOOT_DOC = "lat.md/how-to/troubleshoot-deploys.md"
      LOOKUP_SCRIPT = "Addrinfo.getaddrinfo(ARGV[0], nil, nil, :STREAM)"

      def self.run(
        registry: nil,
        timeout: DEFAULT_TIMEOUT,
        slow_threshold: DEFAULT_SLOW_THRESHOLD,
        out: $stdout,
        resolver_cmd: nil,
        resolver: nil,
        clock: nil,
        ruby_executable: RbConfig.ruby
      )
        new(
          registry: registry,
          timeout: timeout,
          slow_threshold: slow_threshold,
          out: out,
          resolver_cmd: resolver_cmd,
          resolver: resolver,
          clock: clock,
          ruby_executable: ruby_executable
        ).run
      end

      def initialize(
        registry:,
        timeout:,
        slow_threshold:,
        out:,
        resolver_cmd:,
        resolver:,
        clock:,
        ruby_executable:
      )
        raise ArgumentError, "timeout must be a non-negative Numeric" unless timeout.is_a?(Numeric) && timeout >= 0
        raise ArgumentError, "slow_threshold must be a non-negative Numeric" unless slow_threshold.is_a?(Numeric) && slow_threshold >= 0

        @registry = registry
        @timeout = timeout
        @slow_threshold = slow_threshold
        @out = out
        @resolver_cmd = resolver_cmd
        @resolver = resolver
        @clock = clock
        @ruby_executable = ruby_executable
      end

      def run
        registry = @registry
        resolved_registry = registry.nil? ? SwayDeployConfig.fetch("SWAY_REGISTRY") : registry
        host = resolved_registry.split(":", 2).first.to_s
        started_at = monotonic_now
        succeeded = resolve(host)
        elapsed = monotonic_now - started_at

        write_status(host, succeeded: succeeded, elapsed: elapsed)
        if host.end_with?(".local") && (!succeeded || elapsed > @slow_threshold)
          @out.write("        a .local name goes to multicast DNS; see #{TROUBLESHOOT_DOC}\n")
        end

        0
      end

      private_class_method :new

      private

      def resolve(host)
        resolver = @resolver
        if resolver
          outcome = resolver.call(host, timeout: @timeout)
          outcome.is_a?(Command::Result) ? outcome.success? : !!outcome
        else
          cmd = @resolver_cmd
          argv =
            if cmd
              [cmd, host]
            else
              [@ruby_executable, "-rsocket", "-e", LOOKUP_SCRIPT, host]
            end
          Command.run(argv, timeout: @timeout).success?
        end
      end

      def write_status(host, succeeded:, elapsed:)
        if !succeeded
          @out.write(
            "  note  looking up #{host} failed or took more than #{formatted_timeout}s; Docker can give up before it answers\n"
          )
        elsif elapsed > @slow_threshold
          @out.write(
            format("  note  looking up %s took %.1fs; Docker can give up before it answers\n", host, elapsed)
          )
        else
          @out.write("  ok    #{host} resolves\n")
        end
      end

      def formatted_timeout
        whole = @timeout.to_int
        (@timeout == whole) ? whole.to_s : @timeout.to_s
      end

      def monotonic_now
        clock = @clock
        clock ? clock.call.to_f : Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end
  end
end
