---
lat:
  mode: explanation
---
# Twice-daily snapshot staging

[[app/jobs/proton_snapshot_job.rb#ProtonSnapshotJob|The production job]] wakes at midnight and noon UTC. Staging stays disabled by default. The job leaves the six-hourly database backup in place.

The worker reads a mounted /run/sway/proton/status.json. Only literal true values for enabled, manual_expiry_acknowledged and outside_sync allow staging. The same read-only mount supplies recipient.pem. The private /sway/proton-stage mount holds encrypted files for separate collection. This host has no sync tree or online dependency. The operator confirms separation because the worker cannot inspect a remote sync tree.

The queue timestamp fixes the UTC slot. A delayed job for a closed slot fails. [[app/services/proton_snapshot_export.rb#ProtonSnapshotExport|The exporter]] refuses future, misaligned and missed slots. In local mode it also checks connectivity and disjoint directories before publication.

[[app/services/database_backup_service.rb#DatabaseBackupService|The SQLite snapshot operation]] closes and validates a consistent copy before encryption. The plaintext temporary file exists only during preparation in a normal run. An interrupted process can leave a private temporary file that needs recovery review.

OpenSSL CMS encrypts the copy with AES-256-GCM for a public recipient certificate. Recovery requires a separately held private key. Publication links the completed ciphertext without replacing a previous file. A receipt binds the UTC slot, the original creation time, source path, recipient and ciphertext digest. A receipt checksum detects accidental changes to the original timestamp and other fields. It assumes trusted local write access. A partial publication blocks reuse.

The 336-hour deadline starts when staging begins. A retry cannot extend it. An overdue file blocks further staging at the next check. Removal remains manual. The worker never uploads, syncs or deletes snapshots and cannot establish provider expiry. [[spec/services/proton_snapshot_export_spec.rb|The fixture rehearsal]] checks recovery of committed WAL rows, an interrupted connection, duplicate attempts and tampered output.

[[scripts/proton/serve.py|The forced SSH command]] releases only the current sealed slot. [[scripts/proton/collect.py|The Mac collector]] checks the pinned source identity, receipt and bytes. [[scripts/proton/publish.py|Exclusive publication]] preserves an existing copy. A local queue marker records file size and modification time. It cannot confirm cloud arrival. [[collect-proton-snapshots#Collect encrypted snapshots|Collection setup]] covers scheduling and rollback.
