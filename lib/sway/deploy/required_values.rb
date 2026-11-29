# frozen_string_literal: true

require_relative "../../sway_deploy_config"

module Sway
  module Deploy
    # @lat: [[deploy-config-lookup-order#Lookup order]]
    class RequiredValues
      REQUIRED_SETTINGS = ["SWAY_REGISTRY", "SWAY_GCS_BUCKET_ASSETS"].freeze
      CREDENTIALS_RELATIVE_PATH = "config/credentials.yml.enc"

      def self.run(root: Dir.pwd, err: $stderr)
        new(root: root, err: err).run
      end

      def initialize(root:, err:)
        @root = root
        @err = err
      end

      def run
        begin
          SwayDeployConfig.require_values!(*REQUIRED_SETTINGS)
        rescue SwayDeployConfig::MissingValue => e
          message = e.message
          @err.write(message.end_with?("\n") ? message : "#{message}\n")
          return 1
        end

        unless File.file?(File.join(@root, CREDENTIALS_RELATIVE_PATH))
          @err.write("deploy.sh: missing #{CREDENTIALS_RELATIVE_PATH} (required by production boot)\n")
          return 1
        end

        0
      end

      private_class_method :new
    end
  end
end
