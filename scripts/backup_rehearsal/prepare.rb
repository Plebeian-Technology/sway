# frozen_string_literal: true

abort "STOP expected one empty private directory" unless ARGV.size == 1
File.umask(0o077)
ROOT = Pathname(ARGV.first)
abort "STOP unsafe directory" unless ROOT.absolute? && ROOT.realpath == ROOT && ROOT.directory? && ROOT.owned? && (ROOT.stat.mode & 0o7777) == 0o700 && ROOT.children.empty?
ENV.replace("HOME" => ROOT.to_s, "PATH" => ENV.fetch("PATH"), "RAILS_ENV" => "test",
  "SWAY_DEPLOY_CONFIG_FILE" => File.expand_path("../../deploy/config/sway.test.env", __dir__))

require "active_support"
require "active_support/core_ext"
require "openssl"
require "sqlite3"
require "logger"
require_relative "../../lib/sway_backup_storage"
require_relative "../../lib/sway/subprocess"
require_relative "../../app/services/database_backup_service"
require_relative "../../app/services/proton_snapshot_export"
require_relative "../../app/services/legislation/artifact_bucket"
require_relative "../../app/services/legislation/artifact_backup_report"
require_relative "../../app/services/legislation/artifact_backup_service"

Time.zone = "UTC"

require_relative "fixture_runtime"
Rails.root = ROOT
Legislation::ArtifactFloor.bills_text_floor = 1

module Legislation
  module Paths
    ArtifactBackupService::ROOTS.each do |name, method|
      define_singleton_method(method) { ROOT.join("source", name) }
    end
  end
end

SwayLogging.singleton_class.prepend(FixtureLogging)

class FixtureClient
  Page = Data.define(:contents, :is_truncated)
  Entry = Data.define(:key, :size, :last_modified, :etag)
  attr_accessor :fault
  attr_reader :attempts

  def initialize
    @attempts = 0
  end

  def list_objects_v2(bucket:, prefix:)
    return Page.new([], false) unless fault == :regression

    Page.new([Entry.new("db/test/fixture_2030-01-01_12-00-00_UTC.sqlite3", 100_000_000, Time.current, nil)], false)
  end

  def put_object(bucket:, key:, body:)
    @attempts += 1
    raise Errno::ENOSPC if fault == :disk_pressure
    raise Errno::ECONNREFUSED if fault == :connection
    raise "Unexpected upload" if fault

    case key
    when %r{\Adb/test/fixture_.*\.sqlite3\z}
      destination = ROOT.join("snapshot.sqlite3")
    when "legislation/test/bills/text/fixture.md"
      destination = ROOT.join("artifact.md")
    else
      raise "Unexpected object"
    end
    File.open(destination, "wbx") { |file| IO.copy_stream(body, file) }
  end
end

CLIENT = FixtureClient.new
SwayBackupStorage.define_singleton_method(:client) { |**| CLIENT }

MARKER = "backup-rehearsal-committed-v1"
ARTIFACT = "# Synthetic legislation\n#{MARKER}\n"
%w[storage tmp private stage proton].each { |name| ROOT.join(name).mkdir }
Legislation::Paths.bills_text.mkpath
Legislation::Paths.bills_text.join("fixture.md").write(ARTIFACT)

def artifacts
  Legislation::ArtifactBackupService.new(retry_delay: 0).call
end

CLIENT.fault = :connection
failure = artifacts
raise "Retry budget" unless CLIENT.attempts == 3 && failure.failed.size == 1 && failure.uploaded_count.zero?

CLIENT.fault = nil
report = artifacts
raise "Artifact mismatch" unless report.ok? && report.uploaded_count == 1 && report.failed.empty? && ROOT.join("artifact.md").read == ARTIFACT

def certificate
  key = OpenSSL::PKey::RSA.new(2048)
  cert = OpenSSL::X509::Certificate.new
  cert.version = 2
  cert.serial = 1
  cert.subject = cert.issuer = OpenSSL::X509::Name.parse("/CN=synthetic")
  cert.public_key = key.public_key
  cert.not_before = Time.now.utc - 60
  cert.not_after = Time.now.utc + 3600
  cert.sign(key, OpenSSL::Digest.new("SHA256"))
  ROOT.join("private/recovery.pem").write(key.to_pem)
  ROOT.join("private/recipient.pem").tap { |path| path.write(cert.to_pem) }
end

def snapshot
  DatabaseBackupService.new(db_name: "fixture").call
end

def check_database(path)
  SQLite3::Database.new(path.to_s, readonly: true) do |db|
    raise "Database integrity" unless db.get_first_value("PRAGMA integrity_check") == "ok"
    raise "Committed marker mismatch" unless db.execute("SELECT * FROM sample") == [[1, MARKER]]
  end
end

source = ROOT.join("storage/fixture.sqlite3")
backup = ROOT.join("snapshot.sqlite3")
cipher = ROOT.join("proton/snapshot.cms")
SQLite3::Database.new(source.to_s) do |db|
  db.execute("PRAGMA journal_mode=WAL")
  db.execute("CREATE TABLE sample(id INTEGER PRIMARY KEY, value TEXT)")
  db.execute("INSERT INTO sample(value) VALUES (?)", [MARKER])
  db.execute("BEGIN")
  db.execute("INSERT INTO sample(value) VALUES ('uncommitted')")

  CLIENT.fault = :regression
  raise "Size guard" unless snapshot == :refused && CLIENT.attempts == 4

  CLIENT.fault = :disk_pressure
  begin
    snapshot
    raise "Disk pressure ignored"
  rescue Errno::ENOSPC
    raise "Unexpected output" if backup.exist?
  end
  CLIENT.fault = nil
  raise "Missing backup" unless snapshot == :ok
  check_database(backup)

  slot = Time.utc(2030, 1, 1, 12)
  worker = ProtonSnapshotExport.new(stage: ROOT.join("stage"), sync_root: ROOT.join("proton"),
    recipient: certificate, expiry_verified: true, online: -> { true }, clock: -> { slot })
  receipt = worker.call(source: source, scheduled_at: slot)
  raise "Duplicate" unless worker.call(source: source, scheduled_at: slot) == receipt

  File.open(cipher, "wbx") { |file| IO.copy_stream(receipt.path, file) }
  raise "Ciphertext mismatch" unless Digest::SHA256.file(cipher).hexdigest == receipt.sha256
  db.execute("ROLLBACK")
  check_database(source)
end

ROOT.join("expectations.json").write(JSON.generate(marker: MARKER, rows: 1,
  artifact_sha256: Digest::SHA256.hexdigest(ARTIFACT), snapshot_sha256: Digest::SHA256.file(backup).hexdigest,
  proton_sha256: Digest::SHA256.file(cipher).hexdigest))
puts "PASS online snapshot, committed marker, daily artifact, retry exhaustion, size regression, disk pressure and fake Proton"
