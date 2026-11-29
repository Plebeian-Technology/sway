---
lat:
  mode: explanation
---

# Why /pipeline_runs' rows go through a whitelisting serializer

The old `.map(&:attributes)` dump on the pipeline runs index handed over every database column, including `error_message`, `parent_run_id`, and the whole `cached_full_breakdown` blob.

The old `.map(&:attributes)` dump on the pipeline runs index handed over every database column, including `error_message`, `parent_run_id`, and the whole `cached_full_breakdown` blob — none of which the admin index page needs, and some of which is internal bookkeeping that should never reach the browser. The index now goes through a serializer that only returns an allow-listed set of fields.

`remote_run_id` IS included, on purpose, despite looking like the same kind of internal id the whitelist otherwise excludes: it names the WebSocket stream in `PipelineRunChannel` — a random uuid with nothing personal in it, on an admin-only page — which the index page subscribes to so the list updates itself. It earns its place on the allow list; the genuinely internal columns stay off it.

`stage_durations` IS also included on the allow list: an ordered array of `{stage_name, status, duration_seconds}` derived from preloaded `pipeline_run_stages` rows so the admin index displays per-stage runtimes without exposing per-stage `error_message`, `output_summary`, or bill-ID bookkeeping columns.
