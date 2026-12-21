# frozen_string_literal: true

require "digest"
require "timeout"

module Litestream
  # @lat: [[replication-lag-check-internals-design#ReplicaPosition: reading the replica's position without downloading it]]
  class ReplicaPosition
    include SwayBackupStorage

    undef_method :delete_file, :upload_file, :download_file
    private :list_files

    # @lat: [[replication-lag-check-internals-design#ReplicaPosition: reading the replica's position without downloading it#Why SEGMENT_NAME_PATTERN is anchored on the tail]]
    SEGMENT_NAME_PATTERN = %r{\A(.+)/ltx/\d+/([0-9a-fA-F]{1,16})-([0-9a-fA-F]{1,16})\.ltx\z}

    def generation
      Digest::SHA256.hexdigest(["s3", SwayDeployConfig.backup_s3_endpoint, bucket_name, path].join("\0"))
    end

    # @lat: [[replication-lag-check-internals-design#ReplicaPosition: reading the replica's position without downloading it#Why a bug in call's own parsing is left uncaught]]
    def call
      bucket_name = self.bucket_name
      path = self.path

      names = begin
        Timeout.timeout(10) { object_names(bucket_name: bucket_name, path: path) }
      rescue => e
        return ReplicaReading.new(status: :unreadable, position: nil, bucket_name: bucket_name, path: path, error: e)
      end

      positions = names.filter_map { |name| parse_position(name, path) }

      if positions.empty?
        ReplicaReading.new(status: :empty, position: nil, bucket_name: bucket_name, path: path, error: nil)
      else
        ReplicaReading.new(status: :ok, position: positions.max, bucket_name: bucket_name, path: path, error: nil)
      end
    end

    private

    # @lat: [[replication-lag-check-internals-design#ReplicaPosition: reading the replica's position without downloading it#Why path and bucket_name are read per call, not class-body constants]]
    def path
      SwayDeployConfig.fetch("SWAY_LITESTREAM_PATH")
    end

    def bucket_name
      SwayDeployConfig.fetch("SWAY_GCS_BUCKET_DB")
    end

    # @lat: [[replication-lag-check-internals-design#ReplicaPosition: reading the replica's position without downloading it#Why object_names has no rescue of its own]]
    def object_names(bucket_name:, path:)
      list_files(bucket_name: bucket_name, prefix: "#{path}/ltx/", monitor: true).map(&:name)
    end

    # @lat: [[replication-lag-check-internals-design#ReplicaPosition: reading the replica's position without downloading it#Why parse_position returns nil instead of raising]]
    def parse_position(name, path)
      match = name.match(SEGMENT_NAME_PATTERN)
      return nil unless match && match[1] == path

      minimum = match[2].to_i(16)
      maximum = match[3].to_i(16)
      maximum if maximum.between?([minimum, 1].max, (1 << 63) - 1)
    end
  end
end
