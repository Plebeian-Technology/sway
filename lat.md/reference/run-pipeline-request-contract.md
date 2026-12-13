---
lat:
  mode: reference
---

# POST /bills/run_pipeline request contract

The parameters an operator can send when starting a pipeline run:

1. The field is called `download_missing_assets` now; the old `refresh`
   field is gone and is silently ignored if a caller still sends it. This
   followed the usual pattern of adding the new column first, moving all
   the reads and writes over, then removing the old one — the same reason
   `LegislationPipelineRun#to_builder` no longer outputs `refresh` at all;
   `download_missing_assets` is the only toggle serialized now.
2. If both fetch stages are selected, the server force-computes
   `download_missing_assets` to `true` regardless — even for a
   hand-written request that sets it to `0`. That decision is made on the
   server, not only in the browser.
3. Seven stage names are accepted rather than five: `fetch-law` and
   `summarize-bill` joined the original list.
4. An optional `bill_external_id` targets one bill by external identifier when `bill_id` is blank.

- See [[docs/reference/stages-to-run-algorithm.md|Stages-to-run algorithm]] for what happens to these stage names once the job runs, and [[docs/explanation/legislation-pipeline-stage-list-naming-and-order.md|Why the pipeline stage list has this name and this order]] for the canonical stage list itself.

## External bill ID

[[app/controllers/bills_controller.rb#BillsController#run_pipeline|BillsController#run_pipeline]] strips `bill_external_id` and delegates lookup to [[app/services/legislation/pipeline_bill_lookup.rb#PipelineBillLookup#find_by_requested_id|PipelineBillLookup]] when `bill_id` is blank.

| Condition | Outcome |
| --- | --- |
| `bill_id` present | Ignores `bill_external_id` and executes standard `bill_id` handling |
| Blank after strip | Ignores `bill_external_id` and executes all-bills handling |
| Missing `sway_locale_id` | Replies with `pipeline` error `"A SwayLocale is required to fetch a bill by external ID."` |
| Unknown `sway_locale_id` | Replies with `pipeline` error `"Selected SwayLocale not found."` |
| `Legislation::Paths.external_id_segment` returns `nil` | Replies with `pipeline` error naming the ID as unusable |
| Empty filtered `stages` | Replies with `pipeline` error `"Select at least one stage."` |
| Locale lookup | Prefers the exact external ID, then accepts a single case-insensitive alias across active and archived bills |
| Multiple case-insensitive aliases and no exact match | Replies with a `pipeline` error asking for the exact spelling |
| Archived match | Replies with a `pipeline` error naming the bill as archived |
| Live match | Sets `target_bill`, recomputes `back_path`, and starts a single-bill run |
| Active run present (`LegislationPipelineRun.active_any`) | Replies via `render_pipeline_duplicate_run` |
| Otherwise | Enqueues [[app/jobs/import_bill_and_run_pipeline_job.rb#ImportBillAndRunPipelineJob]] with `download_missing_assets` forced to `true` and `current_user.id` |
