# frozen_string_literal: true

# @lat: [[legislation-pipeline-run-stage-timing-wire-shape#Run progress]]
class LegislationPipelineProgress
  PROCESSED = %w[succeeded skipped not_run failed deferred].freeze

  attr_reader :percent, :stages_completed, :stages_total, :current_stage_processed, :current_stage_total

  def initialize(run, bill_counts: nil)
    stages = run.pipeline_run_stages.to_a
    keys = Array(run.stages)
    keys = Pipeline::StageDeps.transitive_closure(keys) if run.download_missing_assets
    plan = keys.map { |key| self.class.stage_name(key) } | stages.map { |stage| self.class.stage_name(stage.stage_name) }
    @stages_total = plan.size
    @stages_completed = 0
    @percent = 0
    return if run.status == "queued"

    if LegislationPipelineRun::TERMINAL_SUCCESS_STATUSES.include?(run.status)
      @stages_completed = @stages_total
      @percent = 100
      return
    end

    completed = stages.filter_map do |stage|
      self.class.stage_name(stage.stage_name) if %w[succeeded skipped].include?(stage.status)
    end.uniq
    current = self.class.current_stage(run)
    if run.origin == "resume"
      order = RunLegislationPipelineJob::DAG_ORDER.map(&:to_s)
      position = order.index(current)
      completed |= order.take(position) & plan if position
    end
    @stages_completed = completed.size
    unless completed.include?(current)
      if current == "fetch_bills"
        stage = stages.find { |row| self.class.stage_name(row.stage_name) == current }
        fetch = stage&.output_summary
        counts = fetch["fetch_progress"] if fetch.is_a?(Hash)
        if counts.is_a?(Hash) && counts["processed"].is_a?(Integer) && counts["total"].is_a?(Integer)
          count_progress(counts["processed"], counts["total"])
        end
      elsif RunLegislationPipelineJob::BILL_LEVEL_STAGES.include?(current.to_sym)
        processed, total = bill_counts || results_for(run, current)
        count_progress(processed, total)
      end
    end

    return if @stages_total.zero?

    units = @current_stage_total || 1
    @percent = [100 * (@stages_completed * units + (@current_stage_processed || 0)) / (@stages_total * units), 99].min
  end

  def self.current_stage(run)
    stage_name(LegislationPipelineRun::STAGE_STATUS_TO_DAG_NAME[run.status] || run.current_stage.to_s)
  end

  def self.stage_name(key)
    Pipeline::StageKeys::KEY_TO_SYMBOL.fetch(key, key).to_s
  end

  private

  def count_progress(processed, total)
    return unless total.positive?

    @current_stage_processed = processed.clamp(0, total)
    @current_stage_total = total
  end

  def results_for(run, current)
    bills = run.pipeline_run_bills.to_a
    processed = bills.count { |bill| PROCESSED.include?(bill.stage_results&.dig(current, "status")) }
    [processed, bills.size]
  end
end
