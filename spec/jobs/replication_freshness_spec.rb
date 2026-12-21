# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReplicationLagCheckJob do
  include ActiveSupport::Testing::TimeHelpers

  let(:start) { Time.zone.parse("2030-01-01 00:00:00") }
  let(:events) { [] }
  let(:client) { double("list only") }
  let(:prefix) { "#{SwayDeployConfig.fetch("SWAY_LITESTREAM_PATH")}/ltx/" }

  before do
    allow(SwayBackupStorage).to receive(:client).with(monitor: true).and_return(client)
    allow(Sentry).to receive(:capture_message) { |text, **| events << [text, Time.current + 45] }
    allow(Sentry).to receive(:capture_exception) { |_, extra:, **| events << [extra.fetch(:alarm), Time.current + 45] }
  end

  def tick(seconds)
    travel_to(start + seconds) { described_class.new.perform }
  end

  def replica_page(position, token = nil)
    objects = position ? [double(key: "#{prefix}0/1-#{position}.ltx", size: 4, last_modified: nil, etag: nil)] : []
    double(contents: objects, is_truncated: !token.nil?, next_continuation_token: token)
  end

  it "missing objects trigger a distinct alarm" do
    allow(client).to receive(:list_objects_v2).and_return(replica_page(nil))
    tick(0)
    tick(60)
    expect(events.map(&:first)).to eq([described_class::EMPTY_LISTING_ALARM])
  end

  it "denied listings alert separately and back off then retry" do
    expect(client).to receive(:list_objects_v2).exactly(3).times.and_raise(IOError, "denied")
    [0, 60, 120, 180].each { |seconds| tick(seconds) }
    expect(events.map(&:first)).to eq([described_class::READ_FAILURE_ALARM] * 2)
  end

  it "stalled writer alert is delivered within budget and resumed progress clears it" do
    allow(client).to receive(:list_objects_v2).and_return(replica_page(1), replica_page(1), replica_page(1), replica_page(2))
    tick(0)
    expect(ReplicationHeartbeat.singleton.checked_at).to eq(start)
    tick(60)
    expect(events).to be_empty
    tick(120)
    expect(events.first).to eq([described_class::STALL_ALARM, start + 165])
    tick(180)
    expect(events.last.first).to eq(described_class::RECOVERY_MESSAGE)
    expect(ReplicationHeartbeat.singleton.consecutive_stalls).to eq(0)
  end

  it "idle application uses committed heartbeat writes and paginated progress" do
    allow(client).to receive(:list_objects_v2).and_return(replica_page(1), replica_page(1, "more"), replica_page(2))
    tick(0)
    tick(60)
    expect(ReplicationHeartbeat.singleton.last_replica_txid).to eq(2)
    expect(events).to be_empty
  end

  it "rollback to another generation alarms and requires fresh forward progress" do
    allow(client).to receive(:list_objects_v2).and_return(replica_page(9), replica_page(1), replica_page(1), replica_page(1), replica_page(2))
    tick(0)
    old = ReplicationHeartbeat.singleton.replica_generation
    allow(SwayDeployConfig).to receive(:backup_s3_endpoint).and_return("https://fixture.invalid")
    tick(60)
    expect(ReplicationHeartbeat.singleton.replica_generation).not_to eq(old)
    expect(events.map(&:first)).to eq([described_class::BASELINE_ALARM])
    tick(120)
    tick(180)
    expect(events.last.first).to eq(described_class::STALL_ALARM)
    tick(240)
    expect(events.last.first).to eq(described_class::RECOVERY_MESSAGE)
  end

  it "reports a stale baseline and retains the high water mark on regression" do
    allow(client).to receive(:list_objects_v2).and_return(replica_page(9), replica_page(1), replica_page(2))
    tick(0)
    tick(181)
    expect(events.first.first).to eq(described_class::BASELINE_ALARM)
    tick(241)
    expect(events.last.first).to eq(described_class::STALL_ALARM)
    expect(ReplicationHeartbeat.singleton.last_replica_txid).to eq(9)
  end

  it "requires another advance after a stale reading even when the listing moved" do
    allow(client).to receive(:list_objects_v2).and_return(replica_page(1), replica_page(1), replica_page(2), replica_page(3))
    tick(0)
    tick(60)
    tick(300)
    expect(events.map(&:first)).to eq([described_class::BASELINE_ALARM])
    expect(ReplicationHeartbeat.singleton.replica_generation).to start_with("pending/")
    tick(360)
    expect(ReplicationHeartbeat.singleton.replica_generation).to eq(Litestream::ReplicaPosition.new.generation)
  end

  it "refuses to count a legacy position as proof for a different backend" do
    ReplicationHeartbeat.singleton.update_columns(last_replica_txid: 99)
    allow(client).to receive(:list_objects_v2).and_return(replica_page(2))
    tick(0)
    expect(events.map(&:first)).to eq([described_class::BASELINE_ALARM])
    expect(ReplicationHeartbeat.singleton.last_replica_txid).to eq(2)
    expect(ReplicationHeartbeat.singleton.replica_generation).to start_with("pending/")
  end

  it "fails the check-in if the commit signal was lost" do
    allow(client).to receive(:list_objects_v2).and_return(replica_page(1))
    row = ReplicationHeartbeat.singleton
    allow(ReplicationHeartbeat).to receive(:singleton).and_return(row)
    allow(row).to receive(:update_columns).and_return(false)
    expect { tick(0) }.to raise_error(IOError)
  end
end
