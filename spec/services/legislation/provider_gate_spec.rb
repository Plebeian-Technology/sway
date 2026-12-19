# frozen_string_literal: true

require "rails_helper"
require "tmpdir"

module ProviderGateSpecHelpers
  def new_gate
    Legislation::ProviderGate.new(directory: @directory, clock: -> { @now }, sleeper: ->(seconds) { @now += seconds }, jitter: -> { 0.25 })
  end

  def provider_response(status, retry_after: nil)
    headers = Faraday::Utils::Headers.new
    headers["Retry-After"] = retry_after if retry_after
    Faraday::Response.new(Faraday::Env.from(status: status, response_headers: headers))
  end
end

RSpec.describe Legislation::ProviderGate do
  # @type self: ProviderGateSpecContext
  include ProviderGateSpecHelpers

  around do |example|
    Dir.mktmpdir do |directory|
      @directory = Pathname(directory)
      example.run
    end
  end

  before { @now = Time.utc(2026, 12, 12, 12) }

  let(:gate) { new_gate }

  it "shares request pacing across gate instances and keeps providers independent" do
    first_start = @now
    ok = provider_response(200)
    expect(gate.call(:congress) { ok }).to equal(ok)

    new_gate.call(:open_states) do
      expect(@now).to eq(first_start)
      ok
    end

    new_gate.call(:congress) do
      expect(@now).to eq(first_start + 1.25)
      ok
    end
  end

  it "allows a request to start immediately after a long in-flight request ends" do
    first_start = @now
    gate.call(:congress) do
      @now += 2
      provider_response(200)
    end

    gate.call(:congress) do
      expect(@now).to eq(first_start + 2)
      provider_response(200)
    end
  end

  it "paces Legistar outside tracked runs even after a transient failure" do
    first_start = @now
    gate.call(:legistar) { provider_response(503) }
    new_gate.call(:legistar) do
      expect(@now).to eq(first_start + 5.25)
      provider_response(200)
    end
    expect(described_class).to receive(:call).with("legistar", gateway: false).and_call_original
    stub_request(:get, "https://webapi.legistar.com/test").to_return(status: 200)
    with_app_config(:legislation, legistar_enabled: true) { Sway::FaradayStack.legistar.get("/test") }
  end

  it "stores a provider whose identifier is a hostname" do
    gate.call("api.congress.gov") { provider_response(401) }

    expect(new_gate.status("api.congress.gov")).to eq(health: "paused", retry_at: (@now + 15.minutes).iso8601)
  end

  [401, 403, 429].each do |status|
    it "immediately pauses on #{status} without another request" do
      retry_at = @now + 15.minutes
      expect(gate.call(:congress) { provider_response(status) }.status).to eq(status)

      expect(new_gate.status(:congress)).to eq(health: "paused", retry_at: retry_at.iso8601)
      expect { new_gate.call(:congress) { raise "request sent during pause" } }
        .to raise_error(described_class::Deferred)
      expect(new_gate.status(:open_states)).to eq(health: "healthy", retry_at: nil)
    end
  end

  it "honors Retry-After expressed in seconds" do
    retry_at = @now + 45
    gate.call(:congress) { provider_response(429, retry_after: "45") }

    expect(gate.status(:congress)).to eq(health: "paused", retry_at: retry_at.iso8601)
  end

  it "shares pacing and rate limits across Gateway and other Legistar requests" do
    first_start = @now
    gate.call(:legistar, gateway: true) { provider_response(401, retry_after: "2") }
    expect(gate.status(:legistar)).to eq(health: "healthy", retry_at: nil)
    expect { new_gate.call(:legistar, gateway: true) { raise "Gateway request sent during pause" } }
      .to raise_error(described_class::Deferred)

    new_gate.call(:legistar) do
      expect(@now).to eq(first_start + 5.25)
      provider_response(200)
    end
    @now += 1
    new_gate.call(:legistar, gateway: true) { provider_response(429, retry_after: "45") }

    expect(gate.status(:legistar)).to eq(health: "paused", retry_at: (@now + 45).iso8601)
    expect { gate.call(:legistar) { raise "request sent during shared pause" } }.to raise_error(described_class::Deferred)
  end

  it "honors Retry-After expressed as an HTTP date on a transient response" do
    retry_at = @now + 2.hours
    gate.call(:congress) { provider_response(503, retry_after: retry_at.httpdate) }

    expect(gate.status(:congress)).to eq(health: "paused", retry_at: retry_at.iso8601)
  end

  it "falls back to the cooldown when Retry-After is malformed" do
    retry_at = @now + 15.minutes
    gate.call(:congress) { provider_response(429, retry_after: "10 seconds") }

    expect(gate.status(:congress)).to eq(health: "paused", retry_at: retry_at.iso8601)
  end

  it "opens for 15 minutes after three consecutive transient failures" do
    gate.call(:congress) { provider_response(503) }
    error = Faraday::ConnectionFailed.new("connection reset")
    expect { new_gate.call(:congress) { raise error } }.to raise_error { |raised| expect(raised).to equal(error) }
    expect(gate.status(:congress)).to eq(health: "healthy", retry_at: nil)
    new_gate.call(:congress) { provider_response(408) }

    expect(gate.status(:congress)).to eq(health: "paused", retry_at: (@now + 15.minutes).iso8601)
  end

  it "shares exponential backoff from the end of a failure and resets it after a response" do
    first_start = @now
    expect do
      gate.call(:congress) do
        @now += 30
        raise Faraday::TimeoutError
      end
    end.to raise_error(Faraday::TimeoutError)

    @now += 0.5
    new_gate.call(:congress) do
      expect(@now).to eq(first_start + 32.25)
      provider_response(503)
    end

    new_gate.call(:congress) do
      expect(@now).to eq(first_start + 36.5)
      provider_response(200)
    end

    new_gate.call(:congress) do
      expect(@now).to eq(first_start + 37.75)
      provider_response(503)
    end

    new_gate.call(:congress) do
      expect(@now).to eq(first_start + 40)
      provider_response(200)
    end
  end

  it "clears the failure streak when a request reaches a responsive provider" do
    2.times { gate.call(:congress) { provider_response(503) } }
    gate.call(:congress) { provider_response(404) }
    2.times { gate.call(:congress) { provider_response(503) } }

    expect(gate.status(:congress)).to eq(health: "healthy", retry_at: nil)
  end

  it "closes after a successful probe" do
    gate.call(:congress) { provider_response(429, retry_after: "2") }
    @now += 2

    expect(gate.status(:congress)).to eq(health: "probe_due", retry_at: @now.iso8601)
    new_gate.call(:congress) { provider_response(200) }
    expect(gate.status(:congress)).to eq(health: "healthy", retry_at: nil)
  end

  it "reopens immediately when a probe encounters a transient failure" do
    gate.call(:congress) { provider_response(429, retry_after: "2") }
    @now += 2

    new_gate.call(:congress) { provider_response(503) }
    expect(gate.status(:congress)).to eq(health: "paused", retry_at: (@now + 15.minutes).iso8601)
  end

  it "shares the probe lock and its resulting cooldown across processes" do
    gate.call(:congress) { provider_response(429, retry_after: "2") }
    @now += 2

    IO.pipe do |entered, signal|
      IO.pipe do |release, finish|
        pid = fork do
          entered.close
          finish.close
          new_gate.call(:congress) do
            signal.write("1")
            release.read(1)
            provider_response(503)
          end
        end

        signal.close
        release.close
        begin
          expect(entered.wait_readable(5)).to be_truthy
          expect(entered.read(1)).to eq("1")
          File.open(@directory.join("congress.lock")) do |lock|
            expect(lock.flock(File::LOCK_EX | File::LOCK_NB)).to be(false)
          end
          expect(gate.status(:congress)).to eq(health: "probe_due", retry_at: @now.iso8601)
        ensure
          finish.close
          Process.wait(pid)
        end
      end
    end

    expect { gate.call(:congress) { raise "second probe sent" } }.to raise_error(described_class::Deferred)
  end

  it "passes through class-level calls in the test environment" do
    blocked = provider_response(403)
    expect(described_class.call(:congress) { blocked }).to equal(blocked)
    expect(described_class.status(:congress)).to eq(health: "healthy", retry_at: nil)
  end
end
