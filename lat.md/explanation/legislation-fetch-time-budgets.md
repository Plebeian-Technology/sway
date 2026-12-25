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

With Legistar enabled, each bulk run reads the full Matters catalog for the current two-calendar-year window. Matching local metadata saves the individual Attachments and Gateway requests.

[[app/services/legislation/legistar_bill_cache.rb|The bill cache]] fingerprints the catalog's public discovery and revision fields because older ordinances can change at any time. Metadata records the fingerprint, format version, and time of the last successful attachment lookup. [[app/services/legislation/adapters/generic_legislation_adapter.rb#GenericLegislationAdapter#build_legistar_metadatas_within_budget|Discovery]] looks up unchecked and changed rows first, then starts with the oldest successful check among unchanged rows due for refresh. The order gives older bills a turn when a daily run cannot refresh the whole catalog. After [[app/services/legislation/legistar_bill_cache.rb#LegistarBillCache#DISCOVERY_MAX_AGE|one day]], unchanged rows become due so amendments and late attachments can be picked up even when Matters does not reflect them. A valid empty attachment list can be reused until reconciliation.

An unavailable lookup preserves the previously known link or attachment for the same official file number and matter ID. Failed attachment lookups keep their previous fingerprint and timestamp. A missing detail link stays eligible for a Gateway lookup on the next run within the discovery budget, even when the attachment result is fresh. A link-only lookup preserves the attachment timestamp and PDF receipt.

Bills and run rows stay newest-first. Fresh cached rows remain available after the discovery deadline. Each bill's reconciliation age starts when its lookup succeeds, so work deferred by a budget remains due on the next run. Exact imports and single-bill runs refresh from the source. A single-bill run records a discovery fingerprint after a successful attachment lookup and a PDF receipt after a successful download, so a later bulk run can reuse both artifacts. [[fetch-bills-service-overview#Baltimore discovery during outages|Fallback metadata]] stays provisional.

## Verified reuse of bill PDFs

A cached PDF is reusable while the selected attachment and local file both match the recorded download.

