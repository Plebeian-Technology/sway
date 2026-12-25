---
lat:
  mode: how-to
---

# Litestream — replication and restore runbook

**The addresses and account names are not in this file.** They describe one installation, and this repository is public.

Commands below use the variable names from `deploy/config/sway.env` — copy `deploy/config/sway.env.example`, fill it in, then `set -a; . deploy/config/sway.env; set +a` before pasting any of them.

For RustFS see [[deploy-configuration#Private Litestream replica selection]] and the [current health checks](#health-checks).

Commands below are verified against **Litestream v0.5.15**. The 0.3.x CLI differs (`snapshots`/`wal` instead of `status`/`ltx`, a `replicas:` array in config) — do not follow 0.3-era examples found online.

## What is replicated

**Legacy GCS only.** This section covers the older Google deployment that sends `storage/production.sqlite3` to Cloud Storage.

| | |
|---|---|
| Source | `storage/production.sqlite3`, via the accessory's `/data` bind |
| Destination | `gs://$SWAY_GCS_BUCKET_DB/$SWAY_LITESTREAM_PATH` |
| Auth | Service-account keyfile at `$SWAY_KEYFILE_PATH` on the host, mounted read-only at `/etc/litestream/gcs-key.json` in the container and found via `GOOGLE_APPLICATION_CREDENTIALS`. Identity is your Litestream writer service account, `objectAdmin` on `gs://$SWAY_GCS_BUCKET_DB` only |
| Config | `config/litestream/litestream.yml.erb` → `/etc/litestream.yml` |
| Upload cadence | `sync-interval: 30s`, so a crash can lose up to about thirty seconds of writes |

The keyfile is pushed from your secret store (Bitwarden in the reference setup) straight to the host by `scripts/provision-litestream-key.sh`, which `scripts/deploy.sh` runs on every deploy. It is never uploaded by Kamal and never written into the working tree. To rotate the credential, replace the `LITESTREAM_GCS_SERVICE_ACCOUNT_JSON` item in the secret store and deploy — or run the script directly and `kamal accessory reboot litestream`.

This continuous copy is separate from the every-6-hours copies that `DatabaseBackupService` writes to `gs://$SWAY_GCS_BUCKET_DB/db/production/`. Both run, and each deletes its own old copies. They do different jobs: this one gets you back after a dead disk, the 6-hourly ones get you back after a bad migration or an accidental delete.

Old 6-hourly copies are deleted only after a new one has uploaded successfully. Otherwise failing uploads would let the delete-old-copies step keep running on schedule while no new copies arrived, and the retained history would shrink below the configured number of days.

## Health checks

The container is named after the accessory's `service:` value, so it is `litestream` on the host. It is distroless — there is no shell inside, so `docker exec` must invoke the binary directly rather than through `sh -c`.

### The three alarms, and which machine each one points at

`ReplicationLagCheckJob` runs every minute in production.

The job distinguishes stalled replication, unreadable storage and a readable path missing segments. Verify actual notification delivery within five minutes of a committed change during rehearsal.

**"Litestream has stopped copying the database. Go to the litestream accessory on the machine serving Sway. Recovery steps: lat.md/how-to/litestream-restore.md"** The copy's position did not move after a committed heartbeat. Go to the litestream accessory on the machine serving Sway. Start with `kamal accessory logs litestream -f` and the authentication note below.

**"Sway cannot list the Litestream segments. Check the monitor's list-only access and private TLS endpoint. Recovery steps: lat.md/how-to/litestream-restore.md"** After two failed reads, verify the monitor can reach the private endpoint, authenticate its TLS certificate and list the exact configured S3 prefix followed by a single slash. Keep the writer identity separate.

**"Sway found no Litestream segment files under the path it was given. Go to SWAY_LITESTREAM_PATH in the deploy config. Recovery steps: lat.md/how-to/litestream-restore.md"** The bucket answered, but nothing was under the folder, twice in a row. Go to `SWAY_LITESTREAM_PATH` in the deploy config, not to the copier — the value is probably wrong, or the copier is writing somewhere else.

Inspect the newest heartbeat and its position alongside each alarm. Backoff can delay the next storage request.

The monitor reads S3. Confirm the writer and monitor point to the same bucket and prefix before relying on these alarms. An S3 monitor cannot verify a native Google replica. Keep the previous monitor in place until cutover.

For the native Google writer, a credential failure fails on every attempt even if the configuration loads successfully. Check both conditions below.

- the service-account key file is missing or unreadable at
  `/etc/litestream/gcs-key.json`. It is put on the host by
  `scripts/provision-litestream-key.sh`, which `scripts/deploy.sh` runs.
- that service account has no permission on `gs://$SWAY_GCS_BUCKET_DB`.

For the private writer, verify the read-only writer file and CA mounts described in [[deploy-configuration#Private Litestream replica selection]].

### What fixed looks like

**"Litestream is copying the database again. How long it was stopped is on this event. Nothing to do."**

The recovery message reports the duration in event metadata. Confirm progress against the configured destination before clearing the incident.

[backup-roles]: ../explanation/backup-storage.md#role-files

### Recovering from a Litestream replication stall (STALL_ALARM)

Treat a stall as a possible loss of replication. Protect the serving database. Never restore over it or alter `production.sqlite3`, `production.sqlite3-wal` or `production.sqlite3-shm` during this procedure.

1. **Confirm the target.** Get approval for read-only inspection. Check the serving host, running image digest and configuration against the release. On the host, `docker inspect --format '{{range .Mounts}}{{println .Source .Destination}}{{end}}' litestream` must show the canonical `$SWAY_STORAGE_DIR` at `/data`, the same source Rails mounts at `/rails/storage`. Stop on any discrepancy. Identify the active backend from the mounted configuration without printing credentials. For RustFS verify the pinned private TLS endpoint, bucket, prefix, CA mount and list-only monitor. The current monitor reads only S3. Use the native GCS steps only after independently verifying a compatible legacy release whose monitor reads GCS at the writer’s exact `gs://$SWAY_GCS_BUCKET_DB/$SWAY_LITESTREAM_PATH` destination. Stop on a mixed deployment or an unverified reader. Never switch providers during repair.
2. **Look beyond the last ten lines.** From the deployment checkout use `kamal accessory logs litestream -f` for current activity. On the serving host run `(set -o pipefail; docker logs --since 30m --timestamps litestream 2>&1 | grep -Fv 'msg="replica sync"')`. Keep logs private. A failed command or empty output is inconclusive. Repeated equal `txid.db` and `txid.replica` in Replica.monitor can hide DB.monitor `msg="sync error"` with backoff up to five minutes. Look for `cannot verify wal state: prev WAL offset is less than the header size`. Resolve permission, credential, disk, mount or transport failures separately. Only for a confirmed GCS credential failure, obtain rotation approval before using `scripts/provision-litestream-key.sh` and separate restart approval before `kamal accessory reboot litestream`.
3. **Establish a stall.** Record UTC, the local maximum and the remote maximum across every level before a known commit to the primary database. Read the local L0 maximum from the writer’s local metadata inventory and compare it with the logged txid.db. Record the remote maximum from the object listing separately. During read-only diagnosis observe a normal durable commit with an independently recorded unique value and commit time. Each synthetic marker write requires separate explicit approval. On the host use `docker exec litestream litestream ltx -level all -json /data/production.sqlite3` for the remote view. The distroless image has no shell. Cross-check a separately authorized, fully paginated listing on the same prefix. Repeat after two 30-second sync intervals and again beyond the error backoff. Preserve all samples. Idle data, a failed or partial listing, a missing path or a changed target cannot establish this diagnosis. Escalate immediately while collecting evidence.
4. **Check page sizes offline.** Obtain approval for a consistent, closed, independently verified SQLite safety copy and protected copies of the implicated local and remote L0 files. Retain their hashes and exact ranges. The CLI listing omits page size. With a trusted decoder for Litestream 0.5.15 (superfly/ltx v0.5.1), verify each entire segment and checksum, compare its range to the inventory and read `Header().PageSize`, WALOffset and WALSize. Have another reviewer verify the normalized record for each file. Example single-frame JSON is `{"level":0,"txid":"00000000000027b1","page_size":4096,"wal_offset":32,"wal_size":4120}` where txid is the maximum in hex. Use actual measured values. Run `ruby scripts/litestream-page-size.rb "$SAFETY_COPY" < "$REVIEWED_L0_JSON"` separately for both files. The probe checks SQLite integrity and `PRAGMA page_size`. Exit 1 means invalid evidence, 0 means sizes match only, 2 flags a mismatch. With 16384-byte SQLite pages the previous offset is 32 + 4120 − (16384 + 24) = -12256, below the 32-byte WAL header. A generic error string cannot prove this. Stop if evidence is incomplete, inconsistent or fails to explain the recurring fault.
5. **Preserve the old generation.** For a confirmed mismatch, require supervised maintenance and a validated recovery copy. Rebooting the accessory reuses the storage bind mount at `/data`, so the incompatible local L0 survives container replacement. With an empty local cache, `checkDatabaseBehindReplica` can fetch the incompatible L0 again.

   Before stopping anything, confirm that the approved host operator for step 7 can inspect Docker, read the metadata and run `mktemp` and `mv` inside storage. Provisioning can leave the storage directory owned by the container UID with mode 0755. The deploy user may lack write access and `sudo`. As the approved operator, verify write and search access with these read-only checks. Stop on any failure and arrange an authorized operator. Do not change ownership or widen permissions.

   ```bash
   (
     set -eu
     : "${SWAY_STORAGE_DIR:?}"
     test -d "$SWAY_STORAGE_DIR"
     test -w "$SWAY_STORAGE_DIR"
     test -x "$SWAY_STORAGE_DIR"
     meta="$SWAY_STORAGE_DIR/.production.sqlite3-litestream"
     test -d "$meta"
     test ! -L "$meta"
     test -r "$meta"
     test -w "$meta"
     test -x "$meta"
     docker inspect --format '{{.State.Status}}' litestream
   )
   ```

   Pause competing automation and standby pulls. With approval let active jobs finish, stop the job role and verify all monitor workers have stopped. Save the heartbeat row, release, writer and reader configuration, permissions and original prefix privately. With stop approval run `kamal accessory stop litestream` from the deployment checkout. On the host require `docker inspect --format '{{.State.Status}}' litestream` to report exited and independently exclude another copier or automatic restart. Obtain separate archival approval. Preserve the complete old remote prefix in place, protect it from retention and verify its inventory and independent archive. Never mix page sizes.
6. **Prepare a fresh destination.** Set `NEW_PREFIX` to a unique, explicitly reviewed sibling such as `litestream/recovery-<unique-id>` in the same approved bucket. Exclude overlapping prefixes and other writers. Require successful all-page listing with zero objects under the exact new scope using a trusted reader. Denial or timeout proves nothing. Verify the new scoped permissions, recovery access and rollback plan. Keep the old scope protected. With separate configuration approval set `SWAY_LITESTREAM_PATH` to the new prefix in the deployment settings. Align the writer, monitor and restore tools before startup.

   For a verified legacy GCS release, reload the updated deployment file in a clean shell and check the effective path against `NEW_PREFIX` before rendering and rebooting.

   For RustFS, changing the prefix changes the target ID. Complete these checks while the writer and scheduled pulls remain stopped.

   Pin `SWAY_LITESTREAM_PREFIX` to the same value in the deployment file. Start a clean shell at the repository root without inherited deployment overrides. Set `NEW_PREFIX` independently from the approved record. Load only the reviewed, shell-safe deployment file. Stop on any error. Repeat this check before packaging, before rendering and immediately before rebooting.

   ```bash
   set -eu
   export SWAY_DEPLOY_CONFIG_FILE="$PWD/deploy/config/sway.env"
   set -a
   . deploy/config/sway.env
   set +a
   test "${SWAY_LITESTREAM_BACKEND:?}" = s3
   test "${SWAY_LITESTREAM_PATH:?}" = "${NEW_PREFIX:?}"
   test "${SWAY_LITESTREAM_PREFIX:?}" = "$NEW_PREFIX"
   ruby -r ./lib/sway_deploy_config -e 'abort unless SwayDeployConfig.litestream_s3_endpoint'
   ```

   - Place the approved new target’s `writer.json` (0600) in a fresh staging directory `WRITER_STAGE` (0700). From the repository root run `ruby -r ./lib/sway/deploy/litestream_writer -e 'Sway::Deploy::LitestreamWriter.package(ARGV.fetch(0))' "${WRITER_STAGE:?}"`. Transfer `$WRITER_STAGE/litestream-<target>.yml` securely to `/etc/sway/litestream-<target>.yml` on the serving host. Verify the file digest, mode 0400 and writer UID before use. Check the rendered read-only mounts for that package and `/etc/sway/replica-ca.pem`. Kamal expects both files on the host before reboot.
   - Stage the Rails configuration and identities under the [Role files][backup-roles] ownership, mode and format rules. Check the grants for the monitor and standby reader. Preserve protected copies of the originals, their owners, modes and digests for rollback.
   - Install the staged files at the fixed bind sources on the serving host with separate approval. Both roles need `/etc/sway/backup-target.env` and `/etc/sway/snapshot.json`. Only the job role also mounts `/etc/sway/monitor.json` and `/etc/sway/legislation.json`. Replace each file atomically without editing a mounted file in place. Verify the installed digests against staging, recheck ownership and permissions, and confirm the endpoint, bucket and prefix. Match each JSON target and the rendered `SWAY_LITESTREAM_TARGET_ID` to the writer filename. Stop on any discrepancy.
   - Keep the job role stopped through step 8. Running `bin/jobs` schedules the monitor every minute and can start queued work. Avoid `scripts/deploy.sh` during repair because it also reboots the writer.
7. **Archive only the stopped writer's metadata.** As the same approved host operator, recheck access. Require the approved mount and original owner, and no symlinks, nested mounts or concurrent changes. Verify a protected metadata archive independently. After explicit move approval run the following in Bash. Stop on any error. Record the unique archive directory privately.

   ```bash
   (
     set -eu
     : "${SWAY_STORAGE_DIR:?}"
     test "$(realpath -e -- "$SWAY_STORAGE_DIR")" = "$SWAY_STORAGE_DIR"
     test "$SWAY_STORAGE_DIR" != /
     meta="$SWAY_STORAGE_DIR/.production.sqlite3-litestream"
     test -d "$meta"
     test ! -L "$meta"
     test "$(stat -c %d "$meta")" = "$(stat -c %d "$SWAY_STORAGE_DIR")"
     test "$(docker inspect --format '{{.State.Status}}' litestream)" = exited
     umask 077
     archive=$(mktemp -d "$SWAY_STORAGE_DIR/.ltx-archive.XXXXXXXX")
     printf '%s\n' "$archive"
     mv -Tn -- "$meta" "$archive/metadata"
     test -d "$archive/metadata"
     test ! -e "$meta"
     test ! -L "$meta"
   )
   ```

8. **Start one writer.** Recheck scope emptiness and the mount. Request separate approval for container replacement, image pull and cleanup of superseded images. Stop if the reviewed digest cannot be enforced or the rollback image would be lost. Repeat the RustFS checks in step 6 for an S3 writer. Check the rendered destination against `NEW_PREFIX`. From the same verified shell in the deployment checkout run `kamal accessory reboot litestream` to replace the stopped container. Verify the effective mounted config before accepting any reading. Plain `kamal accessory boot litestream` can skip an existing container. Verify the new single writer, expected source and exact destination. Require a fresh remote snapshot with the current page size and advancing same-generation segments after a second unique commit.
9. **Reconcile monitoring.** Each replacement starts immediately with `kamal app boot`. Do not run `kamal app start` on an old container. It retains the previous environment. Review queued work and stop if it cannot run safely.

   Perform this preflight for each role before boot. Record the deployed version for each role as `WEB_VERSION` or `JOB_VERSION`. On the host match `docker inspect --format '{{.Image}}' "${OLD_CONTAINER:?}"` to `docker image inspect --format '{{.Id}}' "${VERSIONED_IMAGE:?}"` for the full local repository and version tag. Require the already deployed image digest for that role. Stop on missing evidence, a mismatch or a mutable tag you cannot protect.

   From the verified release checkout render `config/deploy.yml` with the approved settings and any overrides. Privately verify each role’s `env.clear` and `servers.<role>.options.mount` against the reviewed target and read-only host files. Stop on any discrepancy.

   - For RustFS, plan to recreate the web and job containers with the step 6 mounts. Match `SWAY_LITESTREAM_PATH` to `NEW_PREFIX` and `SWAY_LITESTREAM_TARGET_ID` to the writer filename. Independently confirm the list-only reader sees the new snapshot and advancing segments.
   - For an independently verified compatible legacy GCS release, keep all workers paused. Plan to recreate the legacy web and job containers with `SWAY_LITESTREAM_PATH` set to `NEW_PREFIX`. Before any reset or restart verify the rendered effective monitor target against `gs://$SWAY_GCS_BUCKET_DB/$NEW_PREFIX`. Use the legacy reader to confirm the fresh snapshot and advancing segments there. Stop on any mismatch, unreadable listing or stale target.

   A legacy monitor without a generation column can hold the old high-water mark when the TXID restarts at 1. Reset only if the saved position blocks progress. Keep checks paused under exclusive supervision. Only after independent proof, explicit reset approval and checking the saved row against the sole production row, run this in the approved Rails console. Supply the recorded prior integer in `old_txid`. Abort on any unexpected schema, row or value. This write marks the baseline unhealthy until a new reading.

   ```ruby
   ReplicationHeartbeat.transaction do
     row = ReplicationHeartbeat.find(1)
     raise unless old_txid.is_a?(Integer) && row.last_replica_txid == old_txid
     raise if row.has_attribute?(:replica_generation)
     raise unless row.update_columns(last_replica_txid: nil, checked_at: Time.at(0).utc,
       consecutive_stalls: 0, consecutive_read_failures: 0, consecutive_empty_listings: 0,
       stalled_since: nil, updated_at: Time.current)
   end
   ```

   With separate approval run `kamal app boot --roles web --version "${WEB_VERSION:?}"`. Verify web health and the actual image, target and mounts. Recheck the job preflight and obtain approval to start the job role under supervision with `kamal app boot --roles job --version "${JOB_VERSION:?}"`. Confirm its actual image, target, mounts and a single scheduler. Stop on any discrepancy.

   Require an advancing heartbeat on the new prefix. For RustFS, leave the heartbeat row to the job. Expect `ReplicationHeartbeat.replica_generation` to start with `pending/` on the first successful reading. Require a later increase in `last_replica_txid` and removal of the pending prefix for that same generation. The monitor computes its generation separately from the writer target ID.

10. **Prove recovery.** With independent restore approval, use a separate protected machine and the scoped reader for the explicit new prefix. Require a fresh empty private folder, no sync or application mounts, and an unused output. Use the procedure for the active backend.

    - For RustFS follow [Rehearse standby recovery from RustFS](#rehearse-standby-recovery-from-rustfs) with `SWAY_REPLICA_URL` set to `s3://$SWAY_GCS_BUCKET_DB/$NEW_PREFIX` and `SWAY_LITESTREAM_TARGET_ID` from the approved new writer package. Run `bash scripts/standby-restore.sh drill` and require a successful integrity check in the new drill directory. A drill leaves the installed settings unchanged.
    - For native GCS with validated variables run `litestream restore -o "${DRILL_DIR:?}/proof.sqlite3" "gs://${SWAY_GCS_BUCKET_DB:?}/${NEW_PREFIX:?}"`. Run `sqlite3 -readonly "$DRILL_DIR/proof.sqlite3" 'PRAGMA integrity_check;'` and require only `ok`.

    Compare independently recorded counts and the exact marker row and value, including the second commit. For both backends keep the timer stopped and preserve the installed defaults and last validated copy for rollback. With separate approval update `SWAY_REPLICA_URL` in `/etc/default/sway-standby-restore` to `gs://$SWAY_GCS_BUCKET_DB/$NEW_PREFIX` for legacy GCS or `s3://$SWAY_GCS_BUCKET_DB/$NEW_PREFIX` for RustFS. For RustFS also update `SWAY_LITESTREAM_TARGET_ID` from the new writer package. Verify the installed service reads those defaults, uses the approved reader and has no conflicting overrides before resuming scheduled pulls. Stop if the effective target differs from the proven replica.

    Require two fresh advancing remote samples, the expected heartbeat progression and a successful cron check-in for `replication-lag-check` before releasing maintenance. Verify delivery of the recovery message only for a `:recovered` outcome. A new baseline can advance directly to `:healthy` without sending that message. Preserve evidence.
11. **Rollback.** On failure halt the new copier under stop approval, isolate both generations and keep the live database serving. Preserve new metadata separately. Restore prior settings and the saved heartbeat together only with rollback approval and monitors paused. Move the original metadata back only to a verified vacant original path with the writer stopped. Never restart or fall back to a known incompatible generation. If compatibility or a safe fallback cannot be proved, leave replication stopped, raise the outage and maintain independent verified safety copies.

### The cron monitor — the one piece of this that lives only in Sentry

Sway also registers a Sentry cron monitor, slug `replication-lag-check`.

Verify the cron schedule is every minute with a one-minute check-in margin and a one-minute maximum runtime. A missed check-in can therefore become visible two minutes after the last expected slot that completed. Verify routing separately.

A red monitor does not mean the copy stopped. It means the check itself failed to run at all, which usually means Rails or the job container is down — none of the three alarms above can fire if nothing runs to send them. The monitor's own auto-resolve setting in Sentry has to be turned on for a stale red monitor to clear itself once checks resume.

### Check by hand, if Sentry is unreachable

**Legacy GCS only.** For RustFS follow the [stall procedure](#recovering-from-a-litestream-replication-stall-stall_alarm) through step 3. Use the pinned endpoint and a complete listing of the writer’s exact prefix.

List the objects under the Litestream path in the bucket and read the highest number out of the file names. Nothing is downloaded — the answer is in the names.

```bash
gcloud storage ls -r gs://$SWAY_GCS_BUCKET_DB/$SWAY_LITESTREAM_PATH/ltx/
```

Names look like `<min>-<max>.ltx`, zero-padded, one folder per level under `ltx/`. Look at every level, not just `ltx/0/` — Litestream's own retention prunes level 0, so the highest number can sit at any level that is left.

This is the only method that was measured to be truthful. The copier's own status output is not — see the next section.

### What used to be here, and why it is gone

This section used to tell the reader to run `litestream status` and read the logs.

Both are gone now, because they can read healthy while uploads fail. `litestream status` reports the local position and the write-ahead-log size, not the copy's position — its own help text points at the logs, not at itself. The daemon can report that it is replicating, with a last-sync time that keeps advancing, while every upload is failing — that field moves on an upload attempt, not on a successful one. A command that can pass cleanly through a real outage does not belong on a page about recovering from outages, so it does not appear here, not even as an example of what not to run.

The legacy GCS writer uses no S3 region. For RustFS verify the region in the reviewed writer package.

## The standby copy

The standby host pulls a validated database copy onto its own disk on a daily systemd timer. A failed restore leaves the previous standby copy in place.

Run the standby script on the standby host. Each restore writes a scratch file, checks SQLite integrity and counts rows for `users`, `user_votes` and `bills`, then moves the validated file into place on the same SSD. Service mount requirements prevent an absent SSD from redirecting the restore to the boot disk.

The legacy GCS schedule uses the earlier release of `scripts/standby-restore.sh`, its saved `gs://` replica URL and a Google reader key file mounted read-only. Use the previous installed executable for `status` while the candidate is being rehearsed.

Run `/usr/local/sbin/sway-standby-restore status` on the standby to check the prior restore time and timer. The scheduled copy protects against losing the primary disk. It depends on its replica source. Keep a separate recovery copy for a failure of that source.

### Rehearse standby recovery from RustFS

The reader restores the RustFS replica to a fresh private directory on the standby SSD. The Google timer continues during a planned migration. During stall recovery, keep pulls paused until the new target passes verification.

1. Approve the test replica and cutoff. Use a dedicated read-only identity scoped to list and read the selected bucket and prefix. Put `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` in the service account's protected mode 0600 file and keep the CA chain in a separate trusted file that has no group or world write permission. Confirm the approved pinned Litestream image is already available locally. Before any switch, test the packaged client against the designated Tailscale IPv4 address and its certificate IP SAN. In a separately approved test with disposable credentials, require rejection of a wrong identity and an untrusted chain, with no cleartext fallback. Leave the writable replication and list-only monitoring identities with their respective processes.
2. As the standby service account, `kamal` by default, open a shell with the approved settings below. Use canonical paths on the standby host. The private drill parent must already exist on the SSD, belong to the service account, have mode 0700 and sit outside both the scheduled restore directory and the RustFS object store.

   ```bash
   export SWAY_STANDBY_MOUNT="$REVIEWED_STANDBY_MOUNT"
   export SWAY_DRILL_PARENT="$REVIEWED_DRILL_PARENT"
   export SWAY_STANDBY_DIR="$REVIEWED_SCHEDULED_DIR"
   export SWAY_LITESTREAM_TARGET_ID="$REVIEWED_WRITER_TARGET_ID"
   export SWAY_REPLICA_URL="$REVIEWED_S3_REPLICA_URL"
   export SWAY_S3_ENDPOINT="$REVIEWED_RUSTFS_ENDPOINT"
   export SWAY_S3_CREDENTIALS_FILE="$REVIEWED_READER_FILE"
   export SWAY_S3_CA_FILE="$REVIEWED_CA_FILE"
   bash scripts/standby-restore.sh drill
   ```

   Obtain the writer target ID from the approved writer package filename `litestream-<target>.yml`. Use its 64 hexadecimal digits as `REVIEWED_WRITER_TARGET_ID`. Keep this value independent of the reader settings. The script checks the endpoint, bucket and prefix against it before any restore. Installed runs use the saved ID even when the shell supplies another value.

   Supply the approved `s3://bucket/litestream/prefix` in `SWAY_REPLICA_URL` and `https://` followed by the designated Tailscale IPv4 and port 9000 in `SWAY_S3_ENDPOINT`. The drill ignores the installed defaults and uses the configured local Docker daemon and pinned image. The endpoint stays on HTTPS with the supplied trust chain. Docker receives the protected reader file through `--env-file`. Trusted Docker administrators can inspect container environment values, so keep daemon access restricted and keep those values out of commands and reports.
3. Confirm the report in the new drill directory. Compare its exact bytes, SHA-256, `integrity_check` result and row counts with the trusted evidence. Verify the committed marker in the restored drill file with a separately approved read against the independently recorded cutoff. Compare the recovery point and elapsed time with the approved objectives. Keep the source, the downloaded database and the report. On a failed check or interrupted restore, retain that directory and start a separately approved fresh attempt after resolving the failure.

### Change or roll back the standby schedule

A separate approved maintenance window changes the standby timer and its saved configuration. Keep the Google release package and a recent recoverable copy available until the RustFS route has passed its checks.

1. Record the current service and timer definitions, drop-ins, enabled and active states, resolved mount and last successful restore summary. Save `/usr/local/sbin/sway-standby-restore`, `/etc/default/sway-standby-restore`, and `sway-standby-restore.service` and `sway-standby-restore.timer` under `/etc/systemd/system` to a new protected rollback directory. Record and verify the original owners, modes and SHA-256 digests, and preserve the reader file.
2. Approve the schedule change only after the RustFS drill passed. Separately approve `sudo systemctl disable --now sway-standby-restore.timer` and wait for any running `sway-standby-restore.service` to finish. Keep the previous executable, defaults and units available in the rollback directory. Check `systemctl show -p ActiveState -p SubState sway-standby-restore.service` and require `ActiveState=inactive` before changing files. The candidate installer refuses existing files or timer enablement links at its install paths. Move the prior files out of those paths under the approved change with the timer stopped. Leave the database, status, credentials and both replica histories in place. While the restore service is idle, preserve a separately approved protected copy of the last validated database and its matching status before any candidate scheduled-path restore. Record their byte counts and hashes in the rollback record.
3. With separate approval for the write probe, run `bash scripts/standby-restore.sh check` with the approved mount, existing service-owned `SWAY_STANDBY_DIR`, replica URL, RustFS endpoint, reader file and trust chain. The candidate rejects incompatible Google defaults. After moving the approved prior files, run `sudo --preserve-env=SWAY_STANDBY_DIR,SWAY_STANDBY_MOUNT,SWAY_STANDBY_USER,SWAY_LITESTREAM_TARGET_ID,SWAY_REPLICA_URL,SWAY_S3_ENDPOINT,SWAY_S3_CREDENTIALS_FILE,SWAY_S3_CA_FILE bash scripts/standby-restore.sh install` only after separate approval. The installer leaves the timer disabled and inactive. Verify the installed executable, defaults, service user, mount requirement and nightly timer definition. Check that the timer retains its original daily cadence with the configured delay and missed-run handling.
4. Approve and run `sudo systemctl start sway-standby-restore.service` for the first scheduled-path restore. Verify the installed executable's `status`, the validated database and the advancing restore time. Confirm the database summary still reports bytes, row counts and restore duration before separately approving `sudo systemctl enable --now sway-standby-restore.timer`.
5. To return to the previous schedule after approval, disable and stop the candidate timer with `sudo systemctl disable --now sway-standby-restore.timer` and wait for its restore service to finish. Preserve the candidate executable, defaults and units separately. Leave status and restored data in place. Restore the recorded executable, defaults and units to their previous paths. Confirm the saved and reinstated SHA-256 digests, owners and modes agree and verify that no candidate drop-ins or overrides apply. Run `sudo systemctl daemon-reload`, then reapply the recorded timer enablement and activity. If it was enabled and active, run `sudo systemctl enable --now sway-standby-restore.timer`.
6. Verify the prior timer's next trigger, source and reader against the saved configuration. Verify the prior destination still contains the required recovery point before treating its restored copy as current. Keep both histories and the last validated database if that proof fails. Obtain a separate decision for any change to the primary replica or any replacement of the standby data.

## Verify the restore path by hand

[[spec/config/litestream_roundtrip.py|The offline rehearsal]] uses a synthetic SQLite database, the pinned image without network access and a read-only file replica. It checks integrity, rows and a fresh marker. It cannot verify S3 access or backup freshness.

1. Run `python3 -I -B spec/config/litestream_roundtrip.py` from the checkout with the image already present locally.
2. Confirm the replica stayed unchanged, both rows and the marker matched, and SQLite refused writes to the read-only connection.

The standby timer checks the actual backup daily. For a separately authorized check on demand:

```bash
docker exec litestream litestream restore -dry-run /data/production.sqlite3

docker exec litestream litestream restore \
  -o /data/verify-restore.sqlite3 \
  /data/production.sqlite3

docker exec litestream litestream restore -o /dev/null -dry-run /data/production.sqlite3
```

Then compare against the live database and delete the copy:

```bash
sqlite3 $SWAY_STORAGE_DIR/verify-restore.sqlite3 \
  "PRAGMA integrity_check; SELECT COUNT(*) FROM user_votes; SELECT COUNT(*) FROM users;"

rm $SWAY_STORAGE_DIR/verify-restore.sqlite3
```

Row counts should match the live database, or exceed the last snapshot in `db/production/`.

## Full restore after data loss

Recover from catastrophic data or host loss by restoring the full database from the remote GCS replica into the local storage path.

1. **Stop the app first.** Nothing may write to the database path during a
   restore.

```bash kamal app stop        # from your workstation ```

2. **Stop the replicator**, so it does not replicate the damaged state or
   contend for the file.

```bash kamal accessory stop litestream ```

3. **Move the damaged database aside** rather than deleting it. It may still
   hold data the replica does not.

```bash cd $SWAY_STORAGE_DIR mv production.sqlite3 production.sqlite3.damaged mv production.sqlite3-wal production.sqlite3-wal.damaged 2>/dev/null mv production.sqlite3-shm production.sqlite3-shm.damaged 2>/dev/null ```

4. **Restore.** Mount the host keyfile and point
   `GOOGLE_APPLICATION_CREDENTIALS` at it. A `gs://` replica URL is
   self-describing, so no config file is needed — restoring by URL works
   anywhere the keyfile is available, including from a laptop.

```bash docker run --rm \ -v $SWAY_STORAGE_DIR:/data \ -v $SWAY_KEYFILE_PATH:/etc/litestream/gcs-key.json:ro \ -e GOOGLE_APPLICATION_CREDENTIALS=/etc/litestream/gcs-key.json \ litestream/litestream:0.5.15 \ restore -o /data/production.sqlite3 gs://$SWAY_GCS_BUCKET_DB/$SWAY_LITESTREAM_PATH ```

5. **Verify before booting.**

```bash sqlite3 $SWAY_STORAGE_DIR/production.sqlite3 \ "PRAGMA integrity_check; SELECT COUNT(*) FROM users; SELECT MAX(created_at) FROM user_votes;" ```

6. **Boot**, replicator first so nothing is written unreplicated.

```bash kamal accessory boot litestream kamal app boot ```

## Point-in-time restore

To recover from logical damage — a bad migration, an accidental delete — rather than media failure, restore to just before it:

```bash
docker exec litestream litestream restore -config /etc/litestream.yml \
  -timestamp 2026-07-28T18:00:00Z \
  -o /data/production-pit.sqlite3 \
  /data/production.sqlite3
```

`-txid` restores to a specific hex transaction ID instead. Always restore point-in-time to a *new* path and inspect it before swapping anything in.

## Seeding a new host

Moving Sway to a new host copies the settled database across directly rather than restoring from the replica, then verifies it before any deploy.

The full procedure, including taking a forced snapshot as the restore point first, is [[move-to-a-new-host]].

## Cautions

Operating Litestream safely requires observing concurrency limits, avoiding manual WAL truncations, and isolating replica bucket credentials.

- **Never run `PRAGMA wal_checkpoint(TRUNCATE)` behind a running replicator.**
  Stop the accessory before quiescing the database by hand.
- **Only one replicator may write to a replica path.** Two writers corrupt the
  generation history. A practice or rehearsal host needs its own config file
  writing to its own path, and a host move stops the old replicator before the
  new one starts.
- **Client-side encryption is unavailable.** Age encryption was removed in
  0.5.1+ during the LTX refactor. The replica is protected by GCS
  server-side encryption and IAM scope, nothing more — so the SERVICE ACCOUNT
  whose key file sits at `/etc/litestream/gcs-key.json` must stay scoped to
  `gs://$SWAY_GCS_BUCKET_DB` and never be reused. (An earlier version of this said "HMAC
  key". Nothing here authenticates with one: the native `gs` client reads
  Google's standard credential chain, and the HMAC/S3 route is the one that
  could not be made to work at all.)
- **Litestream replicates faithfully, including mistakes.** If the storage
  volume goes missing and the app seeds an empty database, that empty database
  is what gets replicated. The guard against that is
  `RequiresMountsFor` on the docker unit, which stops the unit from starting while
  the storage mount is missing.

## Local rehearsal evidence

These checks use private synthetic files, a fake S3 client and a local encrypted destination. The optional Docker check uses the deployment's pinned Litestream image and an isolated file replica.

1. Run `ruby scripts/backup_rehearsal/faults.rb` in the reviewed checkout. Check upload failures, the size floor, scheduled and missed check-ins, and the distinct replica alarms. The real heartbeat model writes to an isolated in-memory SQLite database. The notification transport and missed-run receiver are simulated.
2. Give [[scripts/backup_rehearsal/prepare.rb]] an empty, owner-only directory under the Mac temporary directory with the name `sway-rehearsal-` followed by 24 random lowercase hex digits. Retain the fixture directory for isolated restore. Temporary storage may disappear at reboot.
3. Run [[scripts/backup_rehearsal/manifest.rb]] with `seal` and the directory once. Save the resulting digest independently. Verification with `verify`, the directory and the saved digest checks the fixed legislation bytes, committed row, SQLite integrity and decrypted fixture snapshot. A newly computed digest cannot replace a missing trusted digest.
4. After separate approval, [[scripts/backup_rehearsal/litestream.sh]] runs the image without a network or pull. The restore mount is read-only. Confirm the replica file hashes are unchanged and the restored database contains exactly the committed marker. Recheck the independent manifest.
5. [[scripts/backup_rehearsal/check_alert.rb]] tests the acknowledgment deadline without showing a dialog. A separately approved [[scripts/backup_rehearsal/alert.rb]] dialog measures local acknowledgment only. The normal notification path and the five-minute recovery objective require independent timing evidence.
6. On failure, stop and retain the directory and stopped fixture containers. Verify the original manifest and unchanged deployment settings. Use a new directory for another attempt. No production setting or scheduled job changes during rehearsal.
