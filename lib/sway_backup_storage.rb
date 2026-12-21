# frozen_string_literal: true

require "base64"
require "tempfile"
require_relative "sway_google_cloud_storage"
require_relative "../app/lib/env_secret"

# @lat: [[backup-storage#Private backup objects]]
module SwayBackupStorage
  extend ActiveSupport::Concern

  ListedFile = SwayGoogleCloudStorage::ListedFile

  MONITOR_PAGE_LIMIT = 4

  def self.client(monitor: false)
    if monitor
      endpoint = SwayDeployConfig.litestream_s3_endpoint
      raise ArgumentError, "S3 replica inactive" unless endpoint

      access_key = EnvSecret.fetch!("SWAY_MONITOR_S3_ACCESS_KEY_ID")
      secret_key = EnvSecret.fetch!("SWAY_MONITOR_S3_SECRET_ACCESS_KEY")
    else
      endpoint = SwayDeployConfig.backup_s3_endpoint
      access_key = EnvSecret.fetch!("SWAY_BACKUP_S3_ACCESS_KEY_ID")
      secret_key = EnvSecret.fetch!("SWAY_BACKUP_S3_SECRET_ACCESS_KEY")
    end
    require "aws-sdk-s3" unless defined?(Aws::S3::Client)
    Aws::S3::Client.new(
      endpoint: endpoint,
      region: SwayDeployConfig["SWAY_BACKUP_S3_REGION"].presence || "us-east-1",
      force_path_style: true,
      ssl_verify_peer: true,
      retry_mode: "standard",
      max_attempts: monitor ? 1 : 3,
      access_key_id: access_key,
      secret_access_key: secret_key
    )
  end

  def upload_file(bucket_name:, bucket_file_path:, local_file_path:, cache_control: nil)
    return if bucket_name.blank? || bucket_file_path.blank? || local_file_path.blank?

    client = backup_client(bucket_name)
    File.open(local_file_path, "rb") do |file|
      client.put_object(bucket: bucket_name, key: bucket_file_path, body: file, **{cache_control: cache_control}.compact)
    end
  end

  def download_file(bucket_name:, bucket_file_path:, local_file_path:)
    return if bucket_name.blank? || bucket_file_path.blank? || local_file_path.blank?

    client = backup_client(bucket_name)
    path = Pathname(local_file_path)
    path.dirname.mkpath
    Tempfile.create(".download-", path.dirname, binmode: true) do |file|
      client.get_object(bucket: bucket_name, key: bucket_file_path, response_target: file)
      file.close
      File.rename(file.path, path)
    end
    path
  end

  def list_files(bucket_name:, prefix:, monitor: false)
    return [] if bucket_name.blank? || prefix.blank?

    client = monitor ? monitor_client(bucket_name) : backup_client(bucket_name)
    files = [] #: Array[SwayGoogleCloudStorage::ListedFile]
    seen = Set.new
    token = nil
    loop do
      page = client.list_objects_v2(bucket: bucket_name, prefix: prefix, **{continuation_token: token}.compact)
      page.contents.each do |object|
        files << ListedFile.new(name: object.key, size: object.size, created_at: object.last_modified, md5: object_md5(object.etag))
      end
      break unless page.is_truncated

      raise IOError, "Replica listing exceeded page budget" if monitor && seen.size >= MONITOR_PAGE_LIMIT - 1

      token = page.next_continuation_token
      raise IOError, "Invalid backup listing continuation" if token.blank? || !seen.add?(token)
    end
    files
  end

  def delete_file(bucket_name:, file_name:)
    return if bucket_name.blank? || file_name.blank? || file_name.start_with?("https://", "http://")

    backup_client(bucket_name).delete_object(bucket: bucket_name, key: file_name)
  end

  private

  def monitor_client(bucket_name)
    raise ArgumentError unless bucket_name == SwayDeployConfig.fetch("SWAY_GCS_BUCKET_DB")
    raise ArgumentError, "Public assets use separate storage" if bucket_name == SwayGoogleCloudStorage::BUCKETS.fetch(:ASSETS)

    SwayBackupStorage.client(monitor: true)
  end

  def backup_client(bucket_name)
    raise ArgumentError, "Public assets use separate storage" if bucket_name == SwayGoogleCloudStorage::BUCKETS.fetch(:ASSETS)

    SwayBackupStorage.client
  end

  def object_md5(etag)
    return unless etag

    hex = etag.delete_prefix('"').delete_suffix('"')
    return unless etag == hex || etag == %("#{hex}")
    return unless hex.match?(/\A[0-9a-f]{32}\z/i)

    Base64.strict_encode64([hex].pack("H*"))
  end
end
