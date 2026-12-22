# frozen_string_literal: true

require "aws-sdk-s3"
require "json"
require_relative "../../../../lib/sway_deploy_config"

module Legislation
  module Exchange
    module Transport
      BUCKET = "sway-bill-exchange"
      KEY = %r{\A(?:blobs/[a-f0-9]{64}|manifests/[a-f0-9]{64}\.json)\z}

      def self.writer(credentials_file:, ca_file:)
        Writer.new(client("writer", credentials_file, ca_file))
      end

      def self.reader(credentials_file:, ca_file:)
        Reader.new(client("reader", credentials_file, ca_file))
      end

      def self.client(role, path, ca)
        %w[SWAY_GCS_BUCKET_DB SWAY_GCS_BUCKET_ASSETS SWAY_GCS_BUCKET_LEGISLATION SWAY_LITESTREAM_BUCKET].each do |name|
          raise ArgumentError, "Exchange bucket must be separate" if SwayDeployConfig[name] == BUCKET
        end
        raise ArgumentError, "Missing trusted CA" unless File.file?(ca) && File.readable?(ca)

        identity = File.open(path, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |file|
          stat = file.stat
          unless stat.file? && stat.owned? && stat.nlink == 1 && (stat.mode & 0o777) == 0o600 && stat.size.between?(1, 4096)
            raise ArgumentError, "Unsafe exchange identity file"
          end
          JSON.parse(file.read(4097).to_s)
        end
        unless identity.is_a?(Hash) && identity.keys.sort == %w[access_key_id role secret_access_key] &&
            identity["role"] == role && identity.values.all? { |item| item.is_a?(String) && !item.strip.empty? }
          raise ArgumentError, "Invalid exchange identity"
        end

        Aws::S3::Client.new(
          endpoint: SwayDeployConfig.backup_s3_endpoint,
          region: SwayDeployConfig["SWAY_BACKUP_S3_REGION"] || "us-east-1",
          force_path_style: true, ssl_verify_peer: true, ssl_ca_bundle: ca,
          retry_mode: "standard", max_attempts: 1, http_open_timeout: 5, http_read_timeout: 30,
          access_key_id: identity.fetch("access_key_id"), secret_access_key: identity.fetch("secret_access_key")
        )
      rescue JSON::ParserError
        raise ArgumentError, "Malformed exchange identity", cause: nil
      end
      private_class_method :client

      class Writer
        def initialize(client)
          @client = client
        end

        def create(key, bytes)
          raise ArgumentError, "Invalid exchange key" unless KEY.match?(key)

          @client.put_object(bucket: BUCKET, key: "v1/#{key}", body: bytes, if_none_match: "*")
          :created
        rescue Aws::S3::Errors::ServiceError => error
          raise unless error.code == "PreconditionFailed"

          :exists
        end
      end

      class Reader
        def initialize(client)
          @client = client
        end

        def read(key, limit)
          raise ArgumentError, "Invalid exchange request" unless KEY.match?(key) && limit.positive?

          bytes = +"".b
          @client.get_object(bucket: BUCKET, key: "v1/#{key}") do |chunk|
            raise IOError, "Exchange object exceeds limit" if bytes.bytesize + chunk.bytesize > limit

            bytes << chunk
          end
          bytes
        end
      end
    end
  end
end
