# Consolidate reviewed house organizations

A Sway admin reviews each house record and selects the identity that will become global. [[app/services/house_organization_consolidation.rb#HouseOrganizationConsolidation]] only processes explicit IDs.

1. Rehearse on an isolated snapshot with workers and outbound delivery disabled. Apply the scope, [[db/migrate/20261214000002_create_organization_merges.rb|alias]] and [[db/migrate/20261214000004_mark_house_organization.rb|house marker]] migrations. If the marker migration reports competing alias targets or a local target, have the operator review the reported IDs and resolve the conflict before retrying. Identify the house records from their provenance, memberships, positions and campaigns. Exclude independent chapters even when their names match. Choose the marked global record if present. If the historical global house record has no aliases and still has its historical name, verify its identity and run the normal seed to adopt it before renaming it.
2. Run the [[lib/tasks/consolidate_house_organization.rake|preview]] in the target Rails environment. Replace the placeholders with positive IDs. Separate multiple sources with a colon.

   ```sh
   bundle exec rake 'sway:organizations:consolidate_house[CANONICAL,SOURCE1:SOURCE2]'
   ```

3. Save the counts. Confirm the retained name, icon URL, any attached icon, partner slugs, active admins and pending invitations. All retained admins will manage the global identity. Review changes in who will receive updates. Matching memberships and follows collapse to one per user, preferring the canonical row and then the first listed source. Check role and status, cadence and each event preference. Resolve reported conflicts separately before retrying. Multiple attachments, duplicate pending invitations or two positions for one bill also block the entire operation.

   A follow can conflict with the notification defaults of a user whose active membership on another reviewed record has no follow there. A change to any event setting blocks the merge. Cadence matters when either set of preferences enables an event. For each reported user, confirm the intended settings and reconcile the rows before previewing again.
4. Get operator approval for the exact IDs and resulting permissions before applying outside tests. Pause web writes, imports and schedulers. Drain notification, invitation and asset mirror jobs. Inspect scheduled, failed and retry jobs for old IDs and pause workers. Keep queue state fixed through verification. Take a consistent SQLite backup of the primary and queue databases using the SQLite backup API. Record the UTC cutoff and verify both backups open and pass `PRAGMA integrity_check`.
5. Repeat the preview while writes are paused. Stop if the approved inventory changed. Add the final argument to apply the reviewed set in one transaction.

   ```sh
   bundle exec rake 'sway:organizations:consolidate_house[CANONICAL,SOURCE1:SOURCE2,apply]'
   ```

6. Compare the printed inventory with the preview. Expect one marked global house record and every source in `merged_source_ids`. Verify position IDs, change and delivery history, campaigns, article links, invitations, digest entries and attachment IDs against the backup. Check membership and follow counts after removing exact duplicates. Run the preview again. Repeating the same apply skips already mapped sources.
7. Test former public, membership and signed invitation links with authorized accounts. [[app/models/organization_merge.rb#OrganizationMerge]] maps former organization IDs to the survivor. Old membership IDs resolve under their original organization URL. [[app/jobs/notify_organization_followers_job.rb#NotifyOrganizationFollowersJob]] resolves queued IDs without changing the delivery token. Refresh clients holding deleted duplicate follow IDs before editing preferences. Resume writes and workers after verification.
8. If verification fails, keep writers and workers paused. Restore the paired backups to fresh paths, check integrity and foreign keys, then switch the stopped services to the restored files without reusing stale WAL sidecars. For primary recovery from a replica, see [[litestream-restore#Point-in-time restore]]. Recheck the original inventory and queue before reopening. Rolling back the schema alone cannot reconstruct deleted source rows.
