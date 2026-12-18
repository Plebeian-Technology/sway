# frozen_string_literal: true

require "rails_helper"

RSpec.describe LegislationPipelineProgress do
  include ActiveSupport::Testing::TimeHelpers

  let(:run) { create(:legislation_pipeline_run, stages: %w[fetch-bills summarize-bill], download_missing_assets: false) }

  progress = ->(record) { JSON.parse(record.reload.to_builder.target!).fetch("progress") }

  it "counts prerequisites once and keeps queued runs at zero" do
    run.update!(download_missing_assets: true)
    expect(progress.call(run)).to eq("percent" => 0, "stages_completed" => 0, "stages_total" => 8,
      "current_stage_processed" => nil, "current_stage_total" => nil)
  end

  it "measures persisted results even when a stopped stage has no running row" do
    run.update!(status: "failed", current_stage: "summarize")
    create(:pipeline_run_stage, :succeeded, legislation_pipeline_run: run, stage_name: "fetch_bills")
    create(:pipeline_run_stage, :failed, legislation_pipeline_run: run, stage_name: "summarize")
    %w[succeeded skipped deferred failed not_run awaiting_batch].each do |status|
      create(:pipeline_run_bill, legislation_pipeline_run: run, stage_results: {"summarize" => {"status" => status}})
    end
    create(:pipeline_run_bill, :succeeded, legislation_pipeline_run: run)
    expect(progress.call(run)).to eq("percent" => 85, "stages_completed" => 1, "stages_total" => 2,
      "current_stage_processed" => 5, "current_stage_total" => 7)
  end

  %i[mark_cancelled! force_fail!].each do |stop|
    it "holds progress at #{stop} when a bill result arrives in the same second" do
      run.start_running!
      run.start_summarize!
      first, second = create_list(:pipeline_run_bill, 2, legislation_pipeline_run: run)
      freeze_time do
        PipelineStageResult.record(bill_run: first, stage: :summarize, status: "succeeded")
        run.public_send(stop)
        PipelineStageResult.record(bill_run: second, stage: :summarize, status: "succeeded")
      end

      expect(progress.call(run)).to include("percent" => 25, "current_stage_processed" => 1, "current_stage_total" => 2)
      expect(described_class.new(run, bill_counts: [2, 2]).percent).to eq(25)
    end
  end

  it "excludes late results from a historical stop without saved counts" do
    stopped_at = Time.current
    run.update!(status: "cancelled", current_stage: "summarize", completed_at: stopped_at)
    [stopped_at - 1.minute, stopped_at + 1.minute].each do |at|
      create(:pipeline_run_bill, legislation_pipeline_run: run, created_at: stopped_at - 1.hour,
        stage_results: {"summarize" => {"status" => "succeeded", "at" => at.iso8601}})
    end
    expect(progress.call(run)).to include("percent" => 25, "current_stage_processed" => 1, "current_stage_total" => 2)
  end

  %w[failed cancelled].each do |status|
    it "uses the last reached stage for a legacy #{status} run without a current stage" do
      run.update!(status: status, current_stage: nil, stages: %w[fetch-hearings summarize-bill])
      create(:pipeline_run_stage, :failed, legislation_pipeline_run: run, stage_name: "fetch_hearings", started_at: nil)
      create(:pipeline_run_stage, legislation_pipeline_run: run, stage_name: "summarize")
      create(:pipeline_run_bill, legislation_pipeline_run: run, stage_results: {"fetch_hearings" => {"status" => "succeeded"}})
      create(:pipeline_run_bill, legislation_pipeline_run: run)
      expect(progress.call(run)).to include("percent" => 25, "current_stage_processed" => 1, "current_stage_total" => 2)
    end
  end

  it "gives full credit to a partial run only when every stage finished" do
    run.update!(status: "partial", current_stage: "summarize")
    create(:pipeline_run_stage, :succeeded, legislation_pipeline_run: run, stage_name: "fetch_bills")
    expect(progress.call(run)).to include("percent" => 50)
    create(:pipeline_run_stage, :succeeded, legislation_pipeline_run: run, stage_name: "summarize")
    payload = JSON.parse(run.reload.to_builder.target!)
    expect(payload).to include("status" => "partial", "progress" => include("percent" => 100, "stages_completed" => 2))
  end

  it "uses durable fetch counts only when supplied" do
    run.update!(status: "fetching_bills", current_stage: "fetch_bills")
    stage = create(:pipeline_run_stage, :running, legislation_pipeline_run: run, stage_name: "fetch_bills")
    expect(progress.call(run)).to include("percent" => 0, "current_stage_processed" => nil, "current_stage_total" => nil)
    stage.update!(output_summary: {"fetch_progress" => {"processed" => 4, "total" => 10}})
    expect(progress.call(run)).to include("percent" => 20, "current_stage_processed" => 4, "current_stage_total" => 10)
  end

  it "does not double count a completed current stage between transitions" do
    run.update!(status: "running", current_stage: "summarize")
    create(:pipeline_run_stage, :succeeded, legislation_pipeline_run: run, stage_name: "summarize")
    create(:pipeline_run_bill, legislation_pipeline_run: run, stage_results: {"summarize" => {"status" => "succeeded"}})
    expect(progress.call(run)).to include("percent" => 50, "current_stage_processed" => nil)
  end

  it "counts inherited work before the stage reached by a resumed run" do
    run.update!(origin: "resume", download_missing_assets: true, status: "summarizing", current_stage: "summarize")
    expect(progress.call(run)).to include("percent" => 87, "stages_completed" => 7, "stages_total" => 8)
  end

  it "uses recorded stages when an old run has no stored plan" do
    run.update!(status: "failed", stages: nil, download_missing_assets: true)
    create(:pipeline_run_stage, :succeeded, legislation_pipeline_run: run, stage_name: "fetch_bills")
    create(:pipeline_run_stage, :failed, legislation_pipeline_run: run, stage_name: "fetch_law")
    expect(progress.call(run)).to include("percent" => 50, "stages_completed" => 1, "stages_total" => 2)
  end

  it "reserves full credit for successful runs including legacy records" do
    run.update!(status: "summarizing", current_stage: "summarize")
    create(:pipeline_run_stage, :succeeded, legislation_pipeline_run: run, stage_name: "fetch_bills")
    create(:pipeline_run_bill, legislation_pipeline_run: run, stage_results: {"summarize" => {"status" => "succeeded"}})
    expect(progress.call(run).fetch("percent")).to eq(99)
    run.update!(status: "completed")
    expect(progress.call(run)).to include("percent" => 100, "stages_completed" => 2, "current_stage_total" => nil)
  end
end
