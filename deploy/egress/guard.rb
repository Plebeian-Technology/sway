# frozen_string_literal: true

require "ipaddr"
require "json"
require "net/http"
require "openssl"
require "socket"
require "timeout"

# @lat: [[legislation-proxy#Route legislation requests through Tailscale]]
class EgressGuard
  class Blocked < StandardError; end

  TTL = 60
  CONNECT_TIMEOUT = 9
  COUNTER_LOCK_TIMEOUT = 0.1
  PROXY = "127.0.0.1"
  PORT = 8081
  LOOKUP = {4 => "api.ipify.org", 6 => "api6.ipify.org"}.freeze

  def initialize(selector, cache: "/tmp/verified-exit")
    @selector = selector
    @cache = cache
  end

  def tailscale(*args)
    output = IO.popen(%w[timeout 3 tailscale] + args, in: File::NULL, &:read)
    raise Blocked unless $?&.success?
    JSON.parse(output)
  end

  def exit_id
    raise Blocked unless tailscale("debug", "prefs")["RouteAll"] == false
    state = tailscale("status", "--json", "--peers=false")
    node = state["ExitNodeStatus"]
    raise Blocked unless state["BackendState"] == "Running" && node && node["Online"] == true
    raise Blocked unless @selector == "auto:any" || node.fetch("TailscaleIPs").include?("#{@selector}/32")

    id = node.fetch("ID")
    raise Blocked unless id.is_a?(String) && !id.empty?
    id
  end

  def now
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  def address(family, via_proxy)
    client = Net::HTTP.new(LOOKUP.fetch(family), 443, via_proxy ? PROXY : nil, PORT)
    client.use_ssl = true
    client.max_retries = 0
    client.open_timeout = client.read_timeout = 3
    response = client.get("/")
    raise Blocked unless response.code == "200"
    response.body.strip
  end

  def public_ip(value)
    raise Blocked if value.include?("/") || value.include?("%")
    ip = IPAddr.new(value)
    raise Blocked if ip.private? || ip.loopback? || ip.link_local?
    if ip.ipv4?
      raise Blocked if ip.to_i >> 24 == 0 || ip.to_i >> 24 >= 224 || IPAddr.new("100.64.0.0/10").include?(ip)
    elsif !IPAddr.new("2000::/3").include?(ip)
      raise Blocked
    end
    ip
  rescue IPAddr::Error
    raise Blocked
  end

  def cache_exit(expected = nil)
    id = exit_id
    raise Blocked if expected && id != expected
    id
  rescue
    clear_cache
    raise
  end

  def clear_cache
    File.write(@cache, "", perm: 0o600)
  end

  def cache_record
    contents = File.read(@cache)
    return {} if contents.empty?

    JSON.parse(contents) || {}
  rescue Errno::ENOENT
    {}
  end

  def write_record(path, record)
    File.write("#{path}.new", JSON.generate(record), perm: 0o600)
    File.rename("#{path}.new", path)
  end

  def verify!(family)
    File.open("#{@cache}.verify.lock", "w", 0o600) do |lock|
      raise Blocked unless lock.flock(File::LOCK_EX)
      id = cache_exit
      key = family.to_s
      record = cache_record
      unless record["id"] == id
        clear_cache
        record = {"id" => id}
      end
      expires_at = record[key]
      return id if expires_at && expires_at > now

      direct = public_ip(address(family, false))
      routed = public_ip(address(family, true))
      raise Blocked unless [direct, routed].all? { |ip| ip.ipv4? == (family == 4) }
      raise Blocked if direct == routed || (family == 6 && direct.mask(64) == routed.mask(64))
      cache_exit(id)

      write_record(@cache, record.merge(key => now + TTL, "ipv#{key}" => routed.to_s, "verified_at_#{key}" => Time.now.to_i))
      id
    rescue JSON::ParserError
      clear_cache
      raise
    end
  end

  def metrics
    JSON.parse(File.read("#{@cache}.metrics"))
  rescue Errno::ENOENT
    {"started_at" => ENV.fetch("SWAY_PROXY_STARTED_AT") { Time.now.to_i }.to_i,
     "established" => 0, "rejected" => 0, "last_established_at" => nil, "last_rejected_at" => nil}
  end

  def count(event)
    File.open("#{@cache}.lock", "w", 0o600) do |lock|
      deadline = now + COUNTER_LOCK_TIMEOUT
      until lock.flock(File::LOCK_EX | File::LOCK_NB)
        remaining = deadline - now
        raise Timeout::Error unless remaining.positive?
        sleep [remaining, 0.005].min
      end
      data = metrics
      data[event] += 1
      data["last_#{event}_at"] = Time.now.to_i
      write_record("#{@cache}.metrics", data)
    end
  rescue IOError, SystemCallError, JSON::ParserError, Timeout::Error
    warn "Legislation proxy counters unavailable"
  end

  def observations(id)
    return {} unless id
    record = cache_record
    (record["id"] == id) ? record : {}
  rescue JSON::ParserError
    {}
  end

  def status
    id = begin
      exit_id
    rescue Blocked, KeyError, JSON::ParserError, SystemCallError
      nil
    end
    record = observations(id)
    metrics.merge("state" => id ? "online" : "blocked", "exit_id" => id,
      "ipv4" => record["ipv4"], "ipv6" => record["ipv6"],
      "verified_at_4" => record["verified_at_4"], "verified_at_6" => record["verified_at_6"])
  end

  def connect(input)
    deadline = now + CONNECT_TIMEOUT
    header = input.gets("\r\n\r\n", 16_384)
    yield header if block_given?
    raise Blocked unless header&.end_with?("\r\n\r\n")
    match = /\ACONNECT (\[[0-9a-fA-F:]+\]|[a-zA-Z0-9.-]+):443 HTTP\/1\.[01]\r\n/.match(header)
    raise Blocked unless match
    host = match[1].delete_prefix("[").delete_suffix("]")
    addresses = Addrinfo.getaddrinfo(host, 443, :UNSPEC, :STREAM).uniq(&:ip_address)
    families = addresses.partition(&:ipv4?).reject(&:empty?)
    families.each_with_index do |candidates, index|
      remaining = families.length - index
      budget = (deadline - now) / remaining
      raise Blocked unless budget.positive?
      begin
        return Timeout.timeout(budget) { connect_family(candidates, now + budget) }
      rescue Blocked, Timeout::Error, IOError, SystemCallError, SocketError, OpenSSL::SSL::SSLError
        raise if remaining == 1
      end
    end
    raise Blocked
  end

  def connect_family(candidates, deadline)
    id = verify!(candidates.fetch(0).ipv4? ? 4 : 6)
    candidates.each_with_index do |candidate, index|
      budget = (deadline - now) / (candidates.length - index)
      raise Blocked unless budget.positive?
      raise Blocked if index.positive? && exit_id != id
      begin
        return Timeout.timeout(budget) { tunnel(public_ip(candidate.ip_address), id) }
      rescue Blocked, Timeout::Error, IOError, SystemCallError
        raise if index == candidates.length - 1
      end
    end
    raise Blocked
  end

  def tunnel(ip, id)
    target = ip.ipv4? ? "#{ip}:443" : "[#{ip}]:443"
    socket = TCPSocket.new(PROXY, PORT)
    socket.write("CONNECT #{target} HTTP/1.1\r\nHost: #{target}\r\n\r\n")
    response = socket.gets("\r\n\r\n", 16_384)
    established = response&.start_with?("HTTP/1.1 200 ") && response.end_with?("\r\n\r\n") && exit_id == id
    raise Blocked unless established
    socket
  ensure
    socket&.close unless established
  end

  def serve(input, output)
    connect_attempt = false
    socket = Timeout.timeout(CONNECT_TIMEOUT) do
      connect(input) do |header|
        connect_attempt = header&.match?(/\ACONNECT(?:[ \t\r\n]|\z)/)
        next unless header&.end_with?("\r\n\r\n") && header.match?(/\AGET \/status HTTP\/1\.[01]\r\n/)

        body = JSON.generate(status)
        output.write("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nCache-Control: no-store\r\n" \
          "Content-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
        output.flush
        return
      end
    end
    output.write("HTTP/1.1 200 Connection Established\r\n\r\n")
    output.flush
    established = true
    count("established")
    loop do
      IO.select([input, socket]).first.each do |source|
        destination = (source == input) ? socket : output
        destination.write(source.readpartial(16_384))
        destination.flush
      end
    end
  rescue EOFError
    nil
  ensure
    socket&.close
    count("rejected") if connect_attempt && !established
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    EgressGuard.new(ENV.fetch("SWAY_MULLVAD_EXIT_NODE")).serve($stdin, $stdout)
  rescue => e
    warn "Legislation proxy closed connection (#{e.class})"
    exit 1
  end
end
