---
lat:
  mode: reference
---

# Pipeline run timing wire shape

Four pairs carry pipeline run timing to the admin surfaces.

- Three are inside `LegislationPipelineRun#to_builder` — the run-level pair, the stage rows and the per-bill rows — and the fourth is the compact row list the run selector reads. All four state the instant in UTC at second precision.

- One representation across all four is a requirement rather than a tidiness preference. `PipelineTerminalAlerts` feeds the run-level `completed_at` and a stage row's `finished_at` to the same `exactTime()` helper in a single render, and both `RowCells` and the pipeline-runs index print a `started_at` **raw** into a tooltip. A raw `ActiveSupport::TimeWithZone` serializes at millisecond precision, so a mixed payload puts `2026-08-27T20:19:11.123Z` on one row beside `2026-08-27T20:19:11Z` on the next.

## run-level-timing

The run's own `started_at` and `completed_at` are emitted as `&.utc&.iso8601` strings, or null.

- `started_at` is null until the run leaves `queued`; `completed_at` is null until it reaches a terminal status, and is then set once — resume and restart create a new record rather than re-terminating this one.

## Run progress

[[app/services/legislation_pipeline_progress.rb#LegislationPipelineProgress]] supplies the displayed run, active run and [[pipeline-status-api#Pipeline status API|status API]] with the same five fields through [[app/serializers/legislation_pipeline_progress_resource.rb#LegislationPipelineProgressResource]].

- `stages_total` counts distinct selected stages, prerequisites when automatic downloads are enabled, and recorded stages. A resumed run receives credit for planned stages before the stage it reached in [[app/jobs/run_legislation_pipeline_job.rb#RunLegislationPipelineJob#DAG_ORDER|execution order]].
- `stages_completed` counts succeeded and skipped stages. Successful runs receive credit for the whole plan, including historical runs with missing stage rows.
- `current_stage_processed` and `current_stage_total` are null without a known positive total. Fetch bills uses its saved fetch counts. Bill-level stages count bills with a final result for that stage, including skips, deferrals and failures. A pending summary batch earns no credit until a result arrives. Cancellation and failure save bill counts in the active stage within the stop transaction. Older runs use the available bill and result timestamps to exclude later work. If a failed or cancelled run has no current stage, its last stage row with a start time or a failed or succeeded status supplies the stage for the count.
- `percent` weights stages equally and rounds down, including the processed fraction of the unfinished current stage. Queued runs show 0 and successful runs show 100. A partial run reaches 100 when every planned stage finished. Active and interrupted runs stop at 99. Stage durations do not affect the percentage.

## pipeline-run-stage-timing

Each `pipeline_run_stages` row in `LegislationPipelineRun#to_builder` carries exactly six keys:

| Key | Type | Meaning when null |
|---|---|---|
| `stage_name` | string | never null |
| `status` | string | never null |
| `position` | integer | never null |
| `output_summary` | string or null | the stage recorded no summary |
| `started_at` | `&.utc&.iso8601` string or null | the stage has not begun |
| `finished_at` | `&.utc&.iso8601` string or null | the stage has begun but not ended |

- Both timestamps carry the same UTC second-precision representation as the recent-runs row below, for the reason given there.

- A run that failed before any stage began serializes an empty stage list rather than a row with invented times.

## pipeline-run-bills-timing

Each `pipeline_run_bills` row carries `started_at` and `finished_at` in the same `&.utc&.iso8601` form.

- Both are null for a row that has not begun, and `finished_at` alone is null for a row that has begun but not ended. The rest of the row's key set is documented in `docs/reference/legislation-pipeline-run-bills-wire-shape.md`.

## recent-runs-row

`LegislationPipelineRunSourcing#recent_pipeline_runs_summary` serves the run-selector dropdown a newest-first list capped at `RECENT_PIPELINE_RUNS_LIMIT`.

- Each row carries exactly six keys: `id`, `status`, `kind`, `bill_external_id`, `created_at`, `completed_at`.

- `created_at` and `completed_at` are emitted as `&.utc&.iso8601` strings, matching `PipelineRuns::RunSummarySerializer`. Both hashes describe the same `LegislationPipelineRun` fields and both reach the same frontend `Date` parsing, so they state the same instant in the same representation rather than one emitting a raw `ActiveSupport::TimeWithZone` at local offset with millisecond precision and the other a UTC second-precision string.

- `completed_at` is set once, when the run first reaches a terminal status, and is null for a running run. It is correct per run rather than per attempt because resume and restart create a new record rather than re-terminating the existing one.

- This hash is not yet an alba resource. New prop serialization is expected to go through one, and extracting a `RecentPipelineRunResource` with an exact key-set request spec is the intended end state, as part of the wider migration; the key set is pinned meanwhile by the `recent_pipeline_runs` example in `spec/requests/partial_reload_contracts_spec.rb`.
