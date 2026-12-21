# frozen_string_literal: true

require "base64"
require "tempfile"
require "json"
require "openssl"
require_relative "sway_google_cloud_storage"

# @lat: [[backup-storage#Private backup objects]]
module SwayBackupStorage
  extend ActiveSupport::Concern

  ListedFile = SwayGoogleCloudStorage::ListedFile

  MONITOR_PAGE_LIMIT = 4

  DIRECTORY = "/etc/sway"
  ROLE_PREFIXES = {"snapshot" => "snap_", "legislation" => "leg_", "monitor" => "mon_"}.freeze

  # @lat: [[backup-storage#Role files]]
  def self.client(bucket_name: nil, monitor: false)
    endpoint = SwayDeployConfig.litestream_s3_endpoint
    raise ArgumentError, "S3 replica inactive" unless endpoint

    target = SwayDeployConfig.litestream_target_id
    raise ArgumentError, "Backup target mismatch" unless target == SwayDeployConfig.fetch("SWAY_LITESTREAM_TARGET_ID")

    role = monitor ? "monitor" : bucket_role(bucket_name)
    ca = trusted_ca
    identity = read_identity(role, target)
    require "aws-sdk-s3" unless defined?(Aws::S3::Client)
    Aws::S3::Client.new(
      endpoint: endpoint,
      region: SwayDeployConfig["SWAY_BACKUP_S3_REGION"].presence || "us-east-1",
      force_path_style: true,
      ssl_verify_peer: true,
      ssl_ca_bundle: ca,
      http_open_timeout: 5,
      http_read_timeout: monitor ? 5 : 60,
      retry_mode: "standard",
      max_attempts: monitor ? 1 : 3,
      access_key_id: identity.fetch("access-key-id"),
      secret_access_key: identity.fetch("secret-access-key")
    )
  end

  def self.bucket_role(bucket_name)
    db = SwayDeployConfig.fetch("SWAY_GCS_BUCKET_DB")
    legislation = SwayDeployConfig.fetch("SWAY_GCS_BUCKET_LEGISLATION")
    raise ArgumentError, "Ambiguous backup bucket" if db == legislation || bucket_name == SwayGoogleCloudStorage::BUCKETS.fetch(:ASSETS)
    return "snapshot" if bucket_name == db
    return "legislation" if bucket_name == legislation

    raise ArgumentError, "Unknown backup bucket"
  end

  def self.trusted_ca
    path = File.join(DIRECTORY, "replica-ca.pem")
    stat = File.lstat(path)
    raise ArgumentError unless stat.file? && (stat.mode & 0o022).zero?
    raise ArgumentError unless stat.owned? || stat.uid.zero?

    OpenSSL::X509::Store.new.add_file(path)
    path
  rescue
    raise ArgumentError, "Backup CA refused", cause: nil
  end

  def self.read_identity(role, target)
    prefix = ROLE_PREFIXES.fetch(role)
    File.open(File.join(DIRECTORY, "#{role}.json"), File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |file|
      stat = file.stat
      raise ArgumentError unless stat.file? && stat.owned? && stat.nlink == 1 && [0o400, 0o600].include?(stat.mode & 0o7777)
      raise ArgumentError if stat.size > 4096

      data = JSON.parse(file.read(4097).to_s, allow_duplicate_key: false)
      raise ArgumentError unless data.is_a?(Hash) && data.size == 4 && data["role"] == role && data["target"] == target
      raise ArgumentError unless /\A#{prefix}[A-Za-z0-9_-]{8,16}\z/.match?(data.fetch("access-key-id"))
      raise ArgumentError unless %r{\A[A-Za-z0-9+/=_-]{32,128}\z}.match?(data.fetch("secret-access-key"))

      data
    end
  rescue
    raise ArgumentError, "Backup identity refused", cause: nil
  end
  private_class_method :bucket_role, :trusted_ca, :read_identity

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

    SwayBackupStorage.client(bucket_name: bucket_name)
  end

  def object_md5(etag)
    return unless etag

    hex = etag.delete_prefix('"').delete_suffix('"')
    return unless etag == hex || etag == %("#{hex}")
    return unless hex.match?(/\A[0-9a-f]{32}\z/i)

    Base64.strict_encode64([hex].pack("H*"))
  end
end
