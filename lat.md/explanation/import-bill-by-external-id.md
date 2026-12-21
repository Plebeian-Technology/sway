---
lat:
  mode: explanation
---

# Import bill by external ID

[[app/services/fetch_bills_service.rb#FetchBillsService#import_bill|FetchBillsService.import_bill]] discovers one upstream bill by external ID and persists its Bill row without creating a pipeline run, leaving artifact downloads to the single-bill run that follows.

## Import one bill without a pipeline run

An explicit resolver and source revision enable [[bill-exchange#Public bill exchange#Import and reuse|verified exchange reuse]] before upstream discovery. Without a match, normal discovery continues.

Single-bill pipeline runs require an existing Bill row, so importing a new bill populates that row first instead of changing every pipeline caller to accept a run without a bill.

[[app/services/fetch_bills_service.rb#FetchBillsService#initialize|FetchBillsService#initialize]] accepts an optional `sway_locale:` keyword with `run:` defaulting to `nil`, allowing adapter selection and connection construction to resolve the caller's locale directly. Because [[app/services/fetch_bills_service.rb#FetchBillsService#import_bill|FetchBillsService.import_bill]] creates no `LegislationPipelineRun` or `PipelineRunBill` rows and writes no `metadata.json` or PDF files, an import that finds nothing leaves the database and artifact tree untouched. Metadata from upstream supplies the canonical `external_id` matched case-insensitively before [[app/services/fetch_bills_service.rb#FetchBillsService#upsert_metadata_bill|FetchBillsService#upsert_metadata_bill]] delegates to [[app/services/legislation_ingestion_service.rb#LegislationIngestionService#upsert_bill_payload|LegislationIngestionService#upsert_bill_payload]] so duplicate updates and archived-bill skips behave the same as full discovery.

## Legistar one-matter lookup

[[app/services/legislation/adapters/generic_legislation_adapter.rb#GenericLegislationAdapter#legistar_metadata_for|GenericLegislationAdapter#legistar_metadata_for]] queries Legistar for a single matter by `MatterFile` so imports avoid full discovery and reach older bills without writing disk files.

Ordinary Legistar discovery in [[app/services/legislation/adapters/generic_legislation_adapter.rb#GenericLegislationAdapter#discover_legistar|GenericLegislationAdapter#discover_legistar]] scans only the previous and current calendar years, fetches attachments for every matter in that window, and filters through a pipeline run's bill. Extracting the single-matter query from [[app/services/legislation/adapters/generic_legislation_adapter.rb#GenericLegislationAdapter#repair_missing_metadata|GenericLegislationAdapter#repair_missing_metadata]] into [[app/services/legislation/adapters/generic_legislation_adapter.rb#GenericLegislationAdapter#legistar_metadata_for|GenericLegislationAdapter#legistar_metadata_for]] lets both callers share the `MatterFile eq '<segment>'` filter and [[app/services/legislation/adapters/generic_legislation_adapter.rb#GenericLegislationAdapter#build_legistar_metadata|GenericLegislationAdapter#build_legistar_metadata]] while keeping disk writes and error swallowing inside `repair_missing_metadata`. For Legistar locales, [[app/services/fetch_bills_service.rb#FetchBillsService#import_bill|FetchBillsService#import_bill]] calls `legistar_metadata_for`, returns `nil` when no matter matches, and wraps [[app/services/legistar/client.rb#Error|Legistar::Client::Error]] in `BillProcessingError` so [[app/jobs/import_bill_and_run_pipeline_job.rb#ImportBillAndRunPipelineJob|ImportBillAndRunPipelineJob]] logs and surfaces failures uniformly.

## Not-found error signal

[[app/services/bill_not_found_error.rb#BillNotFoundError|BillNotFoundError]] subclasses `BillProcessingError` so an upstream 404 or 400 signals absence to single-bill import without breaking existing pipeline error rescues.

[[app/services/legislation/adapters/generic_legislation_adapter.rb#GenericLegislationAdapter#fetch_congress_bill_detail|GenericLegislationAdapter#fetch_congress_bill_detail]] raises [[app/services/bill_not_found_error.rb#BillNotFoundError|BillNotFoundError]] on HTTP 404 or HTTP 400 while raising plain `BillProcessingError` on other non-success statuses. [[app/services/fetch_bills_service.rb#FetchBillsService#import_bill|FetchBillsService.import_bill]] rescues only `BillNotFoundError` to return `nil`, letting transport errors, server errors, and missing-sponsor `IngestionError` propagate to the caller.

## Maryland empty detail pages

[[app/services/legislation/adapters/generic_legislation_adapter.rb#GenericLegislationAdapter#parse_html_details_page|GenericLegislationAdapter#parse_html_details_page]] returns `nil` when an HTML page lacks both a PDF link and a `.bill-title` element so unknown Maryland IDs create no Bill row.

Maryland General Assembly detail routes can answer HTTP 200 with a generic shell page when an external ID does not exist, and previously a fallback heading produced a synthetic Bill record. Returning `nil` from [[app/services/legislation/adapters/generic_legislation_adapter.rb#GenericLegislationAdapter#parse_html_details_page|GenericLegislationAdapter#parse_html_details_page]] causes [[app/services/legislation/adapters/generic_legislation_adapter.rb#GenericLegislationAdapter#discover_single_html_bill|GenericLegislationAdapter#discover_single_html_bill]] to return an empty list while preserving fallback PDF path construction whenever a `.bill-title` element is present.

## Background import job and failure reporting

Cold upstream bill lookups can take over two minutes, so [[app/jobs/import_bill_and_run_pipeline_job.rb#ImportBillAndRunPipelineJob#perform|ImportBillAndRunPipelineJob#perform]] runs the import off the request thread before starting a single-bill pipeline run.

[[app/jobs/import_bill_and_run_pipeline_job.rb#ImportBillAndRunPipelineJob|ImportBillAndRunPipelineJob]] holds [[app/services/pipeline_locale_lock.rb#PipelineLocaleLock#with_locale|PipelineLocaleLock.with_locale]] with `wait: false` around [[app/services/fetch_bills_service.rb#FetchBillsService#import_bill|FetchBillsService.import_bill]] so imports cannot collide with session archiving or an in-flight pipeline, then releases the lock before admitting a `LegislationPipelineRun` inside a `requires_new` transaction mirroring [[app/controllers/bills_controller.rb#BillsController#enqueue_pipeline_run!|enqueue_pipeline_run!]]. A background job outlives the originating request, so missing bills, busy locks, active-run collisions, and upstream or ingestion exceptions record failures through [[app/services/pipeline_activity_logger.rb#PipelineActivityLogger#log_ingestion_failure!|PipelineActivityLogger.log_ingestion_failure!]] for the Bill Creator activity log, while transport, processing, and ingestion errors re-raise without retries so Sentry captures them.

The network lookup participates in [[pipeline-request-traffic#Counting network attempts|the shared provider gate]] before the run is admitted.

An exact match or alias can appear between queueing and execution. The job applies the same [[run-pipeline-request-contract#External bill ID|stored bill lookup]] inside the locale lock, using a live match directly and recording archived or ambiguous matches in the activity log.
