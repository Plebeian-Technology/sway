# frozen_string_literal: true

require "json"
require "sqlite3"

# @lat: [[litestream-restore#Litestream — replication and restore runbook#Health checks#Recovering from a Litestream replication stall (STALL_ALARM)]]
begin
  path = ARGV.fetch(0)
  raise ArgumentError unless ARGV.one? && File.lstat(path).file? && File.size(path).positive?
  raise ArgumentError if %w[-wal -shm -journal].any? { |suffix| File.exist?(path + suffix) }

  input = $stdin.read(4097).to_s
  raise ArgumentError if input.bytesize > 4096

  record = JSON.parse(input)
  raise ArgumentError unless record.is_a?(Hash) && record.keys.sort == %w[level page_size txid wal_offset wal_size]
  raise ArgumentError unless record["level"].eql?(0) && /\A[0-9a-f]{16}\z/.match?(record["txid"]) && record["txid"].hex.positive?

  page, offset, size = record.values_at("page_size", "wal_offset", "wal_size")
  raise ArgumentError unless [page, offset, size].all? { |v| v.is_a?(Integer) && v.between?(1, (1 << 63) - 1) }
  raise ArgumentError unless page.between?(512, 65_536) && (page & (page - 1)).zero?
  raise ArgumentError unless offset >= 32 && ((offset - 32) % (page + 24)).zero? && (size % (page + 24)).zero?

  flags = SQLite3::Constants::Open::READONLY | SQLite3::Constants::Open::URI
  uri = "file:#{File.expand_path(path).gsub(/[%?#]/) { |char| "%%%02X" % char.ord }}?immutable=1"
  SQLite3::Database.new(uri, flags: flags) do |db|
    raise ArgumentError unless db.get_first_value("PRAGMA integrity_check") == "ok"

    source = db.get_first_value("PRAGMA page_size")
    puts "SQLite=#{source} L0=#{page} previous_offset=#{offset + size - (source + 24)}"
    if source != page
      puts "Page size mismatch. Stop for review."
      exit 2
    end
    puts "Page size match only. No recovery authorized."
  end
rescue
  abort "STOP: expected a closed SQLite safety copy and reviewed level-zero metadata."
end
