# frozen_string_literal: true

require "rails_helper"

RSpec.describe Sway::FaradayStack, "legislation HTTP proxy" do
  let(:proxy) { "http://sway-egress:8080" }

  before do
    allow(Sway::Settings.legislation).to receive(:legislation_http_proxy).and_return(proxy)
  end

  it "uses the private proxy for bill, attachment, hearing and law clients outside a tracked run" do
    clients = [
      described_class.legistar, described_class.legistar_attachment, described_class.plain,
      described_class.github, described_class.congress_gov
    ]
    expect(clients.map { |client| client.proxy.uri.to_s }).to all(eq(proxy))
  end

  it "leaves unrelated clients alone even inside a tracked run" do
    Legislation::Traffic.track do
      [described_class.nominatim, described_class.open_states, described_class.brave_search].each do |client|
        expect(client.proxy&.uri&.to_s).not_to eq(proxy)
      end
    end
  end

  it "never retries DocketCity directly if the proxy is unreachable" do
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::NullStore.new)
    expect(Net::HTTP).to receive(:new).exactly(3).times.with("www.docketcity.com", 443, "sway-egress", 8080, nil, nil, nil, false)
      .and_wrap_original do |constructor, *args|
        constructor.call(*args).tap do |http|
          allow(http).to receive(:start).and_raise(Errno::ECONNREFUSED)
        end
      end
    expect { Legislation::DocketCity.new(jurisdiction: "md/baltimore", client: "baltimore").matters }.to raise_error(Legislation::DocketCity::Error, /ConnectionFailed/)
  end

  context "when omitted" do
    let(:proxy) { nil }

    it "keeps the default Faraday proxy behavior" do
      expect(described_class.legistar.proxy).to eq(Faraday.new(url: described_class.legistar.url_prefix.to_s).proxy)
    end
  end

  it "rejects malformed or credential-bearing URLs before dispatch without printing their content" do
    ["bogus", "http://", "https://proxy:8080", "http://user:secret@proxy", "http://proxy/path", "http://proxy:70000"].each do |value|
      allow(Sway::Settings.legislation).to receive(:legislation_http_proxy).and_return(value)
      expect { described_class.legistar }.to raise_error(ArgumentError, "Invalid LEGISLATION_HTTP_PROXY")
    end
  end
end
