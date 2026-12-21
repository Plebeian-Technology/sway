# frozen_string_literal: true

require_relative "../../../../app/services/legislation/exchange/batch"
require_relative "../../../../app/services/legislation/exchange/resolution"

RSpec.describe Legislation::Exchange::Resolution do
  # @type self: ExchangeResolutionSpecContext
  let(:now) { Time.utc(2030) }
  let(:versions) { {"extract" => "1", "summary" => "2", "positions" => "3"} }
  let(:entry) do
    item = {"verified_at" => now, "revision" => 1, "number" => "A", "versions" => versions,
            "files" => {"text" => "law", "summary" => "draft", "positions" => "public"}}
    item["inputs"] = %w[summary positions].to_h do |kind|
      [kind, Legislation::Exchange::Batch.input_digest(item.except("verified_at"), kind)]
    end
    item
  end
  let(:catalog) { double("catalog", lookup: entry) }

  subject(:resolver) { described_class.new(catalog: catalog, versions: versions, clock: -> { now }) }

  it "invalidates parsed text and diffs when upstream extraction changes" do
    entry["versions"] = versions.merge("extract" => "old", "parse" => "1", "diff" => "1")
    entry["files"].merge!("parsed_text" => "old", "diff" => "old")
    versions.merge!("parse" => "1", "diff" => "1")
    %w[parsed_text diff].each do |kind|
      expect(resolver.fetch(number: "A", kind: kind, revision: 1) { "new" }).to eq("new")
    end
  end

  it "prefers current production artifacts without reading the catalog" do
    expect(catalog).not_to receive(:lookup)
    expect(resolver.fetch(number: "A", kind: "text", revision: 1, production: "edit") { raise }).to eq("edit")
  end

  it "replays without requesting source or generating model results, then misses only changed revisions" do
    calls = []
    2.times do
      %w[text summary positions].each do |kind|
        result = resolver.fetch(number: "A", kind: kind, revision: 1, input_digest: entry["inputs"][kind]) { calls << kind }
        expect(result).to eq(entry["files"][kind])
      end
    end
    expect(calls).to be_empty
    resolver.fetch(number: "A", kind: "text", revision: 2) { calls << "A" }
    expect(calls).to eq(["A"])
  end

  it "hydrates only matching production bills with absent text" do
    locale = double("locale", id: 7)
    session = double("session", id: 42)
    allow(catalog).to receive_messages(locale: locale, session: session)
    entry.merge!("title" => "Title", "source" => "https://official.example/A")
    bill = double("existing", external_version: "1", link: entry["source"], title: entry["title"],
      extracted_text: nil, archived_at: nil, sway_locale_id: 7, legislative_session_id: 42, external_id: "A")
    bill_model = Class.new
    bill_model.define_singleton_method(:find_by) { |**| raise "Unexpected bill lookup" }
    stub_const("Bill", bill_model)
    allow(Bill).to receive(:find_by).with(sway_locale_id: 7, legislative_session_id: 42,
      external_id: "A", archived_at: nil).and_return(bill)
    allow(bill).to receive(:with_lock).and_yield
    expect(bill).to receive(:update_columns).once.with(extracted_text: "law").and_return(true)
    expect(resolver.covered_bill(locale, "A", 1)).to eq(bill)
    allow(bill).to receive(:extracted_text).and_return("reviewed")
    expect(resolver.covered_bill(locale, "A", 1)).to eq(bill)
    expect(resolver.covered_bill(locale, "A", 2)).to be_nil
    allow(bill).to receive(:external_version).and_return(nil)
    expect(resolver.covered_bill(locale, "A", 1)).to be_nil
    expect(resolver.covered_bill(double("other", id: 9), "A", 1)).to be_nil
  end

  it "preserves cooldown failures and never retries a fallback" do
    entry["verified_at"] = now - 86_401
    calls = 0
    expect {
      resolver.fetch(number: "A", kind: "text", revision: 1) do
        calls += 1
        raise "cooldown"
      end
    }.to raise_error("cooldown")
    expect(calls).to eq(1)
  end

  it "rejects wrong digest, old processing version or modified source" do
    digest = entry["inputs"]["summary"]
    lookup = ->(hash) { resolver.fetch(number: "A", kind: "summary", revision: 1, input_digest: hash) { :miss } }
    expect(lookup.call(nil)).to eq(:miss)
    entry["versions"] = versions.merge("summary" => "4")
    expect(lookup.call(digest)).to eq(:miss)
    entry["versions"] = versions
    entry["files"]["text"] = "changed"
    expect(lookup.call(digest)).to eq(:miss)
  end
end
