# frozen_string_literal: true

require_relative "command"
require_relative "../../sway_deploy_config"

module Sway
  module Deploy
    # @lat: [[troubleshoot-deploys#Tailscale is not active]]
    class Tailscale
      CGNAT_HOST_PREFIX = /\A100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\./
      CGNAT_IPV4 = /\A100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9]{1,3}\.[0-9]{1,3}\z/
      DEFAULT_MACOS_APP_PATH = "/Applications/Tailscale.app/Contents/MacOS/Tailscale"
      DEFAULT_TIMEOUT = 3

      def self.uses_tailscale?(host: SwayDeployConfig["SWAY_HOST"], tailscale_ip: SwayDeployConfig["SWAY_TAILSCALE_IP"])
        new.uses_tailscale?(host: host, tailscale_ip: tailscale_ip)
      end

      def self.cli_path(macos_app_path: DEFAULT_MACOS_APP_PATH, path: ENV["PATH"])
        new.cli_path(macos_app_path: macos_app_path, path: path)
      end

      def self.active?(cli: cli_path, timeout: DEFAULT_TIMEOUT)
        new.active?(cli: cli, timeout: timeout)
      end

      def self.warn_if_inactive(err: $stderr, macos_app_path: DEFAULT_MACOS_APP_PATH, timeout: DEFAULT_TIMEOUT)
        new.warn_if_inactive(err: err, macos_app_path: macos_app_path, timeout: timeout)
      end

      def uses_tailscale?(host: SwayDeployConfig["SWAY_HOST"], tailscale_ip: SwayDeployConfig["SWAY_TAILSCALE_IP"])
        return true if tailscale_ip && !tailscale_ip.strip.empty?
        return true if host&.match?(CGNAT_HOST_PREFIX)

        false
      end

      def cli_path(macos_app_path: DEFAULT_MACOS_APP_PATH, path: ENV["PATH"])
        (path || "").split(File::PATH_SEPARATOR).each do |dir|
          next if dir.empty?

          candidate = File.join(dir, "tailscale")
          return candidate if executable_file?(candidate)
        end

        return macos_app_path if macos_app_path && macos_app_path != "" && executable_file?(macos_app_path)

        nil
      end

      def active?(cli: cli_path, timeout: DEFAULT_TIMEOUT)
        return false if cli.nil? || cli == ""

        Command.run([cli, "status", "--peers=false"], timeout: timeout).success?
      rescue Errno::ENOENT, Errno::EACCES
        false
      end

      def warn_if_inactive(err: $stderr, macos_app_path: DEFAULT_MACOS_APP_PATH, timeout: DEFAULT_TIMEOUT)
        host = SwayDeployConfig["SWAY_HOST"]
        tailscale_ip = SwayDeployConfig["SWAY_TAILSCALE_IP"]
        return 0 unless uses_tailscale?(host: host, tailscale_ip: tailscale_ip)

        cli = cli_path(macos_app_path: macos_app_path)
        problem =
          if cli.nil?
            "Tailscale is not installed on this machine."
          elsif !active?(cli: cli, timeout: timeout)
            "Tailscale is not active on this machine."
          end

        return 0 unless problem

        err.write(format_warning(problem, host))
        0
      end

      private

      def executable_file?(path)
        File.executable?(path) && !File.directory?(path)
      end

      def format_warning(problem, host)
        display_host = (host.nil? || host == "") ? "the serving machine" : host
        body = <<~WARNING
          ==============================================================================
          WARNING: #{problem}
          deploy/config/sway.env reaches #{display_host} over Tailscale,
          so SSH, and an image store reached the same way, will fail.
          Start Tailscale (open the app, or run 'tailscale up') and run this again.
          ==============================================================================
        WARNING
        "\n#{body}\n"
      end
    end
  end
end
