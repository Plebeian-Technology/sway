# frozen_string_literal: true

# @lat: [[database-backup-service-design#Why matching anchors its regex on the timestamp]]
class DatabaseBackupService
  include SwayBackupStorage

  undef_method :delete_file, :download_file

  # @lat: [[database-backup-service-design#Why BUCKET_NAME is not written down here]]
  BUCKET_NAME = SwayDeployConfig.fetch("SWAY_GCS_BUCKET_DB")
  RETENTION_DAYS = 14

  # @lat: [[database-backup-service-design#The size-regression refusal guard]]
  MINIMUM_SIZE_RATIO = 0.5

  # @lat: [[database-backup-service-design#Why pruning only happens after a successful upload]]
  class Retention
    include SwayBackupStorage

    private :delete_file, :list_files
    undef_method :upload_file, :download_file

    def initialize(db_name:, client:)
      @db_name = db_name
      @client = client
    end

    def call
      copies = DatabaseBackupService.matching(list_files(bucket_name: BUCKET_NAME, prefix: "db/#{Rails.env}/"), @db_name)
      now = Time.now.utc
      cutoff = now - RETENTION_DAYS.days
      return unless copies.any? { |file| file.created_at&.between?(cutoff, now) && file.size.positive? }

      copies.each do |file|
        created = file.created_at
        delete_file(bucket_name: BUCKET_NAME, file_name: file.name) if created && created < cutoff
      end
    end

    private

    def backup_client(bucket_name)
      raise ArgumentError unless bucket_name == BUCKET_NAME && bucket_name != SwayGoogleCloudStorage::BUCKETS.fetch(:ASSETS)

      @client
    end
  end

  def self.matching(files, db_name)
    raise ArgumentError unless /\A[a-zA-Z0-9_-]+\z/.match?(db_name)

    prefix = Regexp.escape("db/#{Rails.env}/#{db_name}_")
    pattern = /\A#{prefix}\d{4}-\d{2}-\d{2}_\d{2}-\d{2}-\d{2}_\w+\.sqlite3\z/
    files.select { |file| pattern.match?(file.name) }
  end

  def self.snapshot(source_path, dest_path)
    stat = File.lstat(dest_path)
    raise ArgumentError unless stat.file? && stat.owned? && stat.nlink == 1 && stat.zero? && (stat.mode & 0o7777) == 0o600

    SQLite3::Database.new(source_path.to_s, readonly: true) do |source|
      SQLite3::Database.new(dest_path.to_s) do |copy|
        backup = SQLite3::Backup.new(copy, "main", source, "main")
        begin
          result = backup.step(-1)
          raise IOError, "Incomplete SQLite snapshot" unless SQLite3::Constants::ErrorCode::DONE.eql?(result)
        ensure
          backup.finish
        end
        raise IOError, "Snapshot requires sidecars" unless copy.get_first_value("PRAGMA journal_mode=DELETE") == "delete"
        raise IOError, "Invalid SQLite snapshot" unless copy.get_first_value("PRAGMA integrity_check") == "ok"
      end
    end
  end

  def initialize(db_name:)
    raise ArgumentError unless /\A[a-zA-Z0-9_-]+\z/.match?(db_name)

    @db_name = db_name
  end

  def call
    return :skipped unless File.exist?(local_db_path)

    # @lat: [[database-backup-service-design#Why pruning only happens after a successful upload]]
    return :refused unless backup_and_upload

    :ok
  end

  private

  attr_reader :db_name

  def local_db_path
    Rails.root.join("storage", "#{db_name}.sqlite3").to_s
  end

  # @lat: [[database-backup-service-design#Why pruning only happens after a successful upload]]
  def backup_and_upload
    backup_file_name = "#{db_name}_#{Time.current.strftime("%Y-%m-%d_%H-%M-%S_%Z")}.sqlite3"
    Tempfile.create("snapshot-", Rails.root.join("tmp").to_s) do |target|
      target.close
      local_backup_path = target.path
      self.class.snapshot(local_db_path, local_backup_path)

      unless File.exist?(local_backup_path) && !File.zero?(local_backup_path)
        SwayLogging.error("database_backup.empty_or_missing", db_name: db_name)
        return false
      end

      new_size = File.size(local_backup_path)
      previous_size = most_recent_backup_size

      if size_regression?(new_size, previous_size)
        report_refusal(new_size: new_size, previous_size: previous_size)
        return false
      end

      upload_file(
        bucket_name: BUCKET_NAME,
        bucket_file_path: "db/#{Rails.env}/#{backup_file_name}",
        local_file_path: local_backup_path
      )
      true
    end
  end

  # @lat: [[database-backup-service-design#The size-regression refusal guard]]
  def size_regression?(new_size, previous_size)
    return false if previous_size.nil? || previous_size.zero?

    new_size < previous_size * MINIMUM_SIZE_RATIO
  end

  def most_recent_backup_size
    self.class.matching(existing_backups, db_name).max_by { |file| file.created_at || Time.zone.at(0) }&.size
  end

  def report_refusal(new_size:, previous_size:)
    SwayLogging.error(
      "database_backup.refused_size_regression",
      db_name: db_name,
      new_size: new_size,
      previous_size: previous_size,
      minimum_ratio: MINIMUM_SIZE_RATIO
    )

    # @lat: [[database-backup-service-design#Why a refusal reports to Sentry directly]]
    return unless Rails.env.production?

    Sentry.capture_message(
      "Database backup refused for #{db_name}: #{new_size} bytes vs #{previous_size} previously",
      level: :error
    )
  end

  def existing_backups
    list_files(bucket_name: BUCKET_NAME, prefix: "db/#{Rails.env}/")
  end
end
