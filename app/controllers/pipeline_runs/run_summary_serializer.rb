# frozen_string_literal: true

# @lat: [[pipeline-runs-index-only-surface#Why index precomputes bill counts]]
module PipelineRuns
  class RunSummarySerializer
    STAGE_ORDER = LegislationPipelineRun::STAGE_STATUS_TO_DAG_NAME.values.uniq.each_with_index.to_h.freeze

    def self.call(scope)
      scope
        .includes(:bill, :pipeline_run_bills, :pipeline_run_stages)
        .map { |run| serialize(run) }
    end

    def self.serialize(run)
      bills = run.pipeline_run_bills.to_a
      stages = run.pipeline_run_stages.to_a
      bill_external_id = run.bill&.external_id
      {
        id: run.id,
        status: run.status,
        # @lat: [[pipeline-runs-index-only-surface#Why index precomputes bill counts#Why a run's kind reads off bill_id, not bill_external_id]]
        kind: run.bill_id.present? ? "single" : "all_bills",
        bill_id: run.bill_id,
        bill_external_id: bill_external_id,
        # @lat: [[legislation-pipeline-run-remote-run-id-history#Two consumers still needed a value]]
        remote_run_id: run.remote_run_id,
        started_at: run.started_at&.utc&.iso8601,
        completed_at: run.completed_at&.utc&.iso8601,
        current_stage: run.current_stage,
        bills_total: bills.length,
        bills_succeeded: bills.count { |b| b.status == "succeeded" },
        bills_failed: bills.count { |b| b.status == "failed" },
        failing_stage: stages.find { |s| s.status == "failed" }&.stage_name,
        stage_durations: serialize_stage_durations(stages)
      }
    end

    def self.serialize_stage_durations(stages)
      stages
        .sort_by { |stage| STAGE_ORDER.fetch(stage.stage_name, STAGE_ORDER.size) }
        .map do |stage|
          started_at = stage.started_at
          finished_at = stage.finished_at
          duration_seconds = if started_at && finished_at
            (finished_at - started_at).round
          end
          {
            stage_name: stage.stage_name,
            status: stage.status,
            duration_seconds: duration_seconds
          }
        end
    end
    private_class_method :serialize_stage_durations
  end
end
