---
lat:
  mode: explanation
---

# Legislation fetch time budgets

Baltimore discovery uses a fresh Matters catalog, reuses verified local results, and bounds the per-bill network work that remains.

## The two unbounded loops

The two per-bill loops in Baltimore discovery have start-by deadlines.

- **Discovery** queries Attachments to choose the primary bill PDF and the public Gateway to resolve the bill's detail link.
- **Download** uses [[app/services/legistar/attachment_fetch.rb|AttachmentFetch]] to request the selected document and follow allowed redirects.

## Incremental Baltimore discovery

Every bulk run reads the full Matters catalog for the current two-calendar-year window. Matching local metadata saves the individual Attachments and Gateway requests.

[[app/services/legislation/legistar_bill_cache.rb|The bill cache]] fingerprints the complete catalog row because older ordinances can change at any time. Metadata records the fingerprint, format version, and time of the last successful attachment lookup. A changed row refreshes immediately. After [[app/services/legislation/legistar_bill_cache.rb#LegistarBillCache#DISCOVERY_MAX_AGE|one day]], an unchanged row also refreshes so amendments and late attachments are picked up even when Matters does not reflect them. A valid empty attachment list can be reused until reconciliation.

An unavailable lookup preserves the previously known link or attachment for the same official file number and matter ID. Failed attachments stay eligible for a retry on the next run because the fingerprint and time still describe the previous successful lookup.

Cache hits still seed bills and run rows in newest-first order. Cached rows remain available after the discovery deadline. Each bill's reconciliation age starts when its lookup succeeds, so work deferred by a budget remains due on the next run. Exact imports and single-bill runs refresh from the source. [[fetch-bills-service-overview#Baltimore discovery during outages|Fallback metadata]] stays provisional.

## Verified reuse of bill PDFs

A cached PDF is reusable while the selected attachment and local file both match the recorded download.

The receipt binds the matter and attachment data, requested URL and filename to the SHA-256 of the downloaded PDF. The existing file must begin with the PDF signature and match that digest. The receipt only advances after a successful atomic file replacement, so a deferred or rejected response leaves the download eligible for retry. After [[app/services/legislation/legistar_bill_cache.rb#LegistarBillCache#PDF_MAX_AGE|seven days]], the pipeline fetches the PDF again to catch bytes replaced at a stable URL with unchanged attachment metadata.

When the selected attachment changes filenames, [[app/services/legislation/paths.rb#Paths#preferred_bill_pdf|the PDF reader]] prefers the current file named in metadata. The existing file lookup still works for legacy artifacts and while the selected file is pending.

## Why stopping early is safe

Each budget leaves unfinished network work eligible for a later attempt.

- A bill that still requires discovery appears in the next bulk catalog and has no fresh fingerprint for the current row.
- A bill that misses the download budget already has its database row and metadata. The next bulk run retries the download, and backfill can fetch bill PDFs that are absent.

## Deadlines are start-by, not wall-clock ceilings

Like the `FetchHearingsService` pair, both budgets are checked before starting network work for each bill. An in-flight bill may finish after the deadline. [[pipeline-request-traffic#Pipeline request traffic]] describes the separate provider limits.

## Why repair_missing_metadata asks by name instead of re-running discovery

Backfill looks up a bill by file number when its metadata is missing or provisional.

[[app/services/legislation/adapters/generic_legislation_adapter.rb#GenericLegislationAdapter#repair_missing_metadata|Metadata repair]] asks Legistar for that one bill by its file number (`MatterFile`). It verifies the returned file number before fetching attachments or replacing `metadata.json`. A failed lookup leaves any existing provisional artifact available for a retry.

Running bulk discovery during backfill would repeat catalog and per-bill work across its full budgets. Its `seed_ar_rows` step would grow the run past the bills the operator picked, and the paid summarize stage would run for those additional bills.

The named lookup is also careful about how it builds its filter: `Legislation::Paths::EXTERNAL_ID_PATTERN` admits no quote character, so the value it validates cannot break out of the OData filter string Legistar receives; `FetchBillsService#fetch_all_matters` builds its own filter the same way.

Asking by name casts a slightly wider net than discovery does: it can also return a `Resolution`, or a bill introduced outside the year window the legislation adapter's Legistar query covers — both of which `#fetch_all_matters` filters out during ordinary discovery.

## Why the download loop keeps writing metadata.json after its budget is spent

Once `#persist_within_budget` detects its deadline has passed, the loop does NOT stop.

Every remaining bill still gets its `metadata.json` written — a local write costing nothing — and only the network half (`download: false`) is skipped. That is what leaves the skipped bills in the exact state `mode: :backfill_missing` exists to repair: a database row and a `metadata.json`, but no PDF yet.
