---
lat:
  mode: explanation
---

# Import bill by external ID

[[app/services/fetch_bills_service.rb#FetchBillsService#import_bill|FetchBillsService.import_bill]] discovers one upstream bill by external ID and persists its Bill row without creating a pipeline run, leaving artifact downloads to the single-bill run that follows.

## Import one bill without a pipeline run

Single-bill pipeline runs require an existing Bill row, so importing a new bill populates that row first instead of changing every pipeline caller to accept a run without a bill.

[[app/services/fetch_bills_service.rb#FetchBillsService#initialize|FetchBillsService#initialize]] accepts an optional `sway_locale:` keyword with `run:` defaulting to `nil`, allowing adapter selection and connection construction to resolve the caller's locale directly. Because [[app/services/fetch_bills_service.rb#FetchBillsService#import_bill|FetchBillsService.import_bill]] creates no `LegislationPipelineRun` or `PipelineRunBill` rows and writes no `metadata.json` or PDF files, an import that finds nothing leaves the database and artifact tree untouched. Metadata from upstream supplies the canonical `external_id` matched case-insensitively before [[app/services/fetch_bills_service.rb#FetchBillsService#upsert_metadata_bill|FetchBillsService#upsert_metadata_bill]] delegates to [[app/services/legislation_ingestion_service.rb#LegislationIngestionService#upsert_bill_payload|LegislationIngestionService#upsert_bill_payload]] so duplicate updates and archived-bill skips behave the same as full discovery. [[app/services/fetch_bills_service.rb#FetchBillsService#legistar_retrieval?|FetchBillsService#legistar_retrieval?]] raises `BillProcessingError` for Legistar locales until single-matter Legistar lookup arrives.

## Not-found error signal

[[app/services/bill_not_found_error.rb#BillNotFoundError|BillNotFoundError]] subclasses `BillProcessingError` so an upstream 404 or 400 signals absence to single-bill import without breaking existing pipeline error rescues.

[[app/services/legislation/adapters/generic_legislation_adapter.rb#GenericLegislationAdapter#fetch_congress_bill_detail|GenericLegislationAdapter#fetch_congress_bill_detail]] raises [[app/services/bill_not_found_error.rb#BillNotFoundError|BillNotFoundError]] on HTTP 404 or HTTP 400 while raising plain `BillProcessingError` on other non-success statuses. [[app/services/fetch_bills_service.rb#FetchBillsService#import_bill|FetchBillsService.import_bill]] rescues only `BillNotFoundError` to return `nil`, letting transport errors, server errors, and missing-sponsor `IngestionError` propagate to the caller.

## Maryland empty detail pages

[[app/services/legislation/adapters/generic_legislation_adapter.rb#GenericLegislationAdapter#parse_html_details_page|GenericLegislationAdapter#parse_html_details_page]] returns `nil` when an HTML page lacks both a PDF link and a `.bill-title` element so unknown Maryland IDs create no Bill row.

Maryland General Assembly detail routes can answer HTTP 200 with a generic shell page when an external ID does not exist, and previously a fallback heading produced a synthetic Bill record. Returning `nil` from [[app/services/legislation/adapters/generic_legislation_adapter.rb#GenericLegislationAdapter#parse_html_details_page|GenericLegislationAdapter#parse_html_details_page]] causes [[app/services/legislation/adapters/generic_legislation_adapter.rb#GenericLegislationAdapter#discover_single_html_bill|GenericLegislationAdapter#discover_single_html_bill]] to return an empty list while preserving fallback PDF path construction whenever a `.bill-title` element is present.
