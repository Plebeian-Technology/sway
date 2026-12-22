# frozen_string_literal: true

require "erb"
require "json"
require "yaml"
require_relative "../../sway_deploy_config"

module Sway
  module Deploy
    # @lat: [[deploy-configuration#Private Litestream replica selection]]
    module LitestreamWriter
      def self.package(directory)
        raise ArgumentError unless File.identical?(Dir.pwd, SwayDeployConfig.root)

        target = SwayDeployConfig.litestream_target_id
        directory = File.absolute_path(directory)
        stat = File.lstat(directory)
        raise ArgumentError unless stat.directory? && stat.owned? && (stat.mode & 0o7777) == 0o700

        template = File.join(SwayDeployConfig.root, "config/litestream/litestream.yml.erb")
        config = YAML.safe_load(ERB.new(File.read(template)).result)
        expected = {
          "type" => "s3", "endpoint" => SwayDeployConfig.litestream_s3_endpoint,
          "region" => "us-east-1", "force-path-style" => true, "sync-interval" => "30s",
          "bucket" => SwayDeployConfig.fetch("SWAY_GCS_BUCKET_DB"), "path" => SwayDeployConfig.fetch("SWAY_LITESTREAM_PATH"),
          "access-key-id" => "${SWAY_LITESTREAM_WRITER_ACCESS_KEY_ID}", "secret-access-key" => "${SWAY_LITESTREAM_WRITER_SECRET_ACCESS_KEY}"
        }
        raise ArgumentError unless config == {"dbs" => [{"path" => "/data/production.sqlite3", "replica" => expected}]}

        replica = read_identity(File.join(directory, "writer.json"), target)
        config.fetch("dbs").first.fetch("replica").merge!(replica)
        content = YAML.dump(config)
        path = File.join(directory, "litestream-#{target}.yml")
        File.open(path, File::WRONLY | File::CREAT | File::EXCL, 0o400) do |file|
          file.write(content)
          file.fsync
        end
        path
      rescue
        raise ArgumentError, "Writer package refused", cause: nil
      end

      def self.read_identity(path, target)
        File.open(path, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |file|
          stat = file.stat
          raise ArgumentError unless stat.file? && stat.owned? && stat.nlink == 1 && (stat.mode & 0o7777) == 0o600

          data = JSON.parse(file.read(4097).to_s)
          raise ArgumentError if stat.size > 4096 || !data.is_a?(Hash) || data.size != 4
          raise ArgumentError unless data.delete("target") == target && data.delete("role") == "litestream-writer"
          raise ArgumentError unless /\Alsw_[A-Za-z0-9_-]{8,16}\z/.match?(data.fetch("access-key-id"))
          raise ArgumentError unless %r{\A[A-Za-z0-9+/=_-]{32,128}\z}.match?(data.fetch("secret-access-key"))

          data
        end
      end
      private_class_method :read_identity
    end
  end
end
