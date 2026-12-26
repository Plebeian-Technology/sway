# frozen_string_literal: true

require "rails_helper"

RSpec.describe Legislation::Traffic do
  let(:url) { "https://webapi.legistar.com/v1/baltimore/Matters/9/Attachments" }

  it "groups fully qualified hostnames with their undotted provider" do
    expect(described_class.provider("WebAPI.Legistar.com.")).to eq("legistar")
    expect(described_class.provider("Baltimore.Legistar1.com.")).to eq("legistar")
    expect(described_class.provider("www.DocketCity.com.")).to eq("docket_city")
    expect(described_class.provider("MGALEG.Maryland.gov.")).to eq("mgaleg.maryland.gov")
  end

  it "identifies anonymous Legistar reads in both cities without changing other providers" do
    with_env("BALTIMORE_LEGISTAR_TOKEN" => nil) do
      %w[baltimore annapolismd].each do |tenant|
        request = stub_request(:get, "https://webapi.legistar.com/v1/#{tenant}/Matters")
          .with(headers: {"User-Agent" => "Sway/1.0 (+https://sway.vote)"}).to_return(body: "[]")
        expect(Legistar::Client.new(client: tenant).matters).to eq([])
        expect(request).to have_been_requested.once
      end
    end
    other = "https://legistar.com.example.org/Matters"
    stub_request(:get, other).with(headers: {"User-Agent" => "Other/1"})
    Sway::FaradayStack.plain.get(other, nil, {"User-Agent" => "Other/1"})
  end

  it "counts physical attempts and shares successful lookups across stages only within one run" do
    pipeline = create(:legislation_pipeline_run)
    stub_request(:get, url).to_return({status: 503}, {body: '[{"id":9}]'})
    described_class.track(pipeline) do |traffic|
      traffic.stage = "fetch-bills"
      Legistar::Client.new.matter_attachments(9).first.clear
      traffic.stage = "fetch-hearings"
      expect(Legistar::Client.new.matter_attachments(9)).to eq([{"id" => 9}])
      described_class.defer_download("legistar")
    end
    expect(described_class.rows(pipeline)).to contain_exactly(
      include(provider: "legistar", stage: "fetch-bills", requests: 2, cache_hits: 0, deferred_downloads: 0),
      include(provider: "legistar", stage: "fetch-hearings", requests: 0, cache_hits: 1, deferred_downloads: 1)
    )
    Legistar::Client.new.matter_attachments(9)
    expect(a_request(:get, url)).to have_been_made.times(3)
  end

  it "stops repeat attempts across jobs and records the paused source even before sending" do
    Dir.mktmpdir do |dir|
      gate = Legislation::ProviderGate.new(directory: Pathname.new(dir))
      allow(Legislation::ProviderGate).to(receive(:call) do |provider, gateway:, &block|
        # @type var block: ^() -> Faraday::Response
        gate.call(provider, gateway: gateway, &block)
      end)
      allow(Legislation::ProviderGate).to receive(:status) { |provider| gate.status(provider) }
      request = stub_request(:get, url).to_return(status: 429, headers: {"Retry-After" => "90"})
      first = create(:legislation_pipeline_run)
      second = create(:legislation_pipeline_run)
      described_class.track(first) { expect(Sway::FaradayStack.legistar.get(url).status).to eq(429) }
      described_class.track(second) do
        expect { Sway::FaradayStack.legistar.get(url) }.to raise_error(Legislation::ProviderGate::Deferred)
        expect { Sway::FaradayStack.legistar.get("https://baltimore.legistar1.com/a.pdf") }
          .to raise_error(Legislation::ProviderGate::Deferred)
      end
      expect(request).to have_been_requested.once
      expect(described_class.rows(first)).to contain_exactly(include(health: "paused", requests: 1))
      expect(described_class.rows(second)).to contain_exactly(include(health: "paused", requests: 0, deferred_downloads: 1))
    end
  end

  it "isolates a Gateway denial from official API and PDF requests" do
    Dir.mktmpdir do |dir|
      now = Time.current.utc
      gate = Legislation::ProviderGate.new(directory: Pathname.new(dir), clock: -> { now }, sleeper: ->(seconds) { now += seconds })
      allow(Legislation::ProviderGate).to(receive(:call) do |provider, gateway:, &block|
        # @type var block: ^() -> Faraday::Response
        gate.call(provider, gateway: gateway, &block)
      end)
      allow(Legislation::ProviderGate).to receive(:status) { |provider| gate.status(provider) }
      identity = {"User-Agent" => "Sway/1.0 (+https://sway.vote)"}
      gateway = stub_request(:head, "https://baltimore.legistar.com/Gateway.aspx")
        .with(query: hash_including({}), headers: identity).to_return(status: 403)
      api = stub_request(:get, url).to_return(body: "[]")
      pdf = stub_request(:get, "https://baltimore.legistar1.com/a.pdf").with(headers: identity).to_return(body: "%PDF-1.4 mock")
      pipeline = create(:legislation_pipeline_run)

      described_class.track(pipeline) do
        resolver = Legistar::DetailUrlResolver.new
        expect(resolver.resolve(9)).to be_nil
        expect(Legistar::Client.new.matter_attachments(9)).to eq([])
        expect(Sway::FaradayStack.legistar_attachment.get("https://baltimore.legistar1.com/a.pdf").status).to eq(200)
        expect(resolver.resolve(10)).to be_nil
      end

      expect(gateway).to have_been_requested.once
      expect(api).to have_been_requested.once
      expect(pdf).to have_been_requested.once
      expect(described_class.rows(pipeline)).to contain_exactly(include(health: "healthy", requests: 3))
    end
  end

  it "shares event details between bills without caching unsuccessful requests" do
    pipeline = create(:legislation_pipeline_run)
    event = stub_request(:get, "https://webapi.legistar.com/v1/baltimore/Events/42")
      .to_return({status: 404}, {body: '{"EventId":42}'})
    described_class.track(pipeline) do
      expect { Legistar::Client.new.get("Events/42") }.to raise_error(Legistar::Client::HttpError)
      2.times { expect(Legistar::Client.new.get("Events/42")).to eq({"EventId" => 42}) }
    end
    expect(event).to have_been_requested.twice
  end

  it "distinguishes a paused download from a request and cleans up after exceptions" do
    pipeline = create(:legislation_pipeline_run)
    allow(Legislation::ProviderGate).to receive(:call).and_raise(Legislation::ProviderGate::Deferred)
    expect do
      described_class.track(pipeline) do |traffic|
        traffic.stage = "fetch-hearings"
        Sway::FaradayStack.plain.get("https://files.example.org/bill.pdf")
      end
    end.to raise_error(Legislation::ProviderGate::Deferred)
    expect(described_class.current).to be_nil
    expect(described_class.rows(pipeline)).to contain_exactly(
      include(provider: "files.example.org", requests: 0, deferred_downloads: 1)
    )
  end
end
