# frozen_string_literal: true

# @lat: [[llm-summaries#Batch summarisation#One finalizer for the job and the ingest]]
class PipelineRunFinalizer
  INCOMPLETE_TESTIMONY = "DocketCity provides incomplete hearing coverage. Testimony could not be refreshed."
  MISSING_BILL_TEXT = "DocketCity does not provide bill PDFs. Upload a PDF to extract the missing bill text."

  # @lat: [[llm-summaries#Batch summarisation#One finalizer for the job and the ingest]]
  def self.call(run:, origin: nil)
    run.with_lock do
      if run.can_mark_succeeded?
        report_bills_nothing_ran_for(run, origin)
        failed_bills = count_failed_bills(run)
        deferred_count = count_deferred_hearings(run)
        missing_text_count = count_missing_bill_text(run)
        if failed_bills.positive? || deferred_count.positive? || missing_text_count.positive?
          if deferred_count.positive? || missing_text_count.positive?
            failure = "#{failed_bills} #{"bill".pluralize(failed_bills)} failed." if failed_bills.positive?
            hearing_gap = hearing_coverage_message(run, deferred_count) if deferred_count.positive?
            text_gap = MISSING_BILL_TEXT if missing_text_count.positive?
            run.error_message = [run.error_message.presence, failure, hearing_gap, text_gap].compact.join(" ")
          end
          SwayLogging.info(
            "run_legislation_pipeline.partial",
            run_id: run.id,
            failed_bills: failed_bills,
            deferred_hearings: deferred_count,
            missing_bill_text: missing_text_count,
            total_bills: run.pipeline_run_bills.count
          )
          run.mark_partial!
        else
          run.mark_succeeded!
        end
      elsif LegislationPipelineRun::PHASE_52_NON_TERMINAL_STATES.include?(run.status.to_sym)
        SwayLogging.error(
          "run_legislation_pipeline.non_terminal_at_finalize",
          run_id: run.id,
          status: run.status
        )
        run.update_columns(error_message: "non_terminal_at_finalize: status=#{run.status}")
        run.force_fail! if run.can_force_fail?
      end
    end
  end

  # @lat: [[llm-summaries#Batch summarisation#One finalizer for the job and the ingest]]
  def self.count_deferred_hearings(run)
    run.pipeline_run_bills.where("json_extract(stage_results, '$.fetch_hearings.status') = 'deferred'").count
  end

  def self.incomplete_hearing_message(summary)
    "#{summary || "No DocketCity meetings were recorded in this run."} #{INCOMPLETE_TESTIMONY}"
  end

  def self.hearing_coverage_message(run, deferred_count)
    if run.bill_id.present?
      summary = run.pipeline_run_bills.first&.stage_results&.dig("fetch_hearings", "meeting_summary")
    else
      covered = run.pipeline_run_bills.where("json_extract(stage_results, '$.fetch_hearings.meeting_summary') IS NOT NULL").count
      summary = "DocketCity found meetings for #{covered} of #{deferred_count} #{"bill".pluralize(deferred_count)} checked."
    end
    incomplete_hearing_message(summary)
  end
  private_class_method :hearing_coverage_message

  def self.count_missing_bill_text(run)
    run.pipeline_run_bills.where("json_extract(stage_results, '$.extract_text.reason') = 'docket_city_no_pdf'").count
  end

  def self.count_failed_bills(run)
    failed_clause = RunLegislationPipelineJob::BILL_LEVEL_STAGES
      .map { |stage| "json_extract(stage_results, '$.#{stage}.status') = 'failed'" }
      .join(" OR ")
    run.pipeline_run_bills.where(failed_clause).count
  end

  def self.report_bills_nothing_ran_for(run, origin)
    not_run_bills = count_not_run_bills(run)
    return if not_run_bills.zero?

    SwayLogging.warn(
      "run_legislation_pipeline.bills_not_run",
      run_id: run.id,
      not_run_bills: not_run_bills,
      total_bills: run.pipeline_run_bills.count,
      origin: origin,
      message: "these bills came out of the run with nothing produced — another writer held the " \
        "bill's summary row, or the row was gone. The run itself is not a failure. Resume it to " \
        "come back for them; nothing else does"
    )
  end
  private_class_method :report_bills_nothing_ran_for

  def self.count_not_run_bills(run)
    not_run_clause = RunLegislationPipelineJob::BILL_LEVEL_STAGES
      .map { |stage| "json_extract(stage_results, '$.#{stage}.status') = 'not_run'" }
      .join(" OR ")
    run.pipeline_run_bills.where(not_run_clause).count
  end
end
