---
lat:
  mode: explanation
---

# PipelineProgress mechanics

Why PipelineProgress requires onCancelRun instead of a default DELETE fallback.

## Why pickedBillId is threaded through to PipelineTerminalAlerts

What the Run pipeline button will send as `bill_id`, passed through to PipelineTerminalAlerts so the failure alert can name what that button covers. Empty means "All Bills".

## Why subscription is optional, with a fallback connection

[[app/frontend/components/admin/creator/BillCreatorPipelineLlm.tsx#BillCreatorPipelineLlm]] shares one subscription with the progress panel and controls.

If nothing is passed — used standalone, or from an older screen — this component opens its own connection instead.

Hooks can't be called conditionally, so even with the parent's connection we still call this — with runId null, so it opens nothing and we ignore its result.

## Why onCancelRun is required, not optional

Asks the shell to cancel; this panel only decides IF the operator meant to (two-tap confirm). Whether that's allowed now, past unsaved edits, is the shell's call — same as RunConflictBanner. See [[docs/explanation/two-tap-confirm-design.md|two-tap-confirm-design.md]] for the shared two-tap hook.

REQUIRED, not optional: an optional prop with a router.delete fallback would let this panel's Cancel button bypass the shell's unsaved-changes check again.

## Why the panel updates via PipelineRunChannel, and how cancel works

Channel events refresh both run props through [[app/frontend/components/admin/creator/pipelineLlmOnlyProps.ts#PIPELINE_LLM_ONLY_PROPS]]. The same props refresh on the backup poll.

Cancelling takes two taps: the first arms a 3-second window, a second tap inside it sends the DELETE.

## Why outbound request traffic follows the displayed run

The Pipeline tab reports legislative source requests, cache hits, and deferred downloads by provider and stage for the displayed run. Provider health and retry time reflect the current provider state.

The rows arrive in `legislation_pipeline_run.request_traffic` through [[app/controllers/concerns/legislation_pipeline_run_sourcing.rb#LegislationPipelineRunSourcing#surfaced_pipeline_run_payload]], so they follow the same run selection and live refreshes as the stage details. A finished run retains its counts, while current provider health helps an operator decide when to retry. Runs with no recorded activity have no Legislative source requests table.

## Why the destructured run fields all have defaults

The first render can omit legacy detail fields. [[pipeline-run-optional-progress-fields#The crash this prevents]] explains why the panel supplies empty lists and hides missing bill counts.

## Why isInFlight uses an allow-list

isInFlightRunStatus uses an allow-list, so an unrecognized status reads as not-running (the safe default) rather than "not terminal, so must be in flight".

## Why cancellable checks the shared non-terminal list

Checks PHASE_52_NON_TERMINAL_STATUSES, not just "queued"/"running" — a stage-named status like fetching_law is still cancellable, and this list keeps client and server agreeing.

## Why isAbandoned is kept in step with RunConflictBanner

Kept in step with RunConflictBanner above it: without this the same screen shows a moving bar over the run the banner calls unfinished.

## Why the active bar and the selected result are separate

[[app/frontend/components/admin/creator/pipeline-progress/PipelineProgressHeader.tsx#PipelineProgressHeader]] keeps a single bar for active work. It stays empty when idle, including when an abandoned run still blocks a new one.

The percentage and stage counts come from [[app/services/legislation_pipeline_progress.rb#LegislationPipelineProgress]]. If a stage has no measured bill count, its source request count and the size of the run show activity. Requests cannot measure the fraction of bills processed, and none of these counts predicts a finish time.

A selected past run keeps its own ID, status, last stage and recorded percentage beside the active result. An abandoned run shows “Abandoned” and its stopping percentage because its saved phase describes work that has stopped. The run selector controls the table, alerts and bill grid. A live run can belong to another locale, so its progress stays separate from those details.

## Why the Cancel button reuses the same endpoint for a live run and an abandoned one

Clearing an abandoned run cancels it and frees the Run button. Only a failed single-bill run offers [[pipeline-terminal-alert-remedy-wording#Why the remedy names Resume/Restart only on a failed single-bill run|Resume and Restart]].
