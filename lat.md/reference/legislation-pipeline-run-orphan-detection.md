---
lat:
  mode: reference
---

# LegislationPipelineRun orphan detection

An orphan is a row that has sat in `queued` or `running` status for over 4 hours (`ORPHAN_AGE_THRESHOLD`) with no matching unfinished Solid Queue job.

- Operators can permanently delete orphans through [[app/controllers/pipeline_runs_controller.rb#PipelineRunsController#destroy_orphans]].

## How this differs from the stale-run sweep

Orphan deletion checks the creation time. The [[legislation-pipeline#Runs, resume and restart#Stuck runs require evidence of abandonment|stale-run sweep]] checks the last update and preserves the run record.

## The three checks

`#orphan?` returns `true` only when a run passes all three checks:

1. `status` is `queued` or `running`.
2. the row is older than the 4-hour threshold.
3. no matching job has a null `finished_at`. An unfinished job with a failed execution still blocks deletion.

## The Solid Queue job lookup

`.solid_queue_job_exists_for?` is the shared query behind check 3.

- Solid Queue stores each job's `active_job.serialize` output in the `arguments` column as a JSON blob; `$.arguments[0]` is the `run_id` passed to `RunLegislationPipelineJob#perform`. Extracting that exact field avoids the false positives a `LIKE '%<run_id>%'` substring match would produce.

- [[app/models/legislation_pipeline_run.rb#LegislationPipelineRun#solid_queue_job_exists_for?]] checks the queue database in one query. A lookup error protects the run from both deletion and automatic failure.

## Abandoned runs: a second, separate check

`#abandoned?` is a different question from `#orphan?`, checked on `updated_at` rather than `created_at`: a run that finished five stages and stopped in the sixth is old but was working recently.

- Its own threshold, `ABANDONED_AFTER` (also 4 hours), is `RunLegislationPipelineJob`'s own lock duration, not `ORPHAN_AGE_THRESHOLD`.

- `abandoned_candidates` is not merged with `orphan_age_candidates`: that scope covers `queued` and `running` only, and callers delete the row. `abandoned_candidates` covers every `PHASE_52_NON_TERMINAL_STATES` status, and callers close it instead. The run that motivated this scope had sat open 477 hours in `summarizing`.

- [[app/models/legislation_pipeline_run.rb#LegislationPipelineRun#abandoned?]] requires four hours since both the last run update and the latest failure of a matching unfinished job. A live summary batch protects the run.
- The lookup excludes only jobs whose failed execution was recorded at or before the cutoff. A second unfinished job without a failure still protects the run, as does a retry once Solid Queue removes its failure record.
