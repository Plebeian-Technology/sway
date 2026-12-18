# Pipeline status API

An admin bearer GET to `/pipeline_runs/status.json` returns a read-only snapshot of all active runs and Solid Queue. [[use-the-sway-api-cli]] covers authentication and invocation.

- `checked_at` and all other timestamps use UTC ISO 8601.
- `active_runs` includes every [[app/models/legislation_pipeline_run.rb#LegislationPipelineRun#ACTIVE_STATUSES|active status]] across locales. Each row has an ID, status, current stage, locale ID, start and update times, bill total, summary counts, [[legislation-pipeline-run-stage-timing-wire-shape#Run progress|progress]] and jobs. The run update time can stay unchanged while individual bills progress.
- `summary_counts` groups bills by their recorded summarize result. A missing result counts as `pending`, including when the stage was never selected.
- `jobs` lists unfinished pipeline jobs matched by exact run ID, including retained failures. Each entry has an ID, state, creation time and nullable `blocked_expires_at`. This expiry makes a blocked job eligible for maintenance. A lock release can wake it earlier. Failed jobs include `failed_at` and `failure_kind` (`worker_pruned`, `process_exited` or `other`). Both are null for other jobs.
- `queue.other_pipeline_jobs` lists ready or claimed pipeline jobs for run IDs outside the active list, including a cancelled run that still holds a slot. It adds `run_id` to the job fields.
- `queue.counts` counts ready, claimed, scheduled, blocked and failed executions across all queues. `oldest_ready_at` is null when none are ready.
- `queue.roles` reports the freshest heartbeat per worker, dispatcher, scheduler and supervisor role, its age in seconds and whether it meets Solid Queue's freshness threshold. Missing roles are unhealthy.
- If the queue cannot be read, `queue.available` is false and counts, roles, other pipeline jobs, oldest ready time and each run's jobs are null. An empty jobs array means the lookup succeeded with no matching unfinished job.
