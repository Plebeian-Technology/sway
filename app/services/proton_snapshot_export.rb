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

  def initialize(stage:, recipient:, sync_root: nil, online: nil, remote_stage: false, expiry_verified: false, clock: -> { Time.now.utc })
    @stage = Pathname(stage).expand_path
    @remote_stage = remote_stage == true && sync_root.nil? && online.nil?
    @sync_root = Pathname(sync_root).expand_path if sync_root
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

      check_expiry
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
    raise Blocked unless @stage.realpath == @stage
    return if @remote_stage

    root = @sync_root || raise(Blocked)
    raise Blocked unless root.directory?

    sync = root.realpath
    raise Blocked if @stage.ascend.include?(sync) || sync.ascend.include?(@stage)
  end

  def check_expiry
    cutoff = @clock.call.to_i - MAX_AGE
    @stage.children.each do |entry|
      next unless entry.extname == ".cms" || entry.extname == ".json"

      slot = Integer(entry.basename(".*").to_s, 10)
      next if slot > cutoff

      raise Blocked if slot + INTERVAL <= cutoff

      manifest = @stage.join("#{slot}.json")
      raise Blocked unless manifest.lstat.file?

      created = read_receipt(manifest, slot).fetch("created_at")
      raise Blocked unless created.is_a?(Integer) && created.between?(slot, slot + INTERVAL - 1) && created > cutoff
    end
  rescue JSON::ParserError, KeyError, TypeError, ArgumentError, Errno::ENOENT
    raise Blocked
  end

  def check_window(slot)
    now = @clock.call
    raise Blocked unless @remote_stage || @online&.call == true
    raise Blocked unless now.to_i.between?(slot, slot + INTERVAL - 1)

    now
  end

  def identity_for(source)
    Digest::SHA256.hexdigest([source.to_s, Digest::SHA256.file(@recipient.to_s).hexdigest].join("\0"))
  end

  def create(source, slot, path, manifest, identity)
    created_at = check_window(slot)
    Tempfile.create(".sealed-", @stage.to_s) do |sealed|
      Tempfile.create(".snapshot-", @stage.to_s) do |plain|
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
      metadata = {slot: slot, identity: identity, created_at: created_at.to_i, expires_at: created_at.to_i + MAX_AGE, sha256: digest}
      metadata[:receipt_sha256] = Digest::SHA256.hexdigest(JSON.generate(metadata))
      raise Blocked if check_window(slot) < created_at

      check_expiry
      File.link(sealed.path, path)
      File.open(manifest, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |file|
        file.write(JSON.generate(metadata))
        file.fsync
      end
    end
    existing(path, manifest, slot, identity)
  end

  def read_receipt(manifest, slot)
    metadata = JSON.parse(manifest.read)
    raise Blocked unless metadata.is_a?(Hash) && metadata.fetch("slot") == slot
    checksum = metadata.delete("receipt_sha256")
    raise Blocked unless checksum == Digest::SHA256.hexdigest(JSON.generate(metadata))
    raise Blocked unless metadata.fetch("created_at").is_a?(Integer)

    raise Blocked unless metadata.fetch("expires_at") == metadata.fetch("created_at") + MAX_AGE

    metadata
  end

  def existing(path, manifest, slot, identity)
    [path, manifest].each do |entry|
      stat = entry.lstat
      raise Blocked unless stat.file? && stat.owned? && stat.nlink == 1 && (stat.mode & 0o7777) == 0o600
    end
    metadata = read_receipt(manifest, slot)
    raise Blocked unless metadata.fetch("identity") == identity

    digest = Digest::SHA256.file(path.to_s).hexdigest
    raise Blocked unless digest == metadata.fetch("sha256")

    created = Time.at(metadata.fetch("created_at")).utc

    now = check_window(slot)
    raise Blocked unless created.to_i >= slot && created <= now && now < created + MAX_AGE

    Receipt.new(path, created, created + MAX_AGE, digest)
  rescue JSON::ParserError, KeyError, TypeError, Errno::ENOENT
    raise Blocked
  end
end
