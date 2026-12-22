# frozen_string_literal: true

# @lat: [[replication-lag-check-job-design#ReplicationHeartbeat holds exactly one row]]
class ReplicationLagCheckJob < ApplicationJob
  queue_as :background

  include Sentry::Cron::MonitorCheckIns

  # @lat: [[replication-lag-check-job-design#The monitor slug is set by hand]]
  MONITOR_SLUG = "replication-lag-check"
  # @lat: [[replication-lag-check-job-design#The crontab constant must match config/recurring.yml exactly]]
  MONITOR_CRONTAB = "* * * * *"
  # @lat: [[replication-lag-check-job-design#The check-in margin is minutes, not slots or runs]]
  MONITOR_CHECKIN_MARGIN_MINUTES = 1
  MONITOR_MAX_RUNTIME_MINUTES = 1

  MONITOR_CONFIG = Sentry::Cron::MonitorConfig.from_crontab(
    MONITOR_CRONTAB,
    checkin_margin: MONITOR_CHECKIN_MARGIN_MINUTES,
    max_runtime: MONITOR_MAX_RUNTIME_MINUTES
  )

  sentry_monitor_check_ins(
    slug: MONITOR_SLUG,
    monitor_config: MONITOR_CONFIG
  )

  # @lat: [[replication-lag-check-job-design#Why there is no retry_on]]

  # @lat: [[replication-lag-check-job-design#Every alarm string is a frozen constant with no interpolated value]]
  BASELINE_ALARM = "Replica baseline changed or expired. Verify the target and fresh segment progress."
  STALL_ALARM = "Litestream has stopped copying the database. Go to the litestream accessory on the machine serving Sway. Recovery steps: lat.md/how-to/litestream-restore.md"
  READ_FAILURE_ALARM = "Sway cannot list the Litestream segments. Check the monitor's list-only access and private TLS endpoint. Recovery steps: lat.md/how-to/litestream-restore.md"
  EMPTY_LISTING_ALARM = "Sway found no Litestream segment files under the path it was given. Go to SWAY_LITESTREAM_PATH in the deploy config. Recovery steps: lat.md/how-to/litestream-restore.md"
  RECOVERY_MESSAGE = "Litestream is copying the database again. How long it was stopped is on this event. Nothing to do."

  def perform
    now = Time.zone.now
    heartbeat = ReplicationHeartbeat.singleton
    reader = Litestream::ReplicaPosition.new
    previous = heartbeat.replica_generation
    generation = begin
      reader.generation
    rescue ArgumentError, SwayDeployConfig::MissingValue
      previous&.delete_prefix("pending/") || "invalid"
    end
    changed = previous.present? && previous != generation && previous != "pending/#{generation}"
    changed ||= previous.nil? && !heartbeat.last_replica_txid.nil?
    elapsed = heartbeat.checked_at && now - heartbeat.checked_at
    stale = previous.present? && (!elapsed || !elapsed.between?(0, 120))
    if changed || stale
      Sentry.capture_message(BASELINE_ALARM, level: :error)
    elsif heartbeat.consecutive_read_failures >= 2 && elapsed&.between?(0, 109)
      return
    end

    reading = reader.call
    previous_stalled_since = heartbeat.stalled_since
    advanced = reading.position && reading.position.to_i > heartbeat.last_replica_txid.to_i
    heartbeat.last_replica_txid = nil if changed || (stale && advanced)
    decision = build_decision(reading: reading, heartbeat: heartbeat, now: now)
    confirmed = [:healthy, :recovered].include?(decision.outcome)
    marker = confirmed ? generation : "pending/#{generation}"
    write_heartbeat(heartbeat: heartbeat, decision: decision, checked_at: now, marker: marker)
    report(decision: decision, reading: reading, previous_stalled_since: previous_stalled_since)
  end

  private

  def build_decision(reading:, heartbeat:, now:)
    Litestream::ReplicationLagCheck.new(
      status: reading.status,
      position: reading.position,
      previous_position: heartbeat.last_replica_txid,
      consecutive_stalls: heartbeat.consecutive_stalls,
      consecutive_read_failures: heartbeat.consecutive_read_failures,
      consecutive_empty_listings: heartbeat.consecutive_empty_listings,
      stalled_since: heartbeat.stalled_since,
      now: now
    ).call
  end

  # @lat: [[replication-lag-check-job-design#write_heartbeat uses update_columns, never update! or save]]
  def write_heartbeat(heartbeat:, decision:, checked_at:, marker:)
    written = heartbeat.update_columns(
      replica_generation: marker,
      checked_at: checked_at,
      updated_at: checked_at,
      last_replica_txid: decision.last_replica_txid,
      consecutive_stalls: decision.consecutive_stalls,
      consecutive_read_failures: decision.consecutive_read_failures,
      consecutive_empty_listings: decision.consecutive_empty_listings,
      stalled_since: decision.stalled_since
    )
    raise IOError, "Replication heartbeat write failed" unless written
  end

  # @lat: [[replication-lag-check-job-design#The three alarms route to three different machines]]
  def report(decision:, reading:, previous_stalled_since:)
    case decision.outcome
    when :stall
      report_stall(decision: decision, reading: reading) if decision.alarm
    when :read_failure
      report_read_failure(decision: decision, reading: reading) if decision.alarm
    when :empty_listing
      report_empty_listing(decision: decision, reading: reading) if decision.alarm
    when :recovered
      report_recovery(decision: decision, previous_stalled_since: previous_stalled_since)
    end
  end

  def report_stall(decision:, reading:)
    Sentry.capture_message(
      STALL_ALARM,
      level: :error,
      extra: {
        consecutive_stalls: decision.consecutive_stalls,
        last_replica_txid: decision.last_replica_txid,
        stalled_since: decision.stalled_since&.iso8601,
        bucket_name: reading.bucket_name,
        path: reading.path
      }
    )
  end

  # @lat: [[replication-lag-check-job-design#The recovery message's duration lives in extra:, not the text]]
  def report_recovery(decision:, previous_stalled_since:)
    Sentry.capture_message(
      RECOVERY_MESSAGE,
      level: :info,
      extra: {
        stalled_for_seconds: decision.stalled_for_seconds,
        stalled_since: previous_stalled_since&.iso8601,
        last_replica_txid: decision.last_replica_txid
      }
    )
  end

  # @lat: [[replication-lag-check-job-design#The read-failure alarm captures an exception, not a message]]
  def report_read_failure(decision:, reading:)
    Sentry.capture_exception(
      required_error(reading),
      fingerprint: ["litestream-read-failure"],
      extra: {
        alarm: READ_FAILURE_ALARM,
        consecutive_read_failures: decision.consecutive_read_failures,
        bucket_name: reading.bucket_name,
        path: reading.path
      }
    )
  end

  def report_empty_listing(decision:, reading:)
    Sentry.capture_message(
      EMPTY_LISTING_ALARM,
      level: :error,
      extra: {
        consecutive_empty_listings: decision.consecutive_empty_listings,
        bucket_name: reading.bucket_name,
        path: reading.path
      }
    )
  end

  # @lat: [[replication-lag-check-job-design#Why required_error exists]]
  def required_error(reading)
    error = reading.error
    raise ArgumentError, "ReplicationLagCheckJob#report_read_failure requires an error on the reading" if error.nil?

    error #: Exception
  end
end
