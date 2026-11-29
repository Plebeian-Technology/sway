# frozen_string_literal: true

require_relative "command"
require_relative "../../sway_deploy_config"

module Sway
  module Deploy
    class FileUpload
      DEFAULT_TIMEOUT = 900

      def self.run(
        skip: false,
        out: $stdout,
        timeout: DEFAULT_TIMEOUT,
        repo_root: Dir.pwd
      )
        new(
          skip: skip,
          out: out,
          timeout: timeout,
          repo_root: repo_root
        ).run
      end

      def initialize(
        skip: false,
        out: $stdout,
        timeout: DEFAULT_TIMEOUT,
        repo_root: Dir.pwd
      )
        raise ArgumentError, "timeout must be a non-negative Numeric" unless valid_timeout?(timeout)

        @skip = skip
        @out = out
        @timeout = timeout
        @repo_root = repo_root
      end

      def run
        return 0 if @skip

        bucket = SwayDeployConfig.fetch("SWAY_GCS_BUCKET_ASSETS")
        root = File.expand_path(@repo_root)

        uploads(bucket, root).each do |source, destination, label|
          status = copy_to_gcs(banner: banner(label), source: source, destination: destination)
          return status if status != 0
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

      def uploads(bucket, root)
        [
          [
            File.join(root, "storage", "geojson"),
            "gs://#{bucket}/",
            "Copy geojson files to google cloud gs://#{bucket}/"
          ],
          [
            File.join(root, "db", "seeds", "data"),
            "gs://#{bucket}/seeds/",
            "Copy seed file data to google cloud gs://#{bucket}/seeds/"
          ]
        ]
      end

      def banner(label)
        "\n" \
          "#############################################################################\n" \
          "deploy.sh -> #{label}\n" \
          "#############################################################################\n" \
          "\n"
      end

      def copy_to_gcs(banner:, source:, destination:)
        @out.write(banner)
        result = Command.run(
          ["gcloud", "storage", "cp", "--recursive", source, destination],
          timeout: @timeout,
          echo_to: @out
        )
        return 0 if result.success?

        status = result.exit_status
        (status && status != 0) ? status : 1
      rescue Errno::ENOENT => e
        warn(e.message)
        1
      end
    end
  end
end
