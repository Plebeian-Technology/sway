# Public bill exchange

The Mac publishes reviewed public artifacts to a private exchange. Production can read a complete signed batch with the Mac offline. The exchange has no authority to publish a bill, modify a vote or restore a backup.

## Publication boundary

[[app/services/legislation/exchange/batch.rb#Batch#publish|Publication]] requires a separately approved digest for each bill. The digest covers all metadata and the length and SHA-256 of each file. The publisher accepts only named public artifact kinds.

The caller supplies approved bytes explicitly. Scanning a backup tree would admit prompt dumps and miss manually collected readers. Public hearing material, text and PDFs still require human content review. A digest binds that decision to bytes but cannot classify them. Approval records belong outside the submission. The processor version for a draft identifies the entire recipe, including model, prompt version and any external context digest. Positions and summaries carry input fingerprints and remain unpublished suggestions.

[[app/services/legislation/exchange/transport.rb|The transport]] uses separate protected writer and reader identities, the pinned private HTTPS endpoint, a trusted CA, path-style addressing and the dedicated sway-bill-exchange bucket. The Mac holds the Ed25519 signing key. The importer has only the pinned public key. Neither identity has a delete operation. Deployment requires server enforcement against unconditional writes, overwrites, deletion and cross-bucket access.

## Visibility and retention

Immutable objects under v1/blobs use content hashes as names. An Ed25519-signed envelope under v1/manifests appears last. Its SHA-256 is the handoff identifier. The reader needs that identifier and no listing or connection to the publisher.

Every put uses a create-only precondition. A collision leaves the stored bytes intact. The reader independently checks the signed lengths and hashes, so a conflicting object prevents application. An interrupted publication can leave unreachable blobs. Neither exchange role performs garbage collection. The catalog stores only the latest accepted revision per session and external number.

## Import and reuse

[[app/services/legislation/exchange/batch.rb#Batch#import|Import]] defaults to a dry run. It verifies scope, signature, age and all declared content before [[app/services/legislation/exchange/catalog.rb|the catalog]] opens a transaction. One conflict aborts the batch.

An unchanged replay preserves its verification time. A later signed observation can renew freshness. The cache uses the signed timestamp and a 24-hour window. Source changes require an increasing revision. Ambiguous production matches, archived bills and cross-session collisions stop the import.

[[app/services/legislation/exchange/resolution.rb|Resolution]] gives a caller's current production result priority. Matching cached inputs avoid the fallback block. A version mismatch invalidates dependent results. The opt-in [[app/services/fetch_bills_service.rb#FetchBillsService#import_bill|single-bill path]] may fill missing text on an active matching revision under a row lock. Ordinary discovery retains responsibility for new bills, sponsors, unknown revisions and cooldowns. Scheduled jobs do not enable exchange automatically.
