# frozen_string_literal: true

require "erb"
require "yaml"
require_relative "command"
require_relative "../../sway_deploy_config"

module Sway
  module Deploy
    class Accessories
      DEFAULT_TIMEOUT = 300
      DEFAULT_DEPLOY_CONFIG_PATH = File.expand_path("../../../config/deploy.yml", __dir__.to_s)

      def self.run(
        initial_deploy: false,
        out: $stdout,
        timeout: DEFAULT_TIMEOUT,
        deploy_config_path: DEFAULT_DEPLOY_CONFIG_PATH
      )
        new(
          initial_deploy: initial_deploy,
          out: out,
          timeout: timeout,
          deploy_config_path: deploy_config_path
        ).run
      end

      def initialize(
        initial_deploy: false,
        out: $stdout,
        timeout: DEFAULT_TIMEOUT,
        deploy_config_path: DEFAULT_DEPLOY_CONFIG_PATH
      )
        raise ArgumentError, "timeout must be a non-negative Numeric" unless valid_timeout?(timeout)

        @initial_deploy = initial_deploy
        @out = out
        @timeout = timeout
        @deploy_config_path = deploy_config_path
      end

      def run
        # @lat: [[litestream-credential#Why the accessory is restarted after each deploy]]
        action = @initial_deploy ? "boot" : "reboot"

        accessory_names.each do |name|
          result = Command.run(
            ["kamal", "accessory", action, name, "--verbose"],
            timeout: @timeout,
            echo_to: @out
          )
          next if result.success?

          status = result.exit_status
          return (status.nil? || status == 0) ? 1 : status
        end

        0
      end

      private

      def accessory_names
        erb = ERB.new(File.read(@deploy_config_path))
        erb.filename = @deploy_config_path
        parsed = YAML.safe_load(erb.result, aliases: true)
        raise ArgumentError, "deploy config #{@deploy_config_path} must be a YAML mapping" unless parsed.is_a?(Hash)

        accessories = parsed.fetch("accessories")
        raise ArgumentError, "deploy config #{@deploy_config_path} must define accessories" unless accessories.is_a?(Hash)

        accessories.keys.map(&:to_s)
      end

      def valid_timeout?(value)
        return false unless value.is_a?(Numeric) && !value.is_a?(Complex) && value >= 0

        seconds = Float(value)
        !seconds.nil? && seconds.finite?
      end
    end
  end
end
