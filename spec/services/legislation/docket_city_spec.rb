# frozen_string_literal: true

require "rails_helper"

RSpec.describe Legislation::DocketCity do
  include ActiveSupport::Testing::TimeHelpers

  subject(:client) { described_class.new(jurisdiction: "md/baltimore", client: "baltimore") }

  url = "https://www.docketcity.com/api/v1/jurisdictions/md/baltimore/legislation"
  gateway = "https://baltimore.legistar.com/Gateway.aspx?M=L&ID="
  row = {"file_no" => "26-0072R", "title" => "Informational Hearing", "type" => "City Council Resolution",
         "status" => "In Committee", "intro_date" => "2026-12-10", "source_url" => "#{gateway}10757"}.freeze

  it "reuses only a complete numbered catalog for an hour" do
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    request = stub_request(:get, "#{url}?limit=200&page=1").to_return(
      {body: "invalid"}, {body: {results: [row]}.to_json}
    )
    expect { client.matters }.to raise_error(described_class::Error)
    expect(client.matters.first.fetch("MatterFile")).to eq("26-0072R")
    expect(described_class.new(jurisdiction: "md/baltimore", client: "baltimore").matters.first.fetch("MatterFile")).to eq("26-0072R")
    expect(request).to have_been_requested.twice
    travel 61.minutes do
      client.matters
      expect(request).to have_been_requested.times(3)
    end
  end

  it "shares a complete catalog without extending the source's expiry" do
    allow(Legislation::SharedBillAssets).to receive(:enabled?).and_return(true)
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    source = stub_request(:get, "#{url}?limit=200&page=1").to_return(body: {results: [row]}.to_json)
    entries = {}
    allow(Legislation::SharedBillAssets).to receive(:fetch) do |key:, ttl:, validate:, on_hit:, **, &load|
      # @type var load: ^() -> String
      bytes, checked_at = entries[key]
      if bytes && Time.current.to_i - checked_at < ttl && validate.call(bytes)
        on_hit.call(checked_at)
        bytes
      else
        load.call.tap { |data| entries[key] = [data, Time.current.to_i] if validate.call(data) }
      end
    end

    expected = client.matters
    travel 50.minutes do
      Rails.cache.clear
      expect(client.matters).to eq(expected)
      expect(source).to have_been_requested.once
    end
    travel 61.minutes do
      expect(client.matters).to eq(expected)
      expect(source).to have_been_requested.twice
    end
  end

  it "rejects shared catalog rows with mismatched tenants or invalid identities and dates" do
    allow(Legislation::SharedBillAssets).to receive(:enabled?).and_return(true)
    expect(Legislation::SharedBillAssets).to receive(:fetch) do |validate:, **, &load|
      # @type var load: ^() -> String
      [[], [row.merge("source_url" => gateway.sub("baltimore", "annapolismd") + "10757")],
        [row.merge("title" => "")], [row.merge("intro_date" => "2026-02-30")],
        [row, row.merge("source_url" => "#{gateway}10756")]].each do |rows|
        expect(validate.call(rows.to_json)).to be(false)
      end
      load.call
    end
    stub_request(:get, "#{url}?limit=200&page=1").to_return(body: {results: [row]}.to_json)

    expect(client.matters.first.fetch("MatterId")).to eq(10757)
  end

  it "shares only the optional slug and passage date accepted by the catalog parser" do
    allow(Legislation::SharedBillAssets).to receive(:enabled?).and_return(true)
    accepted = row.merge("slug" => "26-0072r", "passed_date" => "2026-12-21")
    second = row.merge("file_no" => "26-0071R", "source_url" => "#{gateway}10756")
    third = row.merge("file_no" => "26-0070R", "source_url" => "#{gateway}10755")
    rows = [
      accepted,
      second.merge("slug" => {"path" => "private"}, "passed_date" => "2026-02-30"),
      third.merge("slug" => "https://example.test/bill?token=example", "passed_date" => ["2026-12-21"])
    ]
    stub_request(:get, "#{url}?limit=200&page=1").to_return(body: {results: rows}.to_json)
    expect(Legislation::SharedBillAssets).to receive(:fetch) do |validate:, **, &load|
      # @type var load: ^() -> String
      bytes = load.call
      expect(JSON.parse(bytes)).to eq([accepted, second, third])
      expect(validate.call(bytes)).to be(true)
      bytes
    end

    valid, *invalid = client.matters
    expect(valid).to include("DocketCitySlug" => "26-0072r", "DocketCityPassedDate" => "2026-12-21")
    invalid.each { |matter| expect(matter.keys).not_to include("DocketCitySlug", "DocketCityPassedDate") }
  end

  it "isolates catalogs by jurisdiction and configured Gateway client" do
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    annapolis = described_class.new(jurisdiction: "md/annapolis", client: "annapolismd")
    ordinance = row.merge("file_no" => "O-20-26", "source_url" => "#{gateway.sub("baltimore", "annapolismd")}100")
    stub_request(:get, "#{url}?limit=200&page=1").to_return(body: {results: [row]}.to_json)
    stub_request(:get, "#{url.sub("baltimore", "annapolis")}?limit=200&page=1").to_return(body: {results: [ordinance]}.to_json)

    expect(client.matters.first.fetch("MatterFile")).to eq("26-0072R")
    expect(annapolis.matters.first.fetch("MatterFile")).to eq("O-20-26")
    mismatched = described_class.new(jurisdiction: "md/annapolis", client: "baltimore")
    expect { mismatched.matters }.to raise_error(described_class::Error, /matter URL/)
  end

  it "rejects invalid tenant and catalog paths before fetching" do
    ["", "md/../foreign", "md/city?limit=1", "//another.host", "md/city/extra"].each do |path|
      expect { described_class.new(jurisdiction: path, client: "city") }.to raise_error(ArgumentError)
    end
    expect { described_class.new(jurisdiction: "md/city", client: "city.example") }.to raise_error(ArgumentError)
  end

  it "keeps a safe detail slug and ignores invalid detail paths" do
    ["o-20-26", "../other", nil].each do |slug|
      stub_request(:get, "#{url}?limit=200&page=1").to_return(body: {results: [row.merge("slug" => slug)]}.to_json)
      expect(client.matters.first["DocketCitySlug"]).to eq((slug == "o-20-26") ? slug : nil)
    end
  end

  it "reads the detail page only at the configured jurisdiction" do
    stub_request(:get, "https://www.docketcity.com/md/baltimore/legislation/26-0001").to_return(body: "<html>Bill</html>")
    expect(client.legislation_page("26-0001")).to eq("<html>Bill</html>")
  end

  it "rejects unsafe slugs and raises on redirects and transport failures" do
    expect { client.legislation_page("../outside") }.to raise_error(described_class::Error)
    request = stub_request(:get, "https://www.docketcity.com/md/baltimore/legislation/26-0001")
    request.to_return(status: 302, headers: {"Location" => "https://example.org/other"}).then.to_timeout
    expect { client.legislation_page("26-0001") }.to raise_error(described_class::Error, /302/)
    expect { client.legislation_page("26-0001") }.to raise_error(described_class::Error, /failed/)
  end

  it "maps Baltimore Legistar identities and fields, ignoring records with no file number" do
    stub_request(:get, "#{url}?limit=200&page=1").to_return(body: {results: [row, row.merge("file_no" => nil)]}.to_json)
    expect(client.matters).to eq([{
      "MatterId" => 10757, "MatterFile" => "26-0072R", "MatterTitle" => "Informational Hearing",
      "MatterTypeName" => "City Council Resolution", "MatterStatusName" => "In Committee",
      "MatterIntroDate" => "2026-12-10"
    }])
  end

  it "checks the deadline before each request and counts unnumbered rows toward the page size" do
    stub_const("Legislation::DocketCity::PAGE_SIZE", 2)
    stub_request(:get, "#{url}?limit=2&page=1").to_return(body: {results: [row, row.merge("file_no" => nil)]}.to_json)
    stub_request(:get, "#{url}?limit=2&page=2").to_return(body: {results: [row.merge("file_no" => "26-0071R", "source_url" => "#{gateway}10756")]}.to_json)
    checks = 0
    matters = client.matters { checks += 1 }
    expect(checks).to eq(2)
    expect(matters.pluck("MatterId")).to eq([10757, 10756])
  end

  it "propagates deadline errors before sending a request" do
    expect { client.matters { raise Timeout::Error } }.to raise_error(Timeout::Error)
  end

  it "fails instead of returning a truncated list at the page cap" do
    stub_const("Legislation::DocketCity::MAX_PAGES", 1)
    stub_const("Legislation::DocketCity::PAGE_SIZE", 1)
    stub_request(:get, "#{url}?limit=1&page=1").to_return(body: {results: [row]}.to_json)
    expect { client.matters }.to raise_error(described_class::Error)
  end

  it "rejects mismatched gateways and invalid matter IDs" do
    [nil, "#{gateway}0", "#{gateway}1&ID=2", "#{gateway}2147483648", "#{gateway}23junk",
      "#{gateway.sub("baltimore", "another")}1", "#{gateway.sub("https", "http")}1",
      "#{gateway.sub("M=L", "M=E")}1"].each do |source|
      stub_request(:get, "#{url}?limit=200&page=1").to_return(body: {results: [row.merge("source_url" => source)]}.to_json)
      expect { client.matters }.to raise_error(described_class::Error)
    end
  end

  it "rejects malformed, empty or duplicate data" do
    ["<html>", "[]", "{}", {results: {}}.to_json, {results: []}.to_json, {results: [nil]}.to_json,
      {results: [row, row]}.to_json, {results: [row.except("title")]}.to_json,
      {results: [row.merge("intro_date" => "2026-02-30")]}.to_json].each do |body|
      stub_request(:get, "#{url}?limit=200&page=1").to_return(body: body)
      expect { client.matters }.to raise_error(described_class::Error)
    end
  end

  it "rejects a file number assigned to different matter IDs" do
    stub_request(:get, "#{url}?limit=200&page=1").to_return(body: {results: [row, row.merge("source_url" => "#{gateway}10756")]}.to_json)
    expect { client.matters }.to raise_error(described_class::Error)
  end

  it "rejects conflicting file numbers regardless of padding and case across pages" do
    stub_const("Legislation::DocketCity::PAGE_SIZE", 1)
    duplicate = row.merge("file_no" => " 26-0072r ", "source_url" => "#{gateway}10756")
    stub_request(:get, "#{url}?limit=1&page=1").to_return(body: {results: [row]}.to_json)
    stub_request(:get, "#{url}?limit=1&page=2").to_return(body: {results: [duplicate]}.to_json)
    expect { client.matters }.to raise_error(described_class::Error, /Duplicate DocketCity file number/)
  end

  it "rejects oversized dates as feed errors" do
    stub_request(:get, "#{url}?limit=200&page=1").to_return(body: {results: [row.merge("intro_date" => "1" * 500)]}.to_json)
    expect { client.matters }.to raise_error(described_class::Error)
  end

  it "retries a dropped proxy connection on the same page" do
    request = stub_request(:get, "#{url}?limit=200&page=1")
      .to_raise(EOFError).then.to_return(body: {results: [row]}.to_json)

    expect(client.matters.first.fetch("MatterFile")).to eq("26-0072R")
    expect(request).to have_been_requested.twice
  end

  it "stops after three failed connections" do
    request = stub_request(:get, "#{url}?limit=200&page=1").to_raise(EOFError)

    expect { client.matters }.to raise_error(described_class::Error, /ConnectionFailed/)
    expect(request).to have_been_requested.times(3)
  end

  it "rejects HTTP and transport failures" do
    limited = stub_request(:get, "#{url}?limit=200&page=1").to_return(status: 429)
    expect { client.matters }.to raise_error(described_class::Error, /429/)
    expect(limited).to have_been_requested.once
    stub_request(:get, "#{url}?limit=200&page=1").to_timeout
    expect { client.matters }.to raise_error(described_class::Error)
  end
end
