# frozen_string_literal: true

require_relative "../../../../app/services/legislation/exchange/batch"

RSpec.describe Legislation::Exchange::Batch do
  # @type self: ExchangeBatchSpecContext
  let(:key) { OpenSSL::PKey.generate_key("ED25519") }
  let(:clock) { Time.utc(2026, 12, 1) }
  let(:versions) { {"extract" => "1", "summary" => "2", "positions" => "3"} }
  let(:policy) do
    {jurisdiction: "baltimore", session: "2026", sources: ["baltimore.legistar.com"],
     versions: versions, publisher: "desk"}
  end
  let(:batch) { described_class.new(**policy) }
  let(:store) { {} }
  let(:writer) do
    objects = store
    Object.new.tap do |w|
      w.define_singleton_method(:create) do |path, bytes|
        next :exists if objects.key?(path)

        objects[path] = bytes
        :created
      end
    end
  end
  let(:reader) do
    objects = store
    Object.new.tap do |r|
      r.define_singleton_method(:read) { |path, limit| objects.fetch(path).byteslice(0, limit) }
    end
  end
  let(:bill) do
    {"jurisdiction" => "baltimore", "session" => "2026", "number" => "26-0001",
     "source" => "https://baltimore.legistar.com/LegislationDetail.aspx?ID=123",
     "title" => "Public fixture", "revision" => 1, "provenance" => "official",
     "versions" => versions, "files" => {"text" => "First reading"}}
  end

  define_method(:publish) do |entries, at: clock|
    batch.publish(entries, writer: writer, signing_key: key, created_at: at,
      approved: entries.map { |entry| described_class.approval(entry) })
  end

  define_method(:read) do |id, verifier: batch, now: clock|
    verifier.verify(id, reader: reader, public_key: OpenSSL::PKey.read(key.public_to_der), now: now)
  end

  it "publishes the signature last and deduplicates identical content" do
    entries = [bill, bill.merge("number" => "26-0002")]
    id = publish(entries)
    expect(store.keys.last).to eq("manifests/#{id}.json")
    expect(publish(entries)).to eq(id)
    expect(store.size).to eq(2)
    expect(read(id)).to eq(entries)
  end

  it "requires a new approval after a public content edit" do
    approved = [described_class.approval(bill)]
    bill["files"]["text"] = "Changed after review"
    expect { batch.publish([bill], writer:, signing_key: key, approved:) }.to raise_error(ArgumentError)
    expect(store).to be_empty
  end

  it "keeps incomplete uploads invisible and retries with immutable keys" do
    bill["files"]["hearing"] = "Public agenda"
    allow(writer).to receive(:create).and_call_original
    allow(writer).to receive(:create).with(anything, "Public agenda").and_raise(IOError)
    expect { publish([bill]) }.to raise_error(IOError)
    expect(store.keys.grep(%r{^manifests/})).to be_empty
    allow(writer).to receive(:create).with(anything, "Public agenda").and_call_original
    expect(read(publish([bill]))).to eq([bill])
    expect(store.size).to eq(3)
  end

  it "accepts official session names and binary PDFs" do
    session = "73rd City Council"
    batch = described_class.new(**policy.merge(session: session))
    item = bill.merge("session" => session, "files" => {"pdf" => "%PDF-1.5\n\xff\n%%EOF".b})
    id = batch.publish([item], writer:, signing_key: key, approved: [described_class.approval(item)], created_at: clock)
    expect(read(id, verifier: batch)).to eq([item])
  end

  it "rejects missing or corrupted data before apply" do
    id = publish([bill])
    blob = store.keys.first
    store[blob] = "Other reading"
    expect { read(id) }.to raise_error(ArgumentError)
    store.delete(blob)
    expect { read(id) }.to raise_error(KeyError)
  end

  it "rejects wrong keys, tampering and unsigned manifests" do
    id = publish([bill])
    path = store.keys.last
    expect { batch.verify(id, reader: reader, public_key: key, now: clock) }.to raise_error(ArgumentError)
    wrong = OpenSSL::PKey.generate_key("ED25519")
    expect { batch.verify(id, reader: reader, public_key: OpenSSL::PKey.read(wrong.public_to_der), now: clock) }.to raise_error(ArgumentError)
    store[path] = store[path].sub("First", "Other").sub("Public", "Secret")
    expect { read(id) }.to raise_error(ArgumentError)
    store[path] = "{}"
    expect { read(id) }.to raise_error(ArgumentError)
  end

  it "rejects off-scope, future and stale batches" do
    id = publish([bill])
    %i[jurisdiction session publisher].each do |field|
      expect { read(id, verifier: described_class.new(**policy.merge(field => "other"))) }.to raise_error(ArgumentError)
    end
    expect { read(id, now: clock + 86_401) }.to raise_error(ArgumentError)
    expect { read(id, now: clock - 1) }.to raise_error(ArgumentError)
  end

  it "refuses private fields, extra roots and invalid metadata before writes" do
    %w[testimony log prompt credentials id database users votes ../escape].each do |field|
      expect { publish([bill.merge(field => "hidden")]) }.to raise_error(ArgumentError)
      expect { publish([bill.merge("files" => {field => "hidden"})]) }.to raise_error(ArgumentError)
    end
    expect { publish([bill, bill]) }.to raise_error(ArgumentError)
    expect { publish([bill.merge("source" => "https://other.invalid/")]) }.to raise_error(ArgumentError)
    expect { publish([bill.merge("title" => {"secret" => "hidden"})]) }.to raise_error(ArgumentError)
    expect { batch.publish([bill], writer: writer, signing_key: key, created_at: clock, approved: []) }.to raise_error(ArgumentError)
    expect(store).to be_empty
  end
end

RSpec.describe Legislation::Exchange::Batch, "computed results" do
  it "reuses only matching inputs and processing versions and stops before publishing stale drafts" do
    versions = {"extract" => "1", "summary" => "2", "positions" => "1"}
    policy = {jurisdiction: "city", session: "2026", sources: ["public.example"], versions: versions, publisher: "desk"}
    batch = described_class.new(**policy)
    files = {"text" => "text", "summary" => "draft", "positions" => "public"}
    entry = {"jurisdiction" => "city", "session" => "2026", "number" => "A1", "source" => "https://public.example/",
             "title" => "A", "revision" => 1, "provenance" => "official", "versions" => versions,
             "files" => files}
    entry["inputs"] = %w[summary positions].to_h { |kind| [kind, described_class.input_digest(entry, kind)] }
    key = OpenSSL::PKey.generate_key("ED25519")
    public_key = OpenSSL::PKey.read(key.public_to_der)
    store = {}
    writer = Object.new
    writer.define_singleton_method(:create) do |path, bytes|
      store[path] = bytes
      :created
    end
    reader = Object.new
    reader.define_singleton_method(:read) { |path, _limit| store.fetch(path) }
    upload = -> { batch.publish([entry], writer: writer, signing_key: key, approved: [described_class.approval(entry)]) }
    id = upload.call
    expect(batch.verify(id, reader: reader, public_key: public_key)).to eq([entry])
    updated = described_class.new(**policy.merge(versions: versions.merge("positions" => "2")))
    result = updated.verify(id, reader: reader, public_key: public_key).first
    expect(result["files"].keys).to eq(%w[text summary])
    files["text"] = "new"
    expect { upload.call }.to raise_error(ArgumentError)
  end
end
