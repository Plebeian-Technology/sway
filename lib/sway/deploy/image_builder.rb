# frozen_string_literal: true

require "tempfile"
require_relative "../../sway_deploy_config"
require_relative "command"

module Sway
  module Deploy
    # @lat: [[deploy-configuration#Why the local image builder is created once with an insecure registry]]
    class ImageBuilder
      BUILDER_NAME = "kamal-local-docker-container"
      INSPECT_TIMEOUT = 30
      CREATE_TIMEOUT = 300

      def self.run(
        out: $stdout,
        inspect_timeout: INSPECT_TIMEOUT,
        create_timeout: CREATE_TIMEOUT,
        registry: nil
      )
        new(
          out: out,
          inspect_timeout: inspect_timeout,
          create_timeout: create_timeout,
          registry: registry
        ).run
      end

      def initialize(out:, inspect_timeout:, create_timeout:, registry:)
        @out = out
        @inspect_timeout = inspect_timeout
        @create_timeout = create_timeout
        @registry = registry
      end

      def run
        inspect_result = Command.run(
          ["docker", "buildx", "inspect", BUILDER_NAME],
          timeout: @inspect_timeout
        )
        if inspect_result.success?
          @out.write("deploy.sh -> skip building local kamal docker container.\n")
          return 0
        end

        create_builder(@registry || SwayDeployConfig.fetch("SWAY_REGISTRY"))
      end

      private_class_method :new

      private

      def create_builder(reg)
        Tempfile.create(["kamal-buildkitd-", ".toml"]) do |file|
          file.write(buildkitd_toml(reg))
          file.close

          @out.write("deploy.sh -> building local kamal docker container.\n")
          create_result = Command.run(
            [
              "docker",
              "buildx",
              "create",
              "--name",
              BUILDER_NAME,
              "--driver",
              "docker-container",
              "--config",
              file.path,
              "--bootstrap"
            ],
            timeout: @create_timeout,
            echo_to: @out
          )
          create_result.success? ? 0 : (create_result.exit_status || 1)
        end
      end

      def buildkitd_toml(reg)
        <<~TOML
          [registry."#{reg}"]
          http = true
          insecure = true
        TOML
      end
    end
  end
end
