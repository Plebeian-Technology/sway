# Sharing public bill downloads

[[app/services/legislation/shared_bill_assets.rb#SharedBillAssets|The bill cache]] lets development and production reuse public provider results through a dedicated RustFS bucket. Either environment can populate it.

A local hit avoids storage traffic. On a local miss the caller supplies the source identity, freshness window, byte limit and content checks. The cache hashes the identity into an object key under `bill-assets/v1/`. Each object carries that key, the observation time and a SHA-256 digest. The reader checks all three and reruns the caller's validator. Reuse counts toward [[pipeline-request-traffic#Reusing public records|provider cache hits]].

Both writers are trusted. The digest detects accidental damage. Anyone with write access could replace the payload and its digest. [[configure-shared-bill-assets|Dedicated credentials]] limit that trust to the cache. [[bill-exchange|Reviewed batch imports]] and [[legislation-artifact-backup|environment backups]] have separate credentials and policies. The cache never scans local directories or imports application records.

## Concurrent downloads

A conditional write reserves a missing or expired object for two minutes. A competing reader waits for the result. A crashed worker's reservation expires, and its successor replaces the reservation with a new one.

Each reservation has a random value. Publication requires its exact ETag, so an expired writer cannot overwrite a successor. A failed download releases the reservation when storage is reachable. A storage error or exhausted wait falls back to the caller's normal source path. A slow fetch that exceeds the reservation or a storage outage can therefore cause a duplicate request.

After a storage network error, [[app/services/legislation/shared_asset_store.rb#SharedAssetStore#defer_requests|the process pauses shared requests]] for that store so repeated connection attempts leave time for the source path. Missing keys, competing reservations and invalid objects follow the normal cache path.
