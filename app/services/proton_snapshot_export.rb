# frozen_string_literal: true

require "digest"
require "json"
require "tempfile"

# @lat: [[proton-snapshot-export#Twice-daily snapshot staging]]
class ProtonSnapshotExport
  SCHEDULE = "0 0,12 * * *"
  INTERVAL = 12 * 3600
  MAX_AGE = 336 * 3600
  Receipt = Data.define(:path, :created_at, :expires_at, :sha256)

  class Blocked < StandardError; end

  def initialize(stage:, sync_root:, recipient:, online:, expiry_verified: false, clock: -> { Time.now.utc })
    @stage = Pathname(stage).expand_path
    @sync_root = Pathname(sync_root).expand_path
    @recipient = Pathname(recipient).expand_path
    @online = online
    @expiry_verified = expiry_verified
    @clock = clock
  end

  def call(source:, scheduled_at:)
    return :disabled unless @expiry_verified == true

    slot = scheduled_at.to_i
    raise Blocked unless scheduled_at.to_r == slot && (slot % INTERVAL).zero?

    check_window(slot)
    check_directory
    File.open(@stage, File::RDONLY) do |dir|
      raise Blocked unless dir.flock(File::LOCK_EX | File::LOCK_NB)

      source = Pathname(source).realpath
      identity = identity_for(source)
      path = @stage.join("#{slot}.cms")
      manifest = @stage.join("#{slot}.json")
      return existing(path, manifest, slot, identity) if manifest.exist? || manifest.symlink?
      raise Blocked if path.exist? || path.symlink?

      create(source, slot, path, manifest, identity)
    end
  end

  private

  def check_directory
    stat = @stage.lstat
    raise Blocked unless stat.directory? && stat.owned? && (stat.mode & 0o7777) == 0o700
    raise Blocked unless @stage.realpath == @stage && @sync_root.directory?

    sync = @sync_root.realpath
    raise Blocked if @stage.ascend.include?(sync) || sync.ascend.include?(@stage)
  end

  def check_window(slot)
    now = @clock.call
    raise Blocked unless @online.call == true && now.to_i.between?(slot, slot + INTERVAL - 1)

    now
  end

  def identity_for(source)
    Digest::SHA256.hexdigest([source.to_s, Digest::SHA256.file(@recipient).hexdigest].join("\0"))
  end

  def create(source, slot, path, manifest, identity)
    created_at = check_window(slot)
    Tempfile.create(".sealed-", @stage) do |sealed|
      Tempfile.create(".snapshot-", @stage) do |plain|
        plain.close
        DatabaseBackupService.snapshot(source.to_s, plain.path)
        check_window(slot)
        _, _, status = Sway::Subprocess.capture3(
          "openssl", "cms", "-encrypt", "-binary", "-stream", "-aes-256-gcm", "-outform", "DER",
          "-in", plain.path, "-out", sealed.path, @recipient.to_s
        )
        raise Blocked unless status.success? && sealed.size.positive?
      end
      sealed.fsync
      digest = Digest::SHA256.file(sealed.path).hexdigest
      raise Blocked unless identity_for(source) == identity
      metadata = {slot: slot, identity: identity, created_at: created_at.to_i, sha256: digest}
      metadata[:receipt_sha256] = Digest::SHA256.hexdigest(JSON.generate(metadata))
      raise Blocked if check_window(slot) < created_at

      File.link(sealed.path, path)
      File.open(manifest, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |file|
        file.write(JSON.generate(metadata))
        file.fsync
      end
    end
    existing(path, manifest, slot, identity)
  end

  def existing(path, manifest, slot, identity)
    [path, manifest].each do |entry|
      stat = entry.lstat
      raise Blocked unless stat.file? && stat.owned? && stat.nlink == 1 && (stat.mode & 0o7777) == 0o600
    end
    metadata = JSON.parse(manifest.read)
    raise Blocked unless metadata.is_a?(Hash) && metadata.fetch("slot") == slot && metadata.fetch("identity") == identity
    checksum = metadata.delete("receipt_sha256")
    raise Blocked unless checksum == Digest::SHA256.hexdigest(JSON.generate(metadata))
    raise Blocked unless metadata.fetch("created_at").is_a?(Integer)

    digest = Digest::SHA256.file(path).hexdigest
    raise Blocked unless digest == metadata.fetch("sha256")

    created = Time.at(metadata.fetch("created_at")).utc
    now = check_window(slot)
    raise Blocked unless created.to_i >= slot && created <= now && now < created + MAX_AGE

    Receipt.new(path, created, created + MAX_AGE, digest)
  rescue JSON::ParserError, KeyError, TypeError, Errno::ENOENT
    raise Blocked
  end
end
