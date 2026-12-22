# frozen_string_literal: true

require "rails_helper"

RSpec.describe DatabaseBackupService do
  let(:backup_db_name) { "backup_spec_#{SecureRandom.hex(4)}" }
  let(:backup_source_path) { Rails.root.join("storage", "#{backup_db_name}.sqlite3").to_s }

  it "uses private storage without exposing removal or download" do
    expect(described_class.ancestors).to include(SwayBackupStorage)
    expect(described_class.ancestors).not_to include(SwayGoogleCloudStorage)
    service = described_class.new(db_name: backup_db_name)
    expect(service).not_to respond_to(:delete_file)
    expect(service).not_to respond_to(:download_file)
  end

  it "lists and sends a SQLite file through the private storage client" do
    client = double("snapshot writer")
    allow(SwayBackupStorage).to receive(:client).and_return(client)
    expect(client).to receive(:list_objects_v2).with(bucket: described_class::BUCKET_NAME, prefix: "db/test/")
      .and_return(double(contents: [], is_truncated: false))
    expect(client).to receive(:put_object) do |params|
      expect(params.fetch(:bucket)).to eq(described_class::BUCKET_NAME)
      expect(params.fetch(:key)).to start_with("db/test/#{backup_db_name}_")
      expect(params.fetch(:body).read(16)).to eq("SQLite format 3\0")
    end
    Tempfile.create do |source|
      SQLite3::Database.new(source.path) { |db| db.execute("CREATE TABLE widgets (id INTEGER)") }
      service = described_class.new(db_name: backup_db_name)
      allow(service).to receive(:local_db_path).and_return(source.path)
      expect(service.call).to eq(:ok)
    end
  end

  it "rejects pre-existing snapshot data" do
    Tempfile.create do |target|
      target.write("previous")
      target.close
      expect { described_class.snapshot(backup_source_path, target.path) }.to raise_error(ArgumentError)
      expect(File.read(target.path)).to eq("previous")
    end
  end

  it "returns :skipped when the source DB file does not exist" do
    service = described_class.new(db_name: "does_not_exist_#{SecureRandom.hex(4)}")

    expect(service.call).to eq(:skipped)
  end

  it "uploads a standalone snapshot containing committed WAL rows only" do
    db = SQLite3::Database.new(backup_source_path)
    db.execute("PRAGMA journal_mode=WAL")
    db.execute("CREATE TABLE widgets (id INTEGER PRIMARY KEY, name TEXT)")
    db.execute("INSERT INTO widgets (name) VALUES ('alpha')")
    db.execute("BEGIN")
    db.execute("INSERT INTO widgets (name) VALUES ('uncommitted')")

    service = described_class.new(db_name: backup_db_name)
    no_backups = [] #: Array[untyped]
    allow(service).to receive(:existing_backups).and_return(no_backups)

    captured = {} #: Hash[Symbol, untyped]
    allow(service).to receive(:upload_file) do |**kwargs|
      captured[:bucket_name] = kwargs[:bucket_name]
      captured[:bucket_file_path] = kwargs[:bucket_file_path]
      path = kwargs.fetch(:local_file_path)
      captured[:size] = File.size(path)
      expect(File.stat(path).mode & 0o777).to eq(0o600)
      SQLite3::Database.new(path, readonly: true) do |copy|
        expect(copy.get_first_value("PRAGMA integrity_check")).to eq("ok")
        expect(copy.get_first_value("PRAGMA journal_mode")).to eq("delete")
        expect(copy.execute("SELECT name FROM widgets")).to eq([["alpha"]])
      end
    end

    expect(service.call).to eq(:ok)
    # @lat: [[deploy-values-boot-check#Keeping one installation's values out of the tracked repository]]
    expect(captured[:bucket_name]).to eq(DatabaseBackupService::BUCKET_NAME)
    expect(captured[:bucket_name]).to be_present
    expect(captured[:bucket_file_path]).to match(
      %r{\Adb/test/#{backup_db_name}_\d{4}-\d{2}-\d{2}_\d{2}-\d{2}-\d{2}_\w+\.sqlite3\z}
    )
    expect(captured[:size]).to be > 0
  ensure
    db&.close
    File.delete(backup_source_path) if File.exist?(backup_source_path)
  end

  # @lat: [[auxiliary-databases#A backup that shrank is refused rather than uploaded]]
  it "refuses to upload, and does not prune, when the backup shrank past the floor" do
    db = SQLite3::Database.new(backup_source_path)
    db.execute("CREATE TABLE widgets (id INTEGER PRIMARY KEY, name TEXT)")
    db.close

    service = described_class.new(db_name: backup_db_name)
    # Old enough that pruning WOULD delete it, so checking that nothing was
    # deleted really proves the prune was skipped, not that it found no work.
    previous = double(
      "file",
      name: "db/test/#{backup_db_name}_2020-01-01_00-00-00_UTC.sqlite3",
      created_at: 100.days.ago,
      size: 11_051_008
    )
    allow(service).to receive(:existing_backups).and_return([previous])

    uploaded = false
    allow(service).to receive(:upload_file) { uploaded = true }
    expect(service.call).to eq(:refused)
    expect(uploaded).to be(false)
  ensure
    File.delete(backup_source_path) if File.exist?(backup_source_path)
  end

  it "uploads when the backup is comfortably above the size floor" do
    db = SQLite3::Database.new(backup_source_path)
    db.execute("CREATE TABLE widgets (id INTEGER PRIMARY KEY, name TEXT)")
    db.execute("INSERT INTO widgets (name) VALUES ('alpha')")
    db.close

    service = described_class.new(db_name: backup_db_name)
    previous = double(
      "file",
      name: "db/test/#{backup_db_name}_2026-07-28_12-00-00_UTC.sqlite3",
      created_at: 1.day.ago,
      size: 1_024
    )
    allow(service).to receive(:existing_backups).and_return([previous])

    uploaded = false
    allow(service).to receive(:upload_file) { uploaded = true }

    expect(service.call).to eq(:ok)
    expect(uploaded).to be(true)
  ensure
    File.delete(backup_source_path) if File.exist?(backup_source_path)
  end

  it "ignores another database's backups when sizing the floor" do
    db = SQLite3::Database.new(backup_source_path)
    db.execute("CREATE TABLE widgets (id INTEGER PRIMARY KEY, name TEXT)")
    db.close

    service = described_class.new(db_name: backup_db_name)
    # A much larger backup of a different database under the same db/<env>/
    # path must not be used as the size to compare against, or backing up a
    # small database would be refused forever.
    sibling = double(
      "file",
      name: "db/test/#{backup_db_name}_queue_2026-07-28_12-00-00_UTC.sqlite3",
      created_at: 1.day.ago,
      size: 11_051_008
    )
    allow(service).to receive(:existing_backups).and_return([sibling])

    uploaded = false
    allow(service).to receive(:upload_file) { uploaded = true }

    expect(service.call).to eq(:ok)
    expect(uploaded).to be(true)
  ensure
    File.delete(backup_source_path) if File.exist?(backup_source_path)
  end

  describe "separate retention" do
    let(:retention_client) { double("retention") }
    let(:retention) { described_class::Retention.new(db_name: "production", client: retention_client) }
    let(:old_name) { "db/test/production_2020-01-01_00-00-00_UTC.sqlite3" }
    let(:expired) { double(name: old_name, created_at: 100.days.ago, size: 1024) }

    it "requires a recent copy and never touches sibling or foreign keys" do
      recent = double(name: "db/test/production_2026-01-01_00-00-00_UTC.sqlite3", created_at: 1.day.ago, size: 1024)
      siblings = [old_name.sub("production", "production_queue"), old_name.sub("test", "production"),
        old_name.sub("production", "nested/production"), "#{old_name}.tmp"].map do |name|
        double(name: name, created_at: 100.days.ago, size: 1024)
      end
      allow(retention).to receive(:list_files).and_return([expired, recent, *siblings])
      expect(retention_client).to receive(:delete_object).with(bucket: described_class::BUCKET_NAME, key: old_name).once
      retention.call
    end

    it "keeps the last good copy when all backups are old" do
      allow(retention).to receive(:list_files).and_return([expired])
      expect(retention_client).not_to receive(:delete_object)
      retention.call
    end
  end

  describe "#existing_backups" do
    it "lists through the shared storage module, scoped to this env's db prefix" do
      service = described_class.new(db_name: "production")
      listed = [] #: Array[untyped]
      allow(service).to receive(:list_files).and_return(listed)

      expect(service.send(:existing_backups)).to eq(listed)
      expect(service).to have_received(:list_files).with(
        bucket_name: DatabaseBackupService::BUCKET_NAME,
        prefix: "db/test/"
      )
    end

    it "stops when the listing needed for the size guard fails" do
      service = described_class.new(db_name: "production")
      allow(service).to receive(:list_files).and_raise(StandardError, "boom")
      expect { service.send(:existing_backups) }.to raise_error(StandardError, "boom")
    end
  end

  describe "SwayTask#run_task" do
    before do
      require Rails.root.join("lib", "tasks", "sway_task")
      allow(SwayTask).to receive(:download_email_blocklist)
    end

    it "does not call backup_db outside production" do
      task = SwayTask.new
      allow(task).to receive(:backup_db)

      task.run_task

      expect(task).not_to have_received(:backup_db)
    end

    it "calls backup_db in production" do
      allow(Rails.env).to receive(:production?).and_return(true)
      task = SwayTask.new
      allow(task).to receive(:download_directory)
      allow(task).to receive(:backup_db)

      task.run_task

      expect(task).to have_received(:backup_db)
    end
  end

  describe "SwayTask.download_email_blocklist" do
    before do
      require Rails.root.join("lib", "tasks", "sway_task")
    end

    # @lat: [[sway-task-deploy-backup-design#Why SwayTask.backup_db retries#Why download_email_blocklist bounds its network wait and keeps the existing file]]
    it "passes open and read timeouts and keeps the existing file when download fails" do
      Dir.mktmpdir do |dir|
        target = Pathname.new(dir).join("blocklist.conf")
        target.write("existing.example\n")
        stub_const("Constants::DISPOSABLE_EMAIL_BLOCKLIST_FILE_PATH", target)

        expect(OpenURI).to receive(:open_uri).with(
          Constants::DISPOSABLE_EMAIL_BLOCKLIST_URL,
          open_timeout: SwayTask::EMAIL_BLOCKLIST_TIMEOUT_SECONDS,
          read_timeout: SwayTask::EMAIL_BLOCKLIST_TIMEOUT_SECONDS
        ).and_raise(SocketError.new("getaddrinfo(3): Try again"))

        expect(SwayLogging).to receive(:log_exception).with(
          "sway.rake -> Failed to download email blocklist, keeping existing blocklist.",
          exception: an_instance_of(SocketError),
          level: :warn
        )

        expect { SwayTask.download_email_blocklist }.not_to raise_error
        expect(target.read).to eq("existing.example\n")
      end
    end
  end
end
