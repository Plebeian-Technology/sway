---
lat:
  mode: explanation
---

# Why DatabaseBackupService is built the way it is

[[app/services/database_backup_service.rb|The snapshot uploader]] copies one SQLite database through [[backup-storage#Private backup objects|the private S3 client]]. Boot and scheduled backups share the uploader.

A read-only source and SQLite's online backup API capture committed WAL data. A unique owner-only staging file avoids collisions. The copy returns to delete journal mode and passes an integrity check before both SQLite handles close. Upload starts only after closure.

Missing sources return `:skipped`, unusable or undersized snapshots return `:refused`, and a successful upload returns `:ok`. Listing and transfer errors propagate to the caller.

## Why BUCKET_NAME is not written down here

The bucket the copies go to names one person's cloud account and this repo is public.

A WRONG value is the dangerous kind: every upload would report success into a bucket nobody reads, and the loss would only be found during a restore. So nothing is guessed, and `config/initializers/deploy_values.rb` checks it while production starts rather than waiting for the first backup.

## Why pruning only happens after a successful upload

An uploader cannot remove earlier copies. A separate, unscheduled retention operation requires an explicitly supplied list-and-delete client and a nonempty copy within the retention window.

An outage that leaves only old copies therefore cannot empty the backup set.

## The size-regression refusal guard

`MINIMUM_SIZE_RATIO` refuses to upload a backup smaller than this fraction of the most recent one.

The threshold is deliberately generous: a legitimate bulk deletion (a GDPR purge, say) must not trip the guard, while the failure it exists for shrinks an 11MB database to a few hundred KB.

The failure this guards against: when the storage volume goes missing, `bin/docker-entrypoint` runs `db:migrate:with_data` + `db:seed` against an empty bind mount. That produces a valid SQLite file — not missing, not zero bytes, only small — so `File.zero?` cannot catch it, and every later run would upload that seeded file until `RETENTION_DAYS` had aged out every real backup.

Comparing size against the most recent backup calibrates itself and assumes nothing about which tables must hold rows — which matters, because seeds do fill some of them.

## Why a refusal reports to Sentry directly

`SwayLogging.error` only writes to `Rails.logger`.

Sentry's `breadcrumbs_logger` attaches log lines to events that are already being sent; it never creates an event on its own. A refusal means production is probably serving a database it should not be, so it must surface somewhere people actually watch — hence the explicit `Sentry.capture_message` call, made only in production.

## Why matching anchors its regex on the timestamp

All databases share the same `db/<env>/` folder, and `"production"` is a prefix of `"production_queue"`.

Anchoring the regex on the timestamp's year digits keeps each database matching only its own backups. The size floor and the prune both go through this method, so that guarantee lives in one place.

## Why the backup listing is fetched once per operation

The size guard and the retention operation each need a fresh environment-scoped listing. A failed listing cannot establish that a database lacks previous copies, so the failure interrupts the operation.
