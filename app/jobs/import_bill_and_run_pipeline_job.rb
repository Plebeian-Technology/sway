# frozen_string_literal: true

# @lat: [[import-bill-by-external-id#Background import job and failure reporting]]
class ImportBillAndRunPipelineJob < ApplicationJob
  queue_as :background

  def perform(external_id, sway_locale_id, stages, download_missing_assets, actor_id = nil)
    sway_locale = SwayLocale.find_by(id: sway_locale_id)
    if sway_locale.nil?
      SwayLogging.warn(
        "pipeline.import_bill_locale_missing",
        external_id: external_id,
        sway_locale_id: sway_locale_id
      )
      return
    end

    bill = import_under_locale_lock(external_id, sway_locale, actor_id)
    return unless bill

    admit_pipeline_run(bill, external_id, sway_locale, stages, download_missing_assets, actor_id)
  end

  private

  def import_under_locale_lock(external_id, sway_locale, actor_id)
    bill = PipelineLocaleLock.with_locale(sway_locale.id, wait: false) do
      existing = Legislation::PipelineBillLookup.find_by_requested_id(external_id, sway_locale_id: sway_locale.id)
      if existing
        existing unless existing.archived_at
      else
        Legislation::Traffic.track do
          FetchBillsService.import_bill(external_id: external_id, sway_locale: sway_locale)
        end
      end
    end
    return bill if bill

    SwayLogging.warn(
      "pipeline.import_bill_not_found",
      external_id: external_id,
      sway_locale: sway_locale.name
    )
    log_ingestion_failure(external_id, "not found upstream or is archived", actor_id)
    nil
  rescue Legislation::PipelineBillLookup::AmbiguousAlias => e
    log_ingestion_failure(external_id, e.message, actor_id)
    nil
  rescue PipelineLocaleLock::Busy
    log_ingestion_failure(
      external_id,
      "locale is busy with another pipeline or archive operation; try again",
      actor_id
    )
    nil
  rescue Faraday::Error, BillProcessingError, LegislationIngestionService::IngestionError => e
    log_ingestion_failure(external_id, "#{e.class}: #{e.message}", actor_id)
    raise
  end

  def admit_pipeline_run(bill, external_id, sway_locale, stages, download_missing_assets, actor_id)
    # @type var run: LegislationPipelineRun?
    run = nil
    # @type var existing: LegislationPipelineRun?
    existing = nil

    ActiveRecord::Base.transaction(requires_new: true) do
      existing = LegislationPipelineRun.active_any.first
      unless existing
        run = LegislationPipelineRunService.new(
          stages: stages,
          bill: bill,
          sway_locale: sway_locale,
          download_missing_assets: download_missing_assets
        ).call(skip_enqueue: true)
      end
    end

    if existing
      SwayLogging.warn(
        "pipeline.import_bill_run_blocked",
        external_id: external_id,
        bill_id: bill.id,
        blocking_run_id: existing.id
      )
      log_ingestion_failure(
        external_id,
        "imported; pipeline run not started because run ##{existing.id} is active",
        actor_id
      )
      return
    end

    created_run = run #: LegislationPipelineRun
    RunLegislationPipelineJob.perform_later(created_run.id, origin: "fresh")
  end

  def log_ingestion_failure(external_id, error_message, actor_id)
    actor = actor_id ? User.find_by(id: actor_id) : nil
    PipelineActivityLogger.log_ingestion_failure!(
      bill_external_id: external_id.to_s,
      error_message: error_message,
      actor: actor
    )
  end
end
