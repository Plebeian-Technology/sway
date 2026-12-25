---
lat:
  mode: explanation
---

# FetchBillsService overview

Explains FetchBillsService's constructor contract, why #call writes database rows as part of a file-fetch stage, its network-failure granularity, and the single-bill scoping filter.

## Why bill_run: stays on the constructor even though this stage never uses it

[[app/services/fetch_bills_service.rb#FetchBillsService#initialize|The constructor]] accepts `bill_run:` to match the other pipeline stages. Discovery runs once for the whole run, so it has no individual bill row to consume.

The parent run identifies the locale and any explicitly targeted bill. [[app/services/fetch_bills_service.rb#FetchBillsService#persist_artifacts|Artifact persistence]] uses that target to distinguish an explicit refresh from bulk reuse.

## Why call is safe to run twice

Safe to run twice: with the same `@run` it finds the `Bill` and `PipelineRunBill` rows that already exist and creates no duplicates.

The database enforces that with unique indexes on `bills(external_id, sway_locale_id)` and on `pipeline_run_bills(legislation_pipeline_run_id, bill_external_id)`.

## Why call writes database rows as part of what looks like a file-fetch stage

Later stages walk the run’s bill rows. [[app/services/fetch_bills_service.rb#FetchBillsService#call_discover|Discovery]] therefore seeds those rows even when a shared catalog supplies the metadata.

[[app/services/fetch_bills_service.rb#FetchBillsService#bill_data_from_metadata|The ingestion payload]] carries the resolved locale, bill number, title, normalized introduction time and any available status, link, sponsor and chamber. [[app/services/legislation_ingestion_service.rb#LegislationIngestionService#apply_bill_attributes|Ingestion]] supplies defaults for missing values.

[[app/services/fetch_bills_service.rb#FetchBillsService#seed_ar_rows|Seeding]] groups bill updates and accepted pipeline rows in one transaction. A failure rolls back that batch. The [[bill-artifact-write-ordering#Bill artifact write ordering|local artifact writes]] follow the transaction, so a disk failure leaves the database rows available for repair.

## Why only a fetch_all_matters failure is fatal to the whole run

Discovery needs a usable list of bills. A failed attachment download leaves one bill available for backfill. If every configured listing source fails, the run fails before seeding any rows from that attempt.

## Direct municipal discovery

[[app/services/legislation/docket_city.rb|DocketCity]] supplies municipal bill discovery and exact imports by default. The same source selection applies to [[hearing-fetch-pipeline#The shape of the per-bill artifact|meeting evidence]].

[[config/sway_locales/baltimore-maryland-united_states.yml|Baltimore]] and [[config/sway_locales/annapolis-maryland-united_states.yml|Annapolis]] declare the DocketCity jurisdiction and Gateway tenant in their legislation and hearing rules. The jurisdiction scopes the catalog and detail paths. The tenant verifies the source URL locally, so a record from another city cannot supply the matter ID. Each catalog cache key includes both identifiers.

[[lib/sway/settings/legislation.rb|LEGISTAR_ENABLED]] defaults to false. While disabled, [[app/services/legislation/traffic_middleware.rb|the Rails transport]] blocks Legistar API, Gateway and attachment hosts even outside a tracked run. Link repair, PDF backfill and final passage lookups wait for access. [[config/deploy.yml|Deployment]] reads `LEGISTAR_ENABLED=true` from the deploy configuration to restore Legistar for all configured municipalities on the next rollout. [[legistar-client-design#Baltimore API access]] covers authentication.

The separate [[baltimore-readers#Recover Baltimore bill text|Baltimore reader command]] enables Legistar for its own fetch process. It uses the stored matter ID to look up attachments and verifies the bill number before import. The running pipeline keeps its configured discovery source.

A proxy can close the connection before the first catalog page arrives. DocketCity retries catalog and detail GETs twice on [[lib/sway/faraday_stack.rb#FaradayStack#TRANSPORT_RETRY_EXCEPTIONS|transport failures]], waiting half a second and then one second. The [[spec/lib/sway/legislation_proxy_spec.rb|proxy contract]] requires the original request and both retries to use the configured proxy even when it refuses the connection. HTTP errors and invalid content end the request immediately.

The Annapolis bill and hearing rules declare `annapolismd` in `jurisdiction`, which both adapters use as the [[jurisdiction-rules#Strict Client Resolution and Fallback Eradication|official API tenant]]. DocketCity uses its own `md/annapolis` catalog path.

The [[app/services/legislation/adapters/generic_legislation_adapter.rb|adapter]] applies the local matter filter and current and previous calendar years for bulk discovery. Exact imports search all years by normalized file number. Both sources can read a [[pipeline-request-traffic#Reusing public records|shared catalog]] before they [[app/services/legislation/adapters/generic_legislation_adapter.rb#GenericLegislationAdapter#with_stored_file_numbers|match file numbers]] against local bills. Each environment resolves its own spelling before writing bill artifacts. A targeted lookup prefers the exact requested spelling, and bulk discovery prefers the upstream spelling. A unique case-insensitive match keeps its stored spelling. Ambiguous aliases are skipped. Archived bills participate in matching, so a new case variant cannot bypass the archive.

[[app/services/fetch_bills_service.rb|Bill fetch]] preserves existing metadata, documents and bill attributes. New provisional records retain their source. Their IDs support sorting and disk replay, while [[hearing-attachment-discovery-internals#Legislation::BillMetadata.matter_id's own validation|official ID lookup]] and [[legislation-fetch-time-budgets#Why repair_missing_metadata asks by name instead of re-running discovery|PDF repair]] require verification.

The [[app/services/legislation/docket_city.rb#DocketCity#optional_iso_date|catalog parser]] accepts valid calendar dates in the optional `passed_date` field. New artifacts store the value as `docket_city_passed_date` because DocketCity can report a date while listing the bill as still in committee. Verified sources supply the bill's vote timestamps and votes.

## Baltimore discovery during outages

With Legistar enabled, Baltimore also declares DocketCity as its fallback for denied, timed out, rate limited, unavailable or unreadable catalog responses.

A rejected shared page triggers a source request. If Legistar returns an unreadable Matters page, discovery discards earlier pages even on HTTP 200. An empty array or a bad query keeps the original source. The [[fetch-bills-service-overview#Direct municipal discovery|same catalog validation]] rejects duplicate matter IDs and normalized file numbers. The newest introduction date in the warning indicates coverage, which can lag behind the official source.

A failed [[pipeline-request-traffic#Reusing public records|recheck of one conflicting bill]] defers that bill. The rest of the catalog remains usable, and the deferred bill keeps its local PDF selection.

## Why attachment-fetch failures degrade instead of aborting discovery

One failed attachment lookup still leaves the bill available for backfill, and other bills continue through discovery.

The discovery adapter treats attachment transport errors and non-array responses as unavailable. It still builds bill metadata from the Matters record. [[legislation-fetch-time-budgets#Incremental Baltimore discovery|Incremental discovery]] only records a fresh fingerprint when the attachment lookup succeeds.

## Why single-bill runs filter the fetched matter list down to one

`RunLegislationPipelineJob` sets `@run.bill` when an operator clicks "Refresh pipeline for &lt;bill&gt;", or runs the pipeline for a single bill.

The adapter filters the Matters list to the requested external ID before fetching attachments, so unrelated bills cannot spend the discovery budget. `#scope_to_run_bill` also limits disk replay and the rows seeded for the run to that external ID.
