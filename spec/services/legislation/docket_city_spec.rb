# frozen_string_literal: true

require "rails_helper"

RSpec.describe Legislation::DocketCity do
  include ActiveSupport::Testing::TimeHelpers

  subject(:client) { described_class.new }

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
    expect(described_class.new.matters.first.fetch("MatterFile")).to eq("26-0072R")
    expect(request).to have_been_requested.twice
    travel 61.minutes do
      client.matters
      expect(request).to have_been_requested.times(3)
    end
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

  it "rejects HTTP and transport failures" do
    stub_request(:get, "#{url}?limit=200&page=1").to_return(status: 429)
    expect { client.matters }.to raise_error(described_class::Error, /429/)
    stub_request(:get, "#{url}?limit=200&page=1").to_timeout
    expect { client.matters }.to raise_error(described_class::Error)
  end
end
