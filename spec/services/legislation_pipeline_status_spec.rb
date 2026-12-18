# frozen_string_literal: true

require "rails_helper"
require "tmpdir"

RSpec.describe LegislationPipelineStatus do
  self.use_transactional_tests = false

  it "separates live, blocked and failed jobs and uses the freshest heartbeat per role" do
    Dir.mktmpdir("pipeline-status") do |dir|
      config = ActiveRecord::DatabaseConfigurations::HashConfig.new(
        Rails.env, "queue_spec", {adapter: "sqlite3", database: File.join(dir, "queue.sqlite3")}
      )
      ActiveRecord::Tasks::DatabaseTasks.with_temporary_connection(config) do
        ActiveRecord::Tasks::DatabaseTasks.load_schema(config, :ruby, Rails.root.join("db", "queue_schema.rb").to_s)
        now = Time.current
        %w[Worker Dispatcher Supervisor(async)].each do |kind|
          SolidQueue::Process.create!(kind: kind, name: kind, pid: 1, last_heartbeat_at: 10.minutes.ago)
        end
        worker = SolidQueue::Process.create!(kind: "Worker", name: "replacement", pid: 2, last_heartbeat_at: now)
        failed = SolidQueue::Job.enqueue(RunLegislationPipelineJob.new(87))
        claim = SolidQueue::ReadyExecution.claim(["background"], 1, worker.id).first
        claim.failed_with(SolidQueue::Processes::ProcessPrunedError.new("private details"))
        live = SolidQueue::Job.enqueue(RunLegislationPipelineJob.new(13))
        blocked = SolidQueue::Job.enqueue(RunLegislationPipelineJob.new(14))
        ready_queue, pending = described_class.send(:queue_snapshot, [14], now)
        expect(ready_queue.fetch(:other_pipeline_jobs)).to eq([{
          run_id: 13, id: live.id, state: "ready", created_at: live.created_at.utc.iso8601,
          failed_at: nil, failure_kind: nil, blocked_expires_at: nil
        }])
        expect(ready_queue.fetch(:oldest_ready_at)).to be_present
        expect(pending.fetch(14).first.fetch(:state)).to eq("blocked")
        SolidQueue::ReadyExecution.claim(["background"], 1, worker.id)
        SolidQueue::Job.enqueue(RunLegislationPipelineJob.new(189))

        queue, jobs = described_class.send(:queue_snapshot, [87, 13, 14], now)
        expect(queue.fetch(:available)).to be(true)
        expect(queue.fetch(:counts)).to eq(ready: 0, scheduled: 0, failed: 1, claimed: 1, blocked: 2)
        expect(queue.fetch(:roles).keys).to match_array(%w[worker dispatcher scheduler supervisor])
        expect(queue.dig(:roles, "worker")).to eq(last_heartbeat_at: now.utc.iso8601, age_seconds: 0, healthy: true)
        expect(queue.dig(:roles, "dispatcher", :healthy)).to be(false)
        expect(queue.dig(:roles, "scheduler", :healthy)).to be(false)
        expect(queue.dig(:roles, "supervisor", :age_seconds)).to be >= 599
        expect(jobs.keys).to match_array([87, 13, 14])
        expect(jobs.fetch(87).first).to include(id: failed.id, state: "failed", blocked_expires_at: nil,
          failure_kind: "worker_pruned", failed_at: SolidQueue::FailedExecution.find_by!(job_id: failed.id).created_at.utc.iso8601)
        expect(jobs.to_json).not_to include("private details")
        expect(jobs.fetch(13).first).to include(id: live.id, state: "claimed")
        expect(jobs.fetch(14)).to eq([{
          id: blocked.id, state: "blocked", created_at: blocked.created_at.utc.iso8601,
          failed_at: nil, failure_kind: nil, blocked_expires_at: blocked.reload.blocked_execution.expires_at.utc.iso8601
        }])
      end
    end
  end
end
