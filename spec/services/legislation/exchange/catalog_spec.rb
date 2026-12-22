# frozen_string_literal: true

require "active_record"
require_relative "../../../../app/models/application_record"
require_relative "../../../../app/services/legislation/exchange/batch"
require_relative "../../../../app/services/legislation/exchange/resolution"
require_relative "../../../../app/services/legislation/exchange/catalog"
require_relative "../../../../db/migrate/20261221000001_create_bill_exchange_entries"

RSpec.describe Legislation::Exchange::Catalog do
  # @type self: ExchangeCatalogSpecContext
  let(:locale) { Struct.new(:id, :name).new(42, "city") }
  let(:session) { Struct.new(:id, :name, :sway_locale_id).new(21, "2026", 42) }
  let(:catalog) { described_class.new(locale:, session:, bills:, records:) }
  let(:records) { Class.new(base) }
  let(:bills) { Class.new(base) }

  before do
    records.table_name = "bill_exchange_entries"
    bills.table_name = "bills"
  end

  let(:base) do
    stub_const("ExchangeFixtureRecord", Class.new(ApplicationRecord))
    ExchangeFixtureRecord.abstract_class = true
    ExchangeFixtureRecord.establish_connection(adapter: "sqlite3", database: ":memory:")
    ExchangeFixtureRecord.with_connection do |db|
      db.create_table(:legislative_sessions)
      db.execute("INSERT INTO legislative_sessions (id) VALUES (21)")
      db.create_table(:bills) do |t|
        t.integer :legislative_session_id
        t.integer :sway_locale_id
        t.datetime :archived_at
        t.string :external_id
        t.string :summary
      end
      migration = CreateBillExchangeEntries.new
      migration.verbose = false
      migration.exec_migration(db, :up)
    end
    ExchangeFixtureRecord
  end

  let(:one) do
    {"jurisdiction" => "city", "session" => "2026", "number" => "A1", "source" => "fixture",
     "revision" => 1, "title" => "A", "provenance" => "fixture", "versions" => {"summary" => "1"},
     "files" => {"pdf" => "%PDF-\xff".b, "text" => "first"}}
  end
  let(:two) { one.merge("number" => "A2") }

  after { ExchangeFixtureRecord.remove_connection if defined?(ExchangeFixtureRecord) }

  it "imports a signed batch offline and revises only one bill with production isolated from the writer" do
    exchange = Legislation::Exchange::Batch
    versions = {"extract" => "1", "summary" => "1", "positions" => "1"}
    batch = exchange.new(jurisdiction: "city", session: "2026", sources: ["public.example"], versions:, publisher: "desk")
    key = OpenSSL::PKey.generate_key("ED25519")
    public_key = OpenSSL::PKey.read(key.public_to_der)
    store = {}
    writer = double("writer")
    reader = double("reader")
    allow(writer).to receive(:create) do |path, bytes|
      next :exists if store.key?(path)

      store[path] = bytes
      :created
    end
    allow(reader).to receive(:read) { |path, limit| store.fetch(path).byteslice(0, limit) }
    clock = Time.utc(2026, 12, 1)
    publish = lambda do |entries|
      batch.publish(entries, writer:, signing_key: key, created_at: clock, approved: entries.map { |e| exchange.approval(e) })
    end
    entries = [one, two].map do |entry|
      item = entry.merge("versions" => versions, "source" => "https://public.example/", "provenance" => "official",
        "files" => {"text" => "Café", "summary" => "Draft", "positions" => "Public"})
      item["inputs"] = %w[summary positions].to_h { |kind| [kind, exchange.input_digest(item, kind)] }
      item
    end
    initial = publish.call(entries)
    changed = publish.call([entries.first.except("inputs").merge("files" => {"text" => "Second"}, "revision" => 2), entries.last])
    expect(batch.import(initial, reader:, public_key:, catalog:, now: clock)).to include(created: 2)
    expect(records.count).to eq(0)
    expect(batch.import(initial, reader:, public_key:, catalog:, now: clock, dry_run: false)).to include(created: 2)
    expect(batch.import(initial, reader:, public_key:, catalog:, now: clock, dry_run: false)).to include(unchanged: 2)
    resolver = Legislation::Exchange::Resolution.new(catalog:, versions:, clock: -> { clock })
    calls = []
    entries.each do |entry|
      %w[text summary positions].each do |kind|
        result = resolver.fetch(number: entry["number"], revision: 1, kind:, input_digest: entry.dig("inputs", kind)) do
          calls << kind
        end
        expect(result).to eq(entry["files"][kind])
      end
    end
    expect(calls).to be_empty
    expect(batch.import(changed, reader:, public_key:, catalog:, now: clock, dry_run: false)).to eq(created: 0, revised: 1, unchanged: 1)
    entries.each_with_index do |entry, index|
      resolver.fetch(number: entry["number"], revision: index.zero? ? 2 : 1, kind: "summary",
        input_digest: entry.dig("inputs", "summary")) { calls << entry["number"] }
    end
    expect(calls).to eq(["A1"])
    expect(catalog.lookup("A2")&.dig("files", "text")).to eq("Café")
    expect(records.count).to eq(2)
  end

  it "refreshes identical bytes only on a newer signed timestamp outside dry run" do
    time = Time.utc(2026)
    first = one.merge("verified_at" => time)
    later = one.merge("verified_at" => time + 600)
    catalog.apply([first], dry_run: false)
    catalog.apply([later])
    expect(catalog.lookup("A1")&.fetch("verified_at")).to eq(time)
    catalog.apply([later], dry_run: false)
    catalog.apply([first], dry_run: false)
    expect(catalog.lookup("A1")&.fetch("verified_at")).to eq(time + 600)
  end

  it "previews, imports, replays and updates only the changed bill" do
    bill = bills.create!(sway_locale_id: 42, legislative_session_id: 21, external_id: "a1", summary: "reviewed")
    expect(catalog.apply([one, two], dry_run: true)).to include(created: 2)
    expect(records.count).to eq(0)
    expect(catalog.apply([one, two], dry_run: false)).to include(created: 2)
    snapshot = catalog.lookup("a2")
    expect(catalog.apply([one, two], dry_run: false)).to eq(created: 0, revised: 0, unchanged: 2)
    changed = one.merge("revision" => 2, "files" => {"text" => "second"})
    expect(catalog.apply([changed, two], dry_run: false)).to eq(created: 0, revised: 1, unchanged: 1)
    expect(catalog.lookup("A1")&.fetch("files")).to eq("text" => "second")
    expect(catalog.lookup("A2")).to eq(snapshot)
    expect(snapshot&.dig("files", "pdf")).to eq("%PDF-\xff".b)
    expect(bill.reload.summary).to eq("reviewed")
    expect(records.count).to eq(2)
    expect { catalog.apply([one], dry_run: false) }.to raise_error(described_class::Conflict)
  end

  it "rolls back the whole batch on conflicting content, permitting safe retry" do
    catalog.apply([one], dry_run: false)
    conflict = one.merge("files" => {"text" => "different"})
    expect { catalog.apply([two, conflict], dry_run: false) }.to raise_error(described_class::Conflict)
    expect(catalog.lookup("A2")).to be_nil
    expect(catalog.apply([two, one], dry_run: false)).to include(created: 1, unchanged: 1)
  end

  it "rejects wrong jurisdiction, ambiguous, archived and cross-session bills" do
    expect { catalog.apply([one.merge("jurisdiction" => "other")], dry_run: false) }.to raise_error(described_class::Conflict)
    record = bills.create!(external_id: "A1", sway_locale_id: 42, legislative_session_id: 20)
    expect { catalog.apply([one], dry_run: true) }.to raise_error(described_class::Conflict)
    record.update!(legislative_session_id: 21, archived_at: Time.now.utc)
    expect { catalog.apply([one], dry_run: false) }.to raise_error(described_class::Conflict)
    record.update!(archived_at: nil)
    bills.create!(external_id: "a1", sway_locale_id: 42, legislative_session_id: 21)
    expect { catalog.apply([one], dry_run: false) }.to raise_error(described_class::Conflict)
    expect(records.count).to eq(0)
  end

  it "allows a newly computed summary but rejects replacing one without a version change" do
    catalog.apply([one], dry_run: false)
    with_summary = one.merge("files" => one["files"].merge("summary" => "a"))
    catalog.apply([with_summary], dry_run: false)
    changed = with_summary.merge("files" => with_summary["files"].merge("summary" => "b"))
    expect { catalog.apply([changed], dry_run: false) }.to raise_error(described_class::Conflict)
    expect(catalog.apply([changed.merge("versions" => {"summary" => "2"})], dry_run: false)).to include(revised: 1)
  end
end
