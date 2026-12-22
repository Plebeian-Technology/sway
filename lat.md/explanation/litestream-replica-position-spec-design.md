---
lat:
  mode: explanation
---

# Litestream::ReplicaPosition spec design

`Litestream::ReplicaPosition` is the only place in the replication-lag-check phase that reads data from outside Sway — it lists objects Litestream itself writes to RustFS.

Every shape that listing can hand back (a pruned compaction level, an object name nobody expected, an empty bucket, a read that fails outright) has to land on exactly one of three outcomes, `:ok`, `:empty`, or `:unreadable` (see `Litestream::ReplicaReading::STATUSES`). A bug in the parsing logic above that three-way branch is deliberately left uncaught by `#call`'s own rescue, so it still escapes and turns the Sentry cron monitor red rather than being silently absorbed into the `:empty` or `:unreadable` reading — a bug inside this file has to keep looking like a bug inside this file, not like a report about the bucket.

## Shared stubbing convention

Parsing examples stub the object listing on the reader. The storage boundary examples use a fake S3 client to verify the requested prefix and the list-only monitor path.

[[spec/services/litestream/replica_position_spec.rb]] covers the reader. [[spec/jobs/replication_lag_check_job_spec.rb]] exercises progress, stalls, recovery and unreadable storage with a simulated heartbeat. [[spec/services/database_backup_service_spec.rb]] separately checks snapshot listing and upload.
