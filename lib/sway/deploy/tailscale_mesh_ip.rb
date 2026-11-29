# frozen_string_literal: true

require_relative "command"
require_relative "tailscale"
require_relative "../../sway_deploy_config"

module Sway
  module Deploy
    # @lat: [[deploy-configuration#What the deploy file decides#Why the monitoring accessories are capped and bound to private addresses]]
    class TailscaleMeshIp
      LOCAL_TIMEOUT = 2
      SSH_TIMEOUT = 5
      DEFAULT_DEPLOY_USER = "kamal"
      REMOTE_PROBE_COMMAND = "timeout 2 tailscale status --peers=false >/dev/null 2>&1 && timeout 2 tailscale ip -4 2>/dev/null"
      BANNER = <<~BANNER

        #############################################################################
        deploy.sh -> Probe for active Tailscale mesh IP
        #############################################################################

      BANNER

      class Result
        attr_reader :tailscale_ip, :exit_status

        def initialize(tailscale_ip:)
          @tailscale_ip = tailscale_ip
          @exit_status = 0
        end
      end

      def self.run(
        target: nil,
        macos_app_path: Tailscale::DEFAULT_MACOS_APP_PATH,
        local_timeout: LOCAL_TIMEOUT,
        ssh_timeout: SSH_TIMEOUT,
        err: $stderr
      )
        new(
          target: target,
          macos_app_path: macos_app_path,
          local_timeout: local_timeout,
          ssh_timeout: ssh_timeout,
          err: err
        ).run
      end

      def initialize(
        target: nil,
        macos_app_path: Tailscale::DEFAULT_MACOS_APP_PATH,
        local_timeout: LOCAL_TIMEOUT,
        ssh_timeout: SSH_TIMEOUT,
        err: $stderr
      )
        raise ArgumentError, "local_timeout must be a non-negative Numeric" unless valid_timeout?(local_timeout)
        raise ArgumentError, "ssh_timeout must be a non-negative Numeric" unless valid_timeout?(ssh_timeout)

        @target = target
        @macos_app_path = macos_app_path
        @local_timeout = local_timeout
        @ssh_timeout = ssh_timeout
        @err = err
      end

      def run
        @err.write(BANNER)

        configured_ip = SwayDeployConfig["SWAY_TAILSCALE_IP"]
        host = SwayDeployConfig["SWAY_HOST"]
        deploy_user = resolve_deploy_user
        ssh_key = SwayDeployConfig["SWAY_SSH_KEY"]

        if present?(configured_ip)
          @err.write("  using configured SWAY_TAILSCALE_IP: #{configured_ip}\n")
          return Result.new(tailscale_ip: configured_ip)
        end

        if present?(@target)
          @err.write("  skipped: practice run does not probe Tailscale.\n")
          return Result.new(tailscale_ip: nil)
        end

        if host&.match?(Tailscale::CGNAT_IPV4)
          @err.write("  SWAY_HOST is already a Tailscale address: #{host}\n")
          return Result.new(tailscale_ip: host)
        end

        @err.write("deploy.sh -> Probing for active Tailscale on #{host}...\n")
        remote_ts_ip = probe_remote_tailscale_ip(host: host, deploy_user: deploy_user, ssh_key: ssh_key)

        if remote_ts_ip
          @err.write("  detected active Tailscale IP: #{remote_ts_ip}\n")
          Result.new(tailscale_ip: remote_ts_ip)
        else
          @err.write("  Tailscale not active on both hosts; falling back to LAN-only SWAY_HOST (#{host}).\n")
          Result.new(tailscale_ip: nil)
        end
      end

      private

      def valid_timeout?(value)
        return false unless value.is_a?(Numeric) && !value.is_a?(Complex) && value >= 0

        seconds = Float(value)
        !seconds.nil? && seconds.finite?
      end

      def present?(value)
        !value.nil? && !value.strip.empty?
      end

      def resolve_deploy_user
        raw = SwayDeployConfig["SWAY_DEPLOY_USER"]
        return DEFAULT_DEPLOY_USER if raw.nil? || raw.strip.empty?

        raw
      end

      def probe_remote_tailscale_ip(host:, deploy_user:, ssh_key:)
        local_ts_ip = probe_local_tailscale_ip
        return nil unless local_ts_ip
        return nil if host.nil? || host.strip.empty?

        argv = build_ssh_argv(deploy_user: deploy_user, host: host, ssh_key: ssh_key)
        result = Command.run(argv, timeout: @ssh_timeout)
        return nil unless result.success?

        remote_ts_ip = result.output.scrub.lines(chomp: true).first.to_s.strip
        Tailscale::CGNAT_IPV4.match?(remote_ts_ip) ? remote_ts_ip : nil
      rescue Errno::ENOENT, Errno::EACCES
        nil
      end

      def probe_local_tailscale_ip
        cli = Tailscale.cli_path(macos_app_path: @macos_app_path)
        return nil unless Tailscale.active?(cli: cli, timeout: @local_timeout)
        return nil if cli.nil? || cli == ""

        result = Command.run([cli, "ip", "-4"], timeout: @local_timeout)
        return nil unless result.success?

        local_ts_ip = result.output.scrub.lines(chomp: true).first.to_s.strip
        Tailscale::CGNAT_IPV4.match?(local_ts_ip) ? local_ts_ip : nil
      rescue Errno::ENOENT, Errno::EACCES
        nil
      end

      def build_ssh_argv(deploy_user:, host:, ssh_key:)
        argv = ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=2"]
        if ssh_key && !ssh_key.strip.empty?
          argv.push("-i", File.expand_path(ssh_key), "-o", "IdentitiesOnly=yes")
        end
        argv.push("#{deploy_user}@#{host}", REMOTE_PROBE_COMMAND)
      end
    end
  end
end
