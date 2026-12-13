# frozen_string_literal: true

require "rails_helper"
require_relative "../../deploy/egress/guard"

RSpec.describe EgressGuard do
  # @type self: EgressGuardSpecContext
  subject(:guard) { described_class.new("auto:any", cache: cache) }

  let(:cache) { Tempfile.create.tap(&:close).path }
  let(:state) do
    {"BackendState" => "Running", "ExitNodeStatus" => {"ID" => "ordinary", "Online" => true, "TailscaleIPs" => ["100.70.1.1/32"]}}
  end

  before do
    allow(guard).to receive(:tailscale).with("debug", "prefs").and_return({"RouteAll" => false})
    allow(guard).to receive(:tailscale).with("status", "--json", "--peers=false").and_return(state)
    allow(guard).to receive(:address).with(4, false).and_return("8.8.8.8")
    allow(guard).to receive(:address).with(4, true).and_return("1.1.1.1")
  end

  after { FileUtils.rm_f([cache, "#{cache}.metrics", "#{cache}.lock", "#{cache}.verify.lock"]) }

  it "reports only the current exit's verified addresses without probing or counting reads" do
    guard.verify!(4)
    expect(guard).not_to receive(:address)
    output = StringIO.new
    guard.serve(StringIO.new("GET /status HTTP/1.1\r\n\r\n"), output)
    response = output.string.split("\r\n\r\n", 2)
    headers = response.fetch(0)
    body = response.fetch(1)
    expect(headers).to include("200 OK", "Cache-Control: no-store")
    expect(JSON.parse(body)).to include("state" => "online", "exit_id" => "ordinary", "ipv4" => "1.1.1.1",
      "verified_at_4" => be_a(Integer), "established" => 0, "rejected" => 0)
    expect(output.string + File.read(cache)).not_to include("8.8.8.8")
    state["ExitNodeStatus"]["ID"] = "other"
    expect(guard.status).to include("ipv4" => nil, "verified_at_4" => nil)
    state["ExitNodeStatus"]["Online"] = false
    expect(guard.status).to include("state" => "blocked", "exit_id" => nil, "ipv4" => nil)
  end

  it "reports the last verified address during an in-flight refresh for the same online exit" do
    guard.verify!(4)
    verified_at = guard.status.fetch("verified_at_4")
    started = Queue.new
    finish = Queue.new
    allow(guard).to receive(:now).and_return(guard.now + 600)
    allow(guard).to receive(:address).with(4, false) do
      started << true
      finish.pop
      raise Net::ReadTimeout
    end
    worker = Thread.new do
      guard.verify!(4)
    rescue Net::ReadTimeout
      nil
    end
    Timeout.timeout(2) do
      started.pop
      expect(guard.status).to include("ipv4" => "1.1.1.1", "verified_at_4" => verified_at)
      state["ExitNodeStatus"]["ID"] = "other"
      expect(guard.status).to include("ipv4" => nil, "verified_at_4" => nil)
      state["ExitNodeStatus"]["Online"] = false
      expect(guard.status).to include("state" => "blocked", "ipv4" => nil)
      expect(guard).to have_received(:address).exactly(3).times
    end
  ensure
    finish&.push(true)
    worker&.value
  end

  it "counts malformed CONNECT attempts but skips empty probes and other methods" do
    ["", "GET http://example.test/ HTTP/1.1\r\n\r\n", "CONNECTING\r\n\r\n",
      "CONNECT example.test:80 HTTP/1.1\r\n\r\n", "CONNECT example.test:443"].each do |request|
      expect { guard.serve(StringIO.new(request), StringIO.new) }.to raise_error(EgressGuard::Blocked)
    end
    expect(guard.status).to include("rejected" => 2, "established" => 0)
  end

  it "counts concurrent rejected attempts across workers" do
    Array.new(8) do
      Thread.new do
        worker = described_class.new("auto:any", cache: cache)
        worker.serve(StringIO.new("CONNECT example.test:80 HTTP/1.1\r\n\r\n"), StringIO.new)
      rescue EgressGuard::Blocked
        nil
      end
    end.each(&:value)
    expect(guard.status).to include("rejected" => 8, "last_rejected_at" => be_a(Integer), "established" => 0)
  end

  it "uses direct TLS and the loopback proxy explicitly for both address families" do
    client = described_class.new("auto:any", cache: cache)
    allow(Net::HTTP).to receive(:new).and_call_original
    {4 => ["api.ipify.org", "8.8.8.8"], 6 => ["api6.ipify.org", "2606:4700::1111"]}.each do |family, (host, value)|
      stub_request(:get, "https://#{host}/").to_return(body: value)
      expect(client.address(family, false)).to eq(value)
      expect(client.address(family, true)).to eq(value)
      expect(Net::HTTP).to have_received(:new).with(host, 443, nil, 8081)
      expect(Net::HTTP).to have_received(:new).with(host, 443, "127.0.0.1", 8081)
    end
  end

  it "opens the tunnel to the verified address family and keeps unverified traffic off the upstream socket" do
    proxy, remote = Socket.pair(:UNIX, :STREAM, 0)
    allow(TCPSocket).to receive(:new).with("127.0.0.1", 8081).and_return(proxy)
    remote.write("HTTP/1.1 200 OK\r\n\r\n")
    input = StringIO.new("CONNECT 1.1.1.1:443 HTTP/1.1\r\nHost: ignored.test\r\n\r\n")
    expect(guard.connect(input)).to eq(proxy)
    expect(remote.read_nonblock(512)).to eq("CONNECT 1.1.1.1:443 HTTP/1.1\r\nHost: 1.1.1.1:443\r\n\r\n")
    expect(guard).to have_received(:address).with(4, true)
  ensure
    proxy&.close
    remote&.close
  end

  it "closes failed connections and retries the next verified IPv4 address" do
    first, failed = Socket.pair(:UNIX, :STREAM, 0)
    second, remote = Socket.pair(:UNIX, :STREAM, 0)
    allow(Addrinfo).to receive(:getaddrinfo).and_return([Addrinfo.tcp("8.8.8.8", 443), Addrinfo.tcp("1.1.1.1", 443)])
    allow(TCPSocket).to receive(:new).with("127.0.0.1", 8081).and_return(first, second)
    failed.write("HTTP/1.1 500 Error\r\n\r\n")
    remote.write("HTTP/1.1 200 OK\r\n\r\n")
    expect(guard.connect(StringIO.new("CONNECT example.test:443 HTTP/1.1\r\n\r\n"))).to eq(second)
    expect(first.closed?).to be(true)
    expect(remote.read_nonblock(512)).to start_with("CONNECT 1.1.1.1:443 ")
  ensure
    first&.close
    failed&.close
    second&.close
    remote&.close
  end

  it "verifies IPv6 separately after IPv4 verification times out" do
    proxy, remote = Socket.pair(:UNIX, :STREAM, 0)
    allow(Addrinfo).to receive(:getaddrinfo).and_return([
      Addrinfo.tcp("2606:4700::1111", 443), Addrinfo.tcp("8.8.8.8", 443), Addrinfo.tcp("1.1.1.1", 443)
    ])
    allow(guard).to receive(:address).with(4, true).and_raise(Net::ReadTimeout)
    allow(guard).to receive(:address).with(6, false).and_return("2001:4860::1")
    allow(guard).to receive(:address).with(6, true).and_return("2606:4700::1")
    expect(TCPSocket).to receive(:new).once.with("127.0.0.1", 8081).and_return(proxy)
    remote.write("HTTP/1.1 200 OK\r\n\r\n")
    expect(guard.connect(StringIO.new("CONNECT example.test:443 HTTP/1.1\r\n\r\n"))).to eq(proxy)
    expect(guard).to have_received(:address).with(4, true)
    expect(guard).to have_received(:address).with(6, true)
    expect(remote.read_nonblock(512)).to start_with("CONNECT [2606:4700::1111]:443 ")
  ensure
    proxy&.close
    remote&.close
  end

  it "ends the worker and closes an idle upstream when the client disconnects" do
    input, client = Socket.pair(:UNIX, :STREAM, 0)
    proxy, remote = Socket.pair(:UNIX, :STREAM, 0)
    allow(guard).to receive(:connect).and_return(proxy)
    worker = Thread.new { guard.serve(input, input) }
    Timeout.timeout(2) do
      expect(client.gets("\r\n\r\n")).to start_with("HTTP/1.1 200 ")
      client.write("abc")
      expect(remote.read(3)).to eq("abc")
      remote.write("xyz")
      expect(client.read(3)).to eq("xyz")
      client.close
      expect(remote.read(1)).to be_nil
      worker.value
      expect(guard.status).to include("established" => 1, "rejected" => 0)
    end
  ensure
    worker&.kill
    input&.close
    client&.close
    proxy&.close
    remote&.close
  end

  it "relays an established tunnel while another worker holds the counter lock" do
    input, client = Socket.pair(:UNIX, :STREAM, 0)
    proxy, remote = Socket.pair(:UNIX, :STREAM, 0)
    allow(guard).to receive(:connect_family).and_return(proxy)
    allow(guard).to receive(:warn).with("Legislation proxy counters unavailable")
    File.open("#{cache}.lock", "w") do |owner|
      owner.flock(File::LOCK_EX)
      worker = Thread.new { guard.serve(input, input) }
      Timeout.timeout(2) do
        client.write("CONNECT 1.1.1.1:443 HTTP/1.1\r\n\r\n")
        expect(client.gets("\r\n\r\n")).to start_with("HTTP/1.1 200 ")
        client.write("abc")
        expect(remote.read(3)).to eq("abc")
        client.close
        worker.value
      end
      expect(guard).to have_received(:warn).with("Legislation proxy counters unavailable")
    ensure
      worker&.kill
    end
  ensure
    input&.close
    client&.close
    proxy&.close
    remote&.close
  end

  it "does not connect when the selected family cannot be verified" do
    allow(guard).to receive(:address).with(6, false).and_raise(Errno::ENETUNREACH)
    expect(TCPSocket).not_to receive(:new)
    input = StringIO.new("CONNECT [2606:4700::1111]:443 HTTP/1.1\r\n\r\n")
    allow(Addrinfo).to receive(:getaddrinfo).and_return([Addrinfo.tcp("2606:4700::1111", 443)])
    expect { guard.connect(input) }.to raise_error(Errno::ENETUNREACH)
  end

  it "refuses plain HTTP, other ports and local destinations" do
    expect(TCPSocket).not_to receive(:new)
    ["GET http://example.test/", "CONNECT example.test:80", "CONNECT 127.0.0.1:443"].each do |line|
      expect { guard.connect(StringIO.new("#{line} HTTP/1.1\r\n\r\n")) }.to raise_error(EgressGuard::Blocked)
    end
  end

  it "allows ordinary exits and verifies a new exit immediately" do
    2.times { expect(guard.verify!(4)).to eq("ordinary") }
    expect(guard).to have_received(:address).twice
    state["ExitNodeStatus"]["ID"] = "mullvad"
    expect(guard.verify!(4)).to eq("mullvad")
    expect(guard).to have_received(:address).exactly(4).times
  end

  it "rejects a cached exit when subnet routes are enabled or the preference is missing" do
    guard.verify!(4)
    allow(guard).to receive(:tailscale).with("debug", "prefs").and_return({"RouteAll" => true}, {})
    2.times { expect { guard.verify!(4) }.to raise_error(EgressGuard::Blocked) }
    expect(File.read(cache)).to be_empty
  end

  it "leaves another worker's cache intact when waiting for the lock times out" do
    guard.verify!(4)
    File.open("#{cache}.verify.lock", "w") do |owner|
      owner.flock(File::LOCK_EX)
      expect { Timeout.timeout(0.1, Timeout::Error) { guard.verify!(4) } }.to raise_error(Timeout::Error)
      expect(JSON.parse(File.read(cache))).to have_key("4")
    end
  end

  it "retains IPv4 when IPv6 fails on the same exit and discards it on a switch" do
    guard.verify!(4)
    allow(guard).to receive(:address).with(6, false).and_raise(Net::ReadTimeout)
    expect { guard.verify!(6) }.to raise_error(Net::ReadTimeout)
    expect(guard.verify!(4)).to eq("ordinary")
    expect(guard).to have_received(:address).with(4, true).once

    state["ExitNodeStatus"]["ID"] = "mullvad"
    expect { guard.verify!(6) }.to raise_error(Net::ReadTimeout)
    expect(File.read(cache)).to be_empty
  end

  it "blocks the home address and invalid responses" do
    ["8.8.8.8", "127.0.0.1", "bad", "1.1.1.1/32", "::1", "2001:4860::2"].each do |ip|
      allow(guard).to receive(:address).with(4, true).and_return(ip)
      expect { guard.verify!(4) }.to raise_error(EgressGuard::Blocked)
    end
  end

  it "checks IPv6 independently and blocks the same network even with different interface addresses" do
    guard.verify!(4)
    allow(guard).to receive(:address).with(6, false).and_return("2001:4860:0:0::1")
    allow(guard).to receive(:address).with(6, true).and_return("2001:4860::2", "2606:4700::1111")
    expect { guard.verify!(6) }.to raise_error(EgressGuard::Blocked)
    expect(guard.verify!(6)).to eq("ordinary")
  end

  it "does not reuse an expired result when a lookup fails" do
    guard.verify!(4)
    allow(guard).to receive(:now).and_return(guard.now + 600)
    allow(guard).to receive(:address).with(4, false).and_raise(Net::ReadTimeout)
    expect { guard.verify!(4) }.to raise_error(Net::ReadTimeout)
  end

  it "checks live status on cache hits and refuses offline, missing and changing exits" do
    guard.verify!(4)
    state["ExitNodeStatus"]["Online"] = false
    expect { guard.verify!(4) }.to raise_error(EgressGuard::Blocked)
    state["ExitNodeStatus"]["Online"] = true
    allow(guard).to receive(:address).with(4, true).and_return("8.8.8.8")
    expect { guard.verify!(4) }.to raise_error(EgressGuard::Blocked)
    state.delete("ExitNodeStatus")
    expect { guard.verify!(4) }.to raise_error(EgressGuard::Blocked)
  end

  it "requires the configured address in fixed mode" do
    fixed = described_class.new("100.70.1.2", cache: cache)
    allow(fixed).to receive(:tailscale).with("debug", "prefs").and_return({"RouteAll" => false})
    allow(fixed).to receive(:tailscale).with("status", "--json", "--peers=false").and_return(state)
    expect { fixed.verify!(4) }.to raise_error(EgressGuard::Blocked)
    state["ExitNodeStatus"]["TailscaleIPs"] = ["100.70.1.2/32"]
    expect(fixed.exit_id).to eq("ordinary")
  end

  it "refuses an exit switch during verification" do
    allow(guard).to receive(:exit_id).and_return("first", "second")
    expect { guard.verify!(4) }.to raise_error(EgressGuard::Blocked)
    expect(File.read(cache)).to be_empty
  end
end
