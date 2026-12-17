---
lat:
  mode: reference
---

# Stages-to-run algorithm

See also: [[docs/explanation/stages-to-run-history.md|Why stages_to_run reads run.stages]] for the history behind why this reads the operator's selection instead of returning every stage.

- `RunLegislationPipelineJob#stages_to_run` turns the operator's "Stages to run" checkboxes into the actual list of stages to execute.

## What it does

Resolution logic transforming requested stage identifiers into ordered executable pipeline tasks.

- Translates `run.stages` hyphenated keys (`"fetch-bills"`) to internal
  symbols via `Pipeline::StageKeys.to_symbol`. A bogus operator-supplied
  stage raises `KeyError` right here rather than slipping through.
- If `run.download_missing_assets` is `true`, pulls in each selected stage's
  prerequisites via `Pipeline::StageDeps.transitive_closure` (the shared
  helper — this is not reimplemented locally) and unions that with the
  literal selection. Closure minus selection is the auto-included set
  (`Pipeline::Current` carries it forward to the activity logger; see the
  per-stage loop in `#perform`).
- If `run.download_missing_assets` is `false`, uses the literal selection
  as-is. A per-bill stage running without its prerequisite artifact raises
  `BillProcessingError` inside the per-bill loop, which counts toward
  `CONSECUTIVE_FAILURE_BUDGET`.
- Orders the candidate set by `DAG_ORDER`.
- On resume, additionally drops [[resume-stage-history-walk#It walks the whole chain|reusable stage successes]] from the ancestor runs.

## Where the artifact-aware skip lives

[[app/jobs/run_legislation_pipeline_job.rb#RunLegislationPipelineJob#run_bill_level_stage|The per-bill loop]] checks for [[run-legislation-pipeline-job-internals#Inside run_bill_level_stage#When saved output skips a stage|existing output]] on automatically included stages and on every Summarize stage. Other explicitly selected stages bypass this check.
