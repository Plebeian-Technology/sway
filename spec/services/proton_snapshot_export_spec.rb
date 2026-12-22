# frozen_string_literal: true

require "rails_helper"
require "openssl"
require "open3"
require "tmpdir"

# @lat: [[proton-snapshot-export#Twice-daily snapshot staging]]
RSpec.describe ProtonSnapshotExport do
  # @type self: ProtonSnapshotExportSpecContext
  let(:root) { Pathname(Dir.mktmpdir).realpath }
  let(:stage) { root.join("private").tap { |dir| dir.mkdir(0o700) } }
  let(:sync) { root.join("sync").tap { |dir| dir.mkdir(0o700) } }
  let(:source) { root.join("source.sqlite3") }
  let(:slot) { Time.utc(2030, 1, 1, 12) }
  let(:now) { slot + 30 }
  let(:key) { OpenSSL::PKey::RSA.new(2048) }
  let(:recipient) do
    cert = OpenSSL::X509::Certificate.new
    cert.version = 2
    cert.serial = 1
    cert.subject = cert.issuer = OpenSSL::X509::Name.parse("/CN=fixture")
    cert.public_key = key.public_key
    cert.not_before = Time.now.utc - 60
    cert.not_after = Time.now.utc + 3600
    cert.sign(key, "SHA256")
    root.join("recipient.pem").tap { |path| path.write(cert.to_pem) }
  end
  let(:options) { {stage: stage, sync_root: sync, recipient: recipient, online: -> { true }, clock: -> { now }} }
  let(:exporter) { described_class.new(**options, expiry_verified: true) }

  let(:receipt) do
    result = exporter.call(source: source, scheduled_at: slot)
    raise "Missing receipt" unless result.is_a?(ProtonSnapshotExport::Receipt)

    result
  end

  it "schedules production alone and requires explicit manual retention outside sync" do
    config = YAML.load_file(Rails.root.join("config", "recurring.yml"))
    expect(config.fetch("production").fetch("proton_snapshot")).to include(
      "class" => "ProtonSnapshotJob", "schedule" => described_class::SCHEDULE, "queue" => "background"
    )
    expect(config.fetch("development")).not_to have_key("proton_snapshot")
    stub_const("ProtonSnapshotJob::CONFIG", root)
    stub_const("ProtonSnapshotJob::STAGE", stage)
    job = ProtonSnapshotJob.new
    expect(job.perform).to eq(:disabled)
    settings = root.join("status.json")
    settings.write(JSON.generate(enabled: true, outside_sync: true))
    expect(job.perform).to eq(:disabled)
    settings.write(JSON.generate(enabled: true, manual_expiry_acknowledged: true))
    expect(job.perform).to eq(:disabled)
    settings.write(JSON.generate(enabled: true, outside_sync: true, manual_expiry_acknowledged: true))
    allow(job).to receive(:enqueued_at).and_return(now)
    allow(Time).to receive(:now).and_return(now)
    allow(job).to receive(:source_path).and_return(source)
    recipient
    SQLite3::Database.new(source.to_s) { |db| db.execute("CREATE TABLE sample(id INTEGER)") }
    expect(job.perform.path.dirname).to eq(stage)
    expect(job.perform.expires_at).to eq(now + 336 * 3600)
    allow(Time).to receive(:now).and_return(now + 12 * 3600)
    expect { job.perform }.to raise_error(described_class::Blocked)
  end

  it "blocks further staging at the original deadline until manual removal" do
    SQLite3::Database.new(source.to_s) { |db| db.execute("CREATE TABLE sample(id INTEGER)") }
    deadline = receipt.expires_at
    expect(JSON.parse(stage.join("#{slot.to_i}.json").read).fetch("expires_at")).to eq(deadline.to_i)
    later = described_class.new(**options, expiry_verified: true, clock: -> { receipt.expires_at })
    expect { later.call(source: source, scheduled_at: slot + 336 * 3600) }.to raise_error(described_class::Blocked)
    expect(stage.children.size).to eq(2)
  end

  it "stays disabled without expiry proof and has two UTC slots" do
    expect(described_class::SCHEDULE).to eq("0 0,12 * * *")
    expect(described_class.new(**options).call(source: source, scheduled_at: slot)).to eq(:disabled)
    expect(stage.children).to be_empty
  end

  it "encrypts a closed WAL snapshot and reuses the original receipt on retry" do
    SQLite3::Database.new(source.to_s) do |db|
      db.execute("PRAGMA journal_mode=WAL")
      db.execute("CREATE TABLE sample(value TEXT)")
      db.execute("INSERT INTO sample VALUES ('committed')")
      db.execute("BEGIN")
      db.execute("INSERT INTO sample VALUES ('uncommitted')")

      expect(receipt.created_at).to eq(now)
      expect(receipt.expires_at).to eq(now + 336 * 3600)
      expect(receipt.path.dirname).to eq(stage)
      expect(receipt.path.stat.mode & 0o777).to eq(0o600)
      expect(receipt.path.binread).not_to include("committed")
      expect(sync.children).to be_empty
      out, _, status = Open3.capture3("openssl", "cms", "-decrypt", "-binary", "-inform", "DER",
        "-in", receipt.path.to_s, "-recip", recipient.to_s, "-inkey", "/dev/stdin", stdin_data: key.to_pem, binmode: true)
      expect(status).to be_success
      restored = root.join("restore.sqlite3")
      restored.binwrite(out)
      SQLite3::Database.new(restored.to_s, readonly: true) do |copy|
        expect(copy.get_first_value("PRAGMA integrity_check")).to eq("ok")
        expect(copy.execute("SELECT value FROM sample")).to eq([["committed"]])
      end
      retry_worker = described_class.new(**options, expiry_verified: true, clock: -> { now + 3600 })
      expect(DatabaseBackupService).not_to receive(:snapshot)
      expect(retry_worker.call(source: source, scheduled_at: slot)).to eq(receipt)
      expect(stage.children.size).to eq(2)
      different = root.join("different.sqlite3")
      different.write("other database")
      expect { retry_worker.call(source: different, scheduled_at: slot) }.to raise_error(described_class::Blocked)
      original = recipient.read
      recipient.write("different certificate")
      expect { retry_worker.call(source: source, scheduled_at: slot) }.to raise_error(described_class::Blocked)
      recipient.write(original)
      receipt.path.binwrite("changed")
      expect { retry_worker.call(source: source, scheduled_at: slot) }.to raise_error(described_class::Blocked)
    end
  end

  it "refuses a retry when the original timestamp has moved forward within the slot" do
    SQLite3::Database.new(source.to_s) { |db| db.execute("CREATE TABLE sample(id INTEGER)") }
    exporter.call(source: source, scheduled_at: slot)
    manifest = stage.join("#{slot.to_i}.json")
    metadata = JSON.parse(manifest.read)
    metadata["created_at"] += 60
    manifest.write(JSON.generate(metadata))
    worker = described_class.new(**options, expiry_verified: true, clock: -> { now + 3600 })
    expect { worker.call(source: source, scheduled_at: slot) }.to raise_error(described_class::Blocked)
  end

  it "stages separate snapshots at midnight and noon and rejects a partial receipt" do
    SQLite3::Database.new(source.to_s) { |db| db.execute("CREATE TABLE sample(id INTEGER)") }
    midnight = slot - 12 * 3600
    first = described_class.new(**options, expiry_verified: true, clock: -> { midnight }).call(source: source, scheduled_at: midnight)
    second = exporter.call(source: source, scheduled_at: slot)
    expect(first.path).not_to eq(second.path)
    stage.join("#{slot.to_i}.json").write("{")
    expect { exporter.call(source: source, scheduled_at: slot) }.to raise_error(described_class::Blocked)
  end

  it "rejects stale, misaligned and future slots without making a copy" do
    [slot - 12 * 3600, slot - 336 * 3600, slot + 1, slot + 12 * 3600].each do |time|
      expect { exporter.call(source: source, scheduled_at: time) }.to raise_error(described_class::Blocked)
    end
    expect(stage.children).to be_empty
  end

  it "refuses offline operation, unsafe modes and staging inside sync" do
    [options.merge(online: -> { false }), options.merge(stage: sync), options.merge(sync_root: root)].each do |args|
      worker = described_class.new(**args, expiry_verified: true)
      expect { worker.call(source: source, scheduled_at: slot) }.to raise_error(described_class::Blocked)
    end
    stage.chmod(0o755)
    expect { exporter.call(source: source, scheduled_at: slot) }.to raise_error(described_class::Blocked)
  end

  it "does not publish if the connection drops during encryption" do
    SQLite3::Database.new(source.to_s) { |db| db.execute("CREATE TABLE sample(id INTEGER)") }
    connected = true
    worker = described_class.new(**options, expiry_verified: true, online: -> { connected })
    allow(Sway::Subprocess).to receive(:capture3).and_wrap_original do |method, *args|
      method.call(*args).tap { connected = false }
    end
    expect { worker.call(source: source, scheduled_at: slot) }.to raise_error(described_class::Blocked)
    expect(stage.children).to be_empty
    expect(sync.children).to be_empty
  end
end
