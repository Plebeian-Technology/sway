# frozen_string_literal: true

# @lat: [[pipeline-status-api#Pipeline status API]]
class LegislationPipelineStatus
  Snapshot = Data.define(:checked_at, :active_runs, :queue)
  SUMMARY_RESULTS = %w[succeeded skipped not_run failed deferred awaiting_batch].freeze
  ROLES = %w[Worker Dispatcher Scheduler Supervisor].freeze

  def self.call
    now = Time.current
    runs = LegislationPipelineRun.active_any.includes(:pipeline_run_stages).order(id: :desc).to_a
    ids = runs.map(&:id)
    summaries = summary_counts(ids)
    processed = processed_counts(runs)
    queue, jobs = queue_snapshot(ids, now)

    active_runs = runs.map do |run|
      counts = summaries.fetch(run.id, {})
      progress = LegislationPipelineProgress.new(run, bill_counts: [processed.fetch(run.id, 0), counts.values.sum])
      {
        id: run.id, status: run.status, current_stage: run.current_stage,
        sway_locale_id: run.sway_locale_id, started_at: run.started_at&.utc&.iso8601,
        updated_at: run.updated_at.utc.iso8601, bills_total: counts.values.sum,
        progress: LegislationPipelineProgressResource.new(progress).serializable_hash,
        summary_counts: counts, jobs: jobs&.fetch(run.id, [])
      }
    end

    Snapshot.new(checked_at: now.utc.iso8601, active_runs: active_runs, queue: queue)
  end

  def self.processed_counts(runs)
    scope = PipelineRunBill.none
    runs.group_by { |run| LegislationPipelineProgress.current_stage(run) }.each do |stage, group|
      next unless RunLegislationPipelineJob::BILL_LEVEL_STAGES.include?(stage.to_sym)

      matches = PipelineRunBill.where(legislation_pipeline_run_id: group.map(&:id))
        .where("json_extract(stage_results, ?) IN (?)", "$.#{stage}.status", LegislationPipelineProgress::PROCESSED)
      scope = scope.or(matches)
    end
    scope.group(:legislation_pipeline_run_id).count
  end

  def self.summary_counts(ids)
    counts = {} #: Hash[Integer, Hash[String, Integer]]
    PipelineRunBill.where(legislation_pipeline_run_id: ids)
      .group(:legislation_pipeline_run_id, Arel.sql("json_extract(stage_results, '$.summarize.status')"))
      .count.each do |(run_id, status), total|
        results = counts[run_id] ||= {}
        key = if status.nil?
          "pending"
        elsif SUMMARY_RESULTS.include?(status)
          status
        else
          "unknown"
        end
        results[key] = results.fetch(key, 0) + Integer(total)
      end
    counts
  end

  def self.queue_snapshot(ids, now)
    jobs = jobs_by_run(ids)
    queue = {
      other_pipeline_jobs: other_pipeline_jobs(jobs, ids),
      available: true,
      roles: role_health(now),
      oldest_ready_at: SolidQueue::ReadyExecution.order(:created_at).pick(:created_at)&.utc&.iso8601,
      counts: {
        ready: SolidQueue::ReadyExecution.count, claimed: SolidQueue::ClaimedExecution.count,
        scheduled: SolidQueue::ScheduledExecution.count, blocked: SolidQueue::BlockedExecution.count,
        failed: SolidQueue::FailedExecution.count
      }
    }
    [queue, jobs]
  rescue ActiveRecord::ActiveRecordError => e
    SwayLogging.warn("pipeline_status.queue_unavailable: #{e.class}")
    [{available: false, other_pipeline_jobs: nil, roles: nil, oldest_ready_at: nil, counts: nil}, nil]
  end

  def self.role_health(now)
    heartbeats = SolidQueue::Process.group(:kind).maximum(:last_heartbeat_at)
    ROLES.to_h do |role|
      heartbeat = heartbeats.filter_map { |kind, at| at if kind.split("(").first == role }.max
      age = heartbeat && [(now - heartbeat).to_i, 0].max
      [role.downcase, {
        last_heartbeat_at: heartbeat&.utc&.iso8601,
        age_seconds: age, healthy: !age.nil? && age < SolidQueue.process_alive_threshold.to_i
      }]
    end
  end

  def self.jobs_by_run(ids)
    grouped = {} #: Hash[Integer, Array[Hash[Symbol, untyped]]]

    run_id = "json_extract(solid_queue_jobs.arguments, '$.arguments[0]')"
    jobs = SolidQueue::Job.where(class_name: "RunLegislationPipelineJob", finished_at: nil)
      .left_joins(:ready_execution, :claimed_execution, :scheduled_execution, :blocked_execution, :failed_execution)
      .where("#{run_id} IN (?) OR solid_queue_ready_executions.id IS NOT NULL OR solid_queue_claimed_executions.id IS NOT NULL", ids)
      .order(id: :desc)
    state = Arel.sql(<<~SQL)
      CASE
        WHEN solid_queue_claimed_executions.id IS NOT NULL THEN 'claimed'
        WHEN solid_queue_ready_executions.id IS NOT NULL THEN 'ready'
        WHEN solid_queue_scheduled_executions.id IS NOT NULL THEN 'scheduled'
        WHEN solid_queue_blocked_executions.id IS NOT NULL THEN 'blocked'
        WHEN solid_queue_failed_executions.id IS NOT NULL THEN 'failed'
        ELSE 'unknown'
      END
    SQL
    failure = Arel.sql(<<~SQL)
      CASE WHEN solid_queue_failed_executions.id IS NOT NULL THEN
        CASE json_extract(solid_queue_failed_executions.error, '$.exception_class')
          WHEN 'SolidQueue::Processes::ProcessPrunedError' THEN 'worker_pruned'
          WHEN 'SolidQueue::Processes::ProcessExitError' THEN 'process_exited'
          ELSE 'other'
        END
      END
    SQL
    jobs.pluck(Arel.sql(run_id), :id, :created_at, state, SolidQueue::BlockedExecution.arel_table[:expires_at],
      SolidQueue::FailedExecution.arel_table[:created_at], failure)
      .each do |id, job_id, created, status, expires, failed, reason|
        next unless id.is_a?(Integer)

        (grouped[id] ||= []) << {
          id: job_id, state: status, created_at: created.utc.iso8601, blocked_expires_at: expires&.utc&.iso8601,
          failed_at: failed&.utc&.iso8601, failure_kind: reason
        }
      end
    grouped
  end

  def self.other_pipeline_jobs(jobs, ids)
    jobs.except(*ids).flat_map do |id, rows|
      rows.map { |row| row.merge(run_id: id) }
    end
  end

  private_class_method :processed_counts, :summary_counts, :queue_snapshot, :role_health, :jobs_by_run, :other_pipeline_jobs
end
