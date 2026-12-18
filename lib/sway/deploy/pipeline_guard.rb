# frozen_string_literal: true

require "json"
require_relative "command"
require_relative "../../sway_deploy_config"

module Sway
  module Deploy
    # @lat: [[deploy-preflight#Active pipelines during a production redeploy]]
    class PipelineGuard
      PROBE = <<~'SH'
        set -eu
        container=$(docker ps --filter label=service=sway --filter label=role=web --filter status=running --format '{{.ID}}' | head -1)
        test -n "$container"
        docker exec -i "$container" bin/rails runner - <<'RUBY_PROBE'
        rows = LegislationPipelineRun.active_any.order(:id).pluck(:id, :status)
        puts "SWAY_PIPELINES=#{rows.to_json}"
        RUBY_PROBE
      SH

      def initialize(input: $stdin, out: $stderr)
        @input = input
        @out = out
      end

      def confirm
        runs = active_runs
        return unless runs
        return "none" if runs.empty?

        describe_runs(runs)
        unless @input.tty?
          @out.write("Deploy stopped. Run scripts/deploy.sh in a terminal to confirm.\n")
          return
        end

        @out.write("Deploying can interrupt pipeline work. Continue? [y/N] ")
        return unless @input.gets.to_s.strip.match?(/\Ay(es)?\z/i)

        runs.keys.join(",")
      end

      def recheck(approved)
        runs = active_runs
        return false unless runs
        return true if (runs.keys.map(&:to_s) - approved.split(",")).empty?

        describe_runs(runs)
        @out.write("A new pipeline started. Run scripts/deploy.sh again to review it.\n")
        false
      end

      private

      def describe_runs(runs)
        @out.write("Active production pipelines\n")
        runs.each { |id, status| @out.write("  ##{id} (#{status})\n") }
      end

      def active_runs
        argv = ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5"]
        key = SwayDeployConfig["SWAY_SSH_KEY"]
        argv.push("-i", File.expand_path(key), "-o", "IdentitiesOnly=yes") if key && !key.strip.empty?
        argv.push("#{SwayDeployConfig.fetch("SWAY_DEPLOY_USER")}@#{SwayDeployConfig.fetch("SWAY_HOST")}", "bash -se")
        result = Command.run(argv, timeout: 30, stdin: PROBE)
        return unavailable unless result.success?

        lines = result.output.lines.grep(/\ASWAY_PIPELINES=/)
        return unavailable unless lines.one?

        rows = JSON.parse(lines.fetch(0).delete_prefix("SWAY_PIPELINES="))
        return unavailable unless rows.is_a?(Array)

        runs = {} #: Hash[Integer, String]
        rows.each do |row|
          return unavailable unless row.is_a?(Array) && row.size == 2
          id, status = row
          return unavailable unless id.is_a?(Integer) && status.is_a?(String) && status.match?(/\A[a-z_0-9]+\z/)
          runs[id] = status
        end
        runs
      rescue JSON::ParserError, SystemCallError, ArgumentError
        unavailable
      end

      def unavailable
        @out.write("Deploy stopped. Could not check production pipelines over SSH. Check the running web container and SSH access.\n")
        nil
      end
    end
  end
end
