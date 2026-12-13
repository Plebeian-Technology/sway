# frozen_string_literal: true

require "net/http"

# @lat: [[pipeline-request-traffic#Private HTTP proxy]]
class LegislationProxyStatus
  Snapshot = Struct.new(:state, :exit_id, :ipv4, :ipv6, :verified_at_4, :verified_at_6,
    :established, :rejected, :started_at, :last_established_at, :last_rejected_at)

  def self.call
    origin = Sway::FaradayStack.legislation_proxy
    return Snapshot.new(state: "disabled") unless origin

    uri = URI.parse(origin)
    client = Net::HTTP.new(uri.hostname.to_s, uri.port.to_i, nil)
    client.open_timeout = 1
    client.read_timeout = 2
    client.max_retries = 0
    response = client.get("/status")
    return Snapshot.new(state: "unavailable") unless response.code == "200"

    data = JSON.parse(response.body)
    return Snapshot.new(state: "unavailable") unless valid?(data)

    Snapshot.new(**data.slice(*Snapshot.members.map(&:to_s)).symbolize_keys)
  rescue ArgumentError, IOError, SystemCallError, SocketError, Timeout::Error, Net::HTTPBadResponse, JSON::ParserError
    Snapshot.new(state: "unavailable")
  end

  def self.valid?(data)
    return false unless data.is_a?(Hash) && %w[online blocked].include?(data["state"])
    return false unless %w[established rejected started_at].all? { |key| data[key].is_a?(Integer) && data[key] >= 0 }
    return false if data["state"] == "online" && !data["exit_id"].is_a?(String)
    return false unless %w[exit_id ipv4 ipv6].all? { |key| data[key].nil? || data[key].is_a?(String) }

    %w[verified_at_4 verified_at_6 last_established_at last_rejected_at].all? do |key|
      data[key].nil? || data[key].is_a?(Integer)
    end
  end
end
