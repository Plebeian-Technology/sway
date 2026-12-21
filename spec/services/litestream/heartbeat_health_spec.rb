# frozen_string_literal: true

require "rails_helper"

RSpec.describe Litestream::HeartbeatHealth do
  let(:now) { Time.zone.parse("2030-01-01 00:05 UTC") }

  def heartbeat_status(**overrides)
    fields = {checked_at: now, replica_generation: "current", last_replica_txid: 4,
              consecutive_stalls: 0, consecutive_read_failures: 0, consecutive_empty_listings: 0}
    described_class.call(double(**fields.merge(overrides)), generation: "current", now: now, minutes: 30)
  end

  it "caps a legacy override at two minutes and rejects future timestamps" do
    expect(heartbeat_status(checked_at: now - 120)).to eq("ok")
    expect(heartbeat_status(checked_at: now - 121)).to eq("stale")
    expect(heartbeat_status(checked_at: now + 1)).to eq("stale")
  end

  it "requires a current baseline and clean listing" do
    expect(heartbeat_status(replica_generation: nil)).to eq("unhealthy")
    expect(heartbeat_status(replica_generation: "previous")).to eq("unhealthy")
    expect(heartbeat_status(last_replica_txid: nil)).to eq("unhealthy")
    expect(heartbeat_status(consecutive_read_failures: 1)).to eq("unhealthy")
    expect(heartbeat_status(consecutive_empty_listings: 1)).to eq("unhealthy")
    expect(heartbeat_status(consecutive_stalls: 1)).to eq("unhealthy")
  end
end
