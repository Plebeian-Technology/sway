# frozen_string_literal: true

require "digest"
require "json"
require "open3"
require "sqlite3"

# @lat: [[litestream-restore#Local rehearsal evidence]]
module RehearsalManifest
  MARKER = "backup-rehearsal-committed-v1"
  FILES = %w[
    storage/fixture.sqlite3 source/bills/text/fixture.md snapshot.sqlite3 artifact.md proton/snapshot.cms
    expectations.json private/recovery.pem private/recipient.pem stage/1893499200.json stage/1893499200.cms
  ].freeze

  def self.inspect_fixture(root)
    raise "unsafe run" unless root.to_s.match?(%r{\A/private/tmp/sway-rehearsal-[a-f0-9]{24}\z}) && root.realpath == root
    raise "unsafe directory" unless root.directory? && root.owned? && (root.stat.mode & 0o7777) == 0o700

    files = FILES.to_h do |name|
      path = root.join(name)
      raise "unsafe file" unless path.realpath == path && path.file? && path.owned? && path.stat.nlink == 1 && path.size.positive?

      [name, {bytes: path.size, sha256: Digest::SHA256.file(path).hexdigest}]
    end
    JSON.generate(run: root.basename.to_s, marker: MARKER, files: files)
  end

  def self.validate_content(root)
    %w[-wal -shm -journal].each do |suffix|
      sidecar = root.join("snapshot.sqlite3#{suffix}")
      raise "unexpected sidecar" if sidecar.exist? || sidecar.symlink?
    end
    raise "artifact mismatch" unless root.join("artifact.md").binread == "# Synthetic legislation\n#{MARKER}\n"
    key = root.join("private/recovery.pem")
    raise "unsafe fixture key" unless (key.stat.mode & 0o7777) == 0o600

    plaintext, _, status = Open3.capture3("openssl", "cms", "-decrypt", "-binary", "-inform", "DER",
      "-in", root.join("proton/snapshot.cms").to_s, "-recip", root.join("private/recipient.pem").to_s,
      "-inkey", "/dev/stdin", stdin_data: key.binread, binmode: true)
    raise "fake Proton mismatch" unless status.success? && Digest::SHA256.hexdigest(plaintext) == Digest::SHA256.file(root.join("snapshot.sqlite3")).hexdigest

    SQLite3::Database.new(root.join("snapshot.sqlite3").to_s, readonly: true) do |copy|
      raise "integrity" unless copy.get_first_value("PRAGMA integrity_check") == "ok"
      raise "unexpected rows" unless copy.execute("SELECT value FROM sample") == [[MARKER]]
    end
  end

  def self.call(action, directory, trusted = nil)
    root = Pathname(directory)
    bytes = inspect_fixture(root)
    path = root.join("manifest.json")
    digest = Digest::SHA256.hexdigest(bytes)
    case action
    when "seal"
      validate_content(root)
      File.open(path, File::WRONLY | File::CREAT | File::EXCL, 0o600) { |io| io.write(bytes) }
      puts "Trusted manifest SHA-256 #{digest}"
    when "verify"
      raise "digest mismatch" unless digest == trusted
      raise "manifest mismatch" unless path.realpath == path && path.file? && path.stat.nlink == 1 && path.binread == bytes

      validate_content(root)
      puts "PASS manifest, integrity and committed marker"
    else
      raise "invalid action"
    end
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    RehearsalManifest.call(*ARGV)
  rescue
    abort "STOP manifest verification failed. Preserve the run."
  end
end