[[app/services/legislation/bill_pdf_cache.rb#BillPdfCache]] binds the requested URL to the SHA-256 of the downloaded PDF. For Legistar, the key also incorporates the matter ID, filename and attachment fingerprint. The existing file must begin with the PDF signature and match the digest. The receipt advances after a successful atomic file replacement. After [[app/services/legislation/bill_pdf_cache.rb#BillPdfCache#MAX_AGE|seven days]], the PDF is eligible for a recheck to catch bytes replaced at a stable URL.

Maryland metadata records the selected PDF's cache key. Baltimore's successful attachment reconciliation records the selected attachment's fingerprint or the absence of a primary. [[app/services/legislation/paths.rb#Paths#preferred_bill_pdf|The PDF reader]] checks the receipt and file attributes for these selections, so deferred or failed downloads cannot expose earlier bytes under the same filename. An expired receipt can still establish the selected file's identity. Older receipts recorded the size and were written after the PDF, so a matching older receipt remains usable while the file modification time is at or before the receipt's. Legacy metadata can still name a local file, and the directory lookup supplies a PDF when legacy metadata has no valid filename.

### Sharing verified upstream PDFs

Configured workers share verified Baltimore, Maryland and Congress PDFs. A shared hit retains its original upstream check time, so copying a PDF between workers leaves the recheck deadline intact.

[[app/services/legislation/adapters/generic_legislation_adapter.rb#GenericLegislationAdapter#download_pdf]] checks the public attachment URL before looking in the shared store. Baltimore keys include the attachment fingerprint. The selected row must pass the public visibility check, and any download must end at a tenant-specific public PDF URL. Private rows and older receipts without public validation remain local. Maryland and Congress key on the PDF URL. Congress records a reusable receipt only for a complete public PDF, under the URL of the candidate that returned it. [[app/services/legislation/adapters/generic_legislation_adapter.rb#GenericLegislationAdapter#fresh_congress_fallback|Bulk discovery]] keeps a fresh, verified fallback URL for the same Congress bill and filename. That saves another request for the missing introduced version and another lookup of published versions. When a single-bill run needs a download, including during metadata repair, it reads upstream and refreshes the shared copy.

The [[app/services/legislation/baltimore_reader_api.rb#BaltimoreReaderApi#save_reader|Baltimore reader collector]] uses the same PDF key for a single public attachment revision with a filename. Multiple revisions at one URL use a separate key covering all revisions. The collector keeps its own 24-hour limit.

### Sharing extracted bill text

The pipeline shares complete extracted text only when the source PDF matches a download receipt from a public provider. Manual uploads and text supplied directly to the bill creator stay local.

[[app/services/legislation/bill_text_cache.rb#BillTextCache#extract]] keys the output on the PDF digest and [[app/services/mupdf_extractor.rb#MupdfExtractor#TEXT_CACHE_VERSION|extractor version]]. The version changes when the expected output changes, so older results cannot mask the new behavior. The stage still writes the bill row and text artifact on a shared hit. A replacement PDF breaks its receipt match, and the stage extracts its text locally.

The [[app/services/legislation/baltimore_readers.rb#BaltimoreReaders#extract_reader_text|Baltimore reader importer]] shares this key for verified API downloads. It also checks the reader heading, bill number and ordinance text, and accepts results for up to 30 days.

## Maryland bill PDF download order

Maryland uses the session-specific PDF URL as its identity. Expired receipts still establish which PDFs were previously verified for that URL.

The pipeline downloads missing or unverified PDFs first, followed by the oldest verified checks. Ties follow publication order, and the catalog and run grid remain newest-first. This order lets a later run spend its download budget on bills it deferred even after the first run's receipts have expired.

## Why stopping early is safe

Each budget leaves unfinished network work eligible for a later attempt.

- A bill that still requires discovery appears in the next bulk catalog and has no fresh fingerprint for the current row.
- A bill that misses the download budget already has its database row and metadata. The next bulk run retries the download, and backfill can fetch bill PDFs that are absent.

## Deadlines are start-by, not wall-clock ceilings

Like the `FetchHearingsService` pair, both budgets are checked before starting network work for each bill. An in-flight bill may finish after the deadline. [[pipeline-request-traffic#Pipeline request traffic]] describes the separate provider limits.

## Why repair_missing_metadata asks by name instead of re-running discovery

With Legistar enabled, backfill looks up a bill by file number when its metadata is missing or provisional. [[fetch-bills-service-overview#Direct municipal discovery]] preserves those artifacts while access is disabled.

[[app/services/legislation/adapters/generic_legislation_adapter.rb#GenericLegislationAdapter#repair_missing_metadata|Metadata repair]] asks Legistar for that one bill by its file number (`MatterFile`). It verifies the returned file number before fetching attachments or replacing `metadata.json`. A failed lookup leaves any existing provisional artifact available for a retry.

For municipalities with a DocketCity catalog, automatic backfill repairs the matter ID when an upcoming Legistar hearing fetch needs it. The data needed to reuse a local PDF stays with the bill so hearing recovery keeps the same PDF available for text extraction.

Running bulk discovery during backfill would repeat catalog and per-bill work across its full budgets. Its `seed_ar_rows` step would grow the run past the bills the operator picked, and the paid summarize stage would run for those additional bills.

The named lookup is also careful about how it builds its filter: `Legislation::Paths::EXTERNAL_ID_PATTERN` admits no quote character, so the value it validates cannot break out of the OData filter string Legistar receives; `FetchBillsService#fetch_all_matters` builds its own filter the same way.

Asking by name casts a slightly wider net than discovery does: it can also return a `Resolution`, or a bill introduced outside the year window the legislation adapter's Legistar query covers — both of which `#fetch_all_matters` filters out during ordinary discovery.

## Fetch progress during persistence

[[app/services/fetch_bills_service.rb#FetchBillsService#persist_within_budget]] measures how many discovered bills have passed through persistence. A request count can include retries, while a cache hit needs no download.

The running fetch stage saves the count after each bill so a stop during the next bill preserves the completed work. Discovery counts metadata-only work after the budget expires. Automatic backfill counts cached bills after checking their artifacts and bills needing a second lookup after that lookup returns. The status condition freezes progress when an operator stops the stage.

If the database rejects a progress update, the fetch logs the error class and continues processing bills. The next successful update includes all bills processed so far.

## Why the download loop keeps writing metadata.json after its budget is spent

Once `#persist_within_budget` detects its deadline has passed, the loop does NOT stop.

Every remaining bill still gets its `metadata.json` written — a local write costing nothing — and only the network half (`download: false`) is skipped. That is what leaves the skipped bills in the exact state `mode: :backfill_missing` exists to repair: a database row and a `metadata.json`, but no PDF yet.
