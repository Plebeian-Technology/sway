# frozen_string_literal: true

require "rails_helper"

RSpec.describe Legislation::BaltimoreReaderApi do
  # @type self: BaltimoreReaderApiSpecContext
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = Pathname(dir)
      with_env("BALTIMORE_LEGISTAR_TOKEN" => nil) do
        with_app_config(:legislation, legistar_enabled: true) { example.run }
      end
    end
  end

  let(:api) { described_class.new(@dir) }
  let(:endpoint) { "https://webapi.legistar.com/v1/baltimore/Matters/10742/Attachments" }
  let(:pdf) { "https://baltimore.legistar1.com/baltimore/attachments/abc.pdf" }
  let(:missing) { {"26-0271" => 10742} }

  it "fetches a matching reader once and skips existing downloads" do
    list = stub_request(:get, endpoint).with(headers: {"User-Agent" => /Sway/}).to_return(body: [
      {"MatterAttachmentName" => "26-0271~1st Reader", "MatterAttachmentHyperlink" => pdf},
      {"MatterAttachmentName" => "26-0272~2nd Reader", "MatterAttachmentHyperlink" => "#{pdf}?different"}
    ].to_json)
    file = stub_request(:get, pdf).to_return(body: "%PDF-1.4\n%%EOF")
    2.times { expect(api.fetch(missing)).to eq({}) }
    expect(@dir.join("26-0271.pdf").binread).to eq("%PDF-1.4\n%%EOF")
    expect(list).to have_been_requested.once
    expect(file).to have_been_requested.once
    expect(@dir.join("26-0271.api.sha256").read).to eq(Digest::SHA256.hexdigest("%PDF-1.4\n%%EOF"))
  end

  it "stages a shared copy of the highest unambiguous reader after checking its official link" do
    shared = class_double("Legislation::SharedBillAssets").as_stubbed_const
    second_reader = pdf.sub("abc.pdf", "def.pdf")
    stub_request(:get, endpoint).to_return(body: [
      {"MatterAttachmentName" => "26-0271~1st Reader", "MatterAttachmentHyperlink" => pdf},
      {"MatterAttachmentName" => "26-0271~2nd Reader", "MatterAttachmentHyperlink" => second_reader}
    ].to_json)
    expect(shared).to receive(:fetch).with(
      kind: "reader",
      key: second_reader,
      ttl: 24.hours.to_i,
      provider: "legistar",
      validate: anything,
      max_bytes: Legistar::AttachmentFetch::MAX_ATTACHMENT_BYTES
    ) do |validate:, **|
      expect(validate.call("<html>denied</html>")).to be false
      expect(validate.call("%PDF-1.7")).to be false
      expect(validate.call("%PDF-1.7\n%%EOF")).to be true
      "%PDF-1.7\n%%EOF"
    end

    expect(api.fetch(missing)).to eq({})
    expect(@dir.join("26-0271.pdf").binread).to eq("%PDF-1.7\n%%EOF")
  end

  it "keeps the API token off attachment requests and stops on a download denial" do
    with_env("BALTIMORE_LEGISTAR_TOKEN" => "test-only") do
      stub_request(:get, endpoint).with(query: {token: "test-only"}).to_return(body: [
        {"MatterAttachmentName" => "26-0271~1st Reader", "MatterAttachmentHyperlink" => pdf}
      ].to_json)
      file = stub_request(:get, pdf).to_return(status: 403)
      expect { api.fetch(missing) }.to raise_error(Legistar::Client::HttpError)
      expect(file).to have_been_requested.once
    end
  end

  it "respects Retry-After even when an outage would normally allow a browser lookup" do
    stub_request(:get, endpoint).to_return(status: 503, headers: {"Retry-After" => "120"})
    gate = Legislation::ProviderGate.new(directory: @dir)
    allow(Legislation::ProviderGate).to receive(:call, &gate.method(:call))
    allow(Legislation::ProviderGate).to receive(:status) { |provider| gate.status(provider) }
    expect { api.fetch(missing) }.to raise_error(Legislation::ProviderGate::Deferred)
  end

  it "stops contacting a failing API after one outage and returns a bounded browser batch" do
    list = stub_request(:get, endpoint).to_return(status: 503)
    many = (1..25).to_h { |i| ["26-0#{270 + i}", 10741 + i] }
    expect(api.fetch(many)).to eq(many.first(described_class::BATCH_LIMIT).to_h)
    expect(list).to have_been_requested.once
  end

  it "sends missing reader links to the browser" do
    stub_request(:get, endpoint).to_return(body: "[]")
    expect(api.fetch(missing)).to eq(missing)
  end

  it "retries truncated API downloads without replacing existing manual inputs" do
    path = @dir.join("26-0271.pdf")
    path.binwrite("%PDF-1.7")
    expect(api.fetch(missing)).to be_empty
    @dir.join("26-0271.api.sha256").write(Digest::SHA256.hexdigest(path.binread))
    stub_request(:get, endpoint).to_return(body: [
      {"MatterAttachmentName" => "26-0271~1st Reader", "MatterAttachmentHyperlink" => pdf}
    ].to_json)
    stub_request(:get, pdf).to_return(body: "%PDF-1.7\n%%EOF")
    expect(api.fetch(missing)).to be_empty
    expect(path.binread).to eq("%PDF-1.7\n%%EOF")
  end

  it "leaves invalid downloads for the browser without marking their provenance" do
    stub_request(:get, endpoint).to_return(body: [
      {"MatterAttachmentName" => "26-0271~1st Reader", "MatterAttachmentHyperlink" => pdf}
    ].to_json)
    stub_request(:get, pdf).to_return(body: "<html>Unavailable</html>")

    expect(api.fetch(missing)).to eq(missing)
    expect(@dir.children).to be_empty
  end

  [401, 403, 429].each do |status|
    it "stops both paths on HTTP #{status}" do
      request = stub_request(:get, endpoint).to_return(status: status)
      expect { api.fetch(missing) }.to raise_error(Legistar::Client::HttpError)
      expect(request).to have_been_requested.once
    end
  end

  it "honors a provider pause before browser fallback" do
    allow(Legislation::ProviderGate).to receive(:status).with("legistar").and_return({health: "paused", retry_at: "later"})
    expect { api.fetch(missing) }.to raise_error(Legislation::ProviderGate::Deferred)
  end
end
