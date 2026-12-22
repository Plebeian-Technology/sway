# frozen_string_literal: true

require "digest"
require "json"
require "open3"
require "securerandom"
require "sqlite3"
require "tmpdir"

# @lat: [[litestream-restore#The standby copy]]
module StandbyRestoreProof
  IMAGE = "litestream/litestream@sha256:f45ca298a567bef6edd23d43429b5f80721473a9a9719e467f11d7888999403e"
  COUNTS = {"users" => 3, "user_votes" => 5, "bills" => 2}.freeze

  def self.docker(root, *args)
    client = root.join("client").to_s
    Open3.popen2({"PATH" => ENV.fetch("PATH")}, "docker", "--host=unix:///var/run/docker.sock",
      "--config", client, *args, unsetenv_others: true, err: File::NULL) do |input, output, waiter|
      input.close
      unless waiter.join(60)
        Process.kill("KILL", waiter.pid) if waiter.alive?
        raise "Docker command timed out. Inspect the fixture container ID before retrying."
      end
      raise "Local Docker operation failed" unless waiter.value.success?

      output.read(1024).to_s.strip
    end
  end

  def self.run(root, operation, *args)
    destination = (operation == "restore") ? "restore" : "writer"
    access = (operation == "restore") ? ",readonly" : ""
    docker(root, "run", "--cidfile", root.join("client", "#{operation}.cid").to_s, "--pull=never", "--network=none", "--read-only", "--cap-drop=ALL",
      "--security-opt=no-new-privileges", "--user", "#{Process.uid}:#{Process.gid}",
      "--mount", "type=bind,src=#{root.join(destination)},dst=/data",
      "--mount", "type=bind,src=#{root.join("replica")},dst=/replica#{access}",
      IMAGE, operation, *args, "file:///replica")
  end

  def self.seed(path, marker)
    SQLite3::Database.new(path.to_s) do |db|
      db.execute("PRAGMA journal_mode=WAL")
      db.transaction do
        COUNTS.each do |table, count|
          db.execute("CREATE TABLE #{table}(id INTEGER PRIMARY KEY)")
          count.times { db.execute("INSERT INTO #{table} DEFAULT VALUES") }
        end
        db.execute("CREATE TABLE proof(marker TEXT NOT NULL)")
        db.execute("INSERT INTO proof VALUES (?)", [marker])
      end
      raise "Checkpoint" unless db.get_first_value("PRAGMA wal_checkpoint(TRUNCATE)") == 0
    end
  end

  def self.verify(path, marker)
    raise "Invalid database" unless path.realpath == path && path.file? && path.stat.nlink == 1
    raise "Unexpected sidecar" if Dir.glob("#{path}-*").any?

    url = "file:#{path}?immutable=1&mode=ro"
    flags = SQLite3::Constants::Open::READONLY | SQLite3::Constants::Open::URI
    SQLite3::Database.new(url, flags: flags) do |db|
      raise "Integrity" unless db.execute("PRAGMA integrity_check") == [["ok"]]
      raise "Marker" unless db.execute("SELECT marker FROM proof") == [[marker]]

      COUNTS.each do |table, count|
        raise "Count" unless db.get_first_value("SELECT COUNT(*) FROM #{table}") == count
      end
    end
  end

  def self.digest(path)
    raise "Invalid input" unless path.realpath == path && path.file? && path.stat.nlink == 1

    Digest::SHA256.file(path).hexdigest
  end

  def self.inventory(root)
    paths = root.join("replica").glob("**/*", File::FNM_DOTMATCH)
    raise "Replica symlink" if paths.any?(&:symlink?)
    raise "Missing segments" unless paths.any? { |path| path.extname == ".ltx" && path.file? && path.size.positive? }

    paths.select(&:file?).to_h { |path| [path.relative_path_from(root).to_s, digest(path)] }
  end

  def self.call
    File.umask(0o077)
    root = Pathname(Dir.mktmpdir("standby-proof-", "/tmp")).realpath
    raise "Unsafe directory" unless root.owned? && (root.stat.mode & 0o7777) == 0o700
    puts "Fixture #{root}"
    %w[client writer replica restore].each { |name| root.join(name).mkdir }
    platform = docker(root, "image", "inspect", "--format", "{{.Os}}/{{.Architecture}}", IMAGE)
    raise "Expected Linux ARM64" unless platform == "linux/arm64"

    marker = SecureRandom.hex(24)
    source = root.join("source.db")
    seed(source, marker)
    verify(source, marker)
    before = digest(source)
    IO.copy_stream(source, root.join("writer/source.db"))
    run(root, "replicate", "-once", "-force-snapshot", "/data/source.db")
    writer = digest(root.join("writer/source.db"))
    segments = inventory(root)
    manifest = root.join("manifest.json")
    manifest.write(JSON.generate(marker: marker, counts: COUNTS, source: before, writer: writer, segments: segments, image: IMAGE))
    manifest.chmod(0o400)
    trusted = digest(manifest)
    puts "Manifest SHA256 #{trusted}"
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    run(root, "restore", "-o", "/data/restored.db")
    restored = root.join("restore/restored.db")
    verify(restored, marker)
    raise "Writer snapshot mismatch" unless digest(restored) == writer
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    raise "Inputs changed" unless digest(source) == before && digest(manifest) == trusted && inventory(root) == segments

    puts "Source SHA256 #{before}"
    puts "Writer SHA256 #{writer}"
    puts "Recovered SHA256 #{digest(restored)}"
    puts "PASS integrity, committed marker, #{COUNTS}, unchanged source, manifest and replica, restore and verification #{elapsed.round(3)}s"
  end
end

if $PROGRAM_NAME == __FILE__
  abort "No arguments accepted" unless ARGV.empty?
  StandbyRestoreProof.call
end
