---
lat:
  mode: explanation
---
# Twice-daily snapshot staging

[[app/services/proton_snapshot_export.rb|Proton snapshot staging]] is disabled by default and absent from the active schedule. It only prepares encrypted files. No provider upload, sync operation or expiry action runs.

The intended UTC slots are midnight and noon. A slot identifies one attempt across retries. Staging refuses a future, misaligned or missed slot and rechecks connectivity before publication. A missing expiry proof leaves the service disabled. Only a separate provider rehearsal can establish removal of all recoverable copies, including offline and delayed copies.

[[app/services/database_backup_service.rb#DatabaseBackupService|The SQLite snapshot operation]] closes and validates a consistent copy before encryption. A private staging directory must be disjoint from the configured sync tree. The plaintext temporary file exists only during preparation in a normal run. An interrupted process can leave a private temporary file that needs recovery review.

OpenSSL CMS encrypts the copy with AES-256-GCM for a public recipient certificate. Recovery requires a separately held private key. Publication links the completed ciphertext without replacing a previous file. A receipt binds the UTC slot, the original creation time, source path, recipient and ciphertext digest. A receipt checksum detects accidental changes to the original timestamp and other fields. It assumes trusted local write access. A partial publication blocks reuse.

The 336-hour deadline starts when staging begins. A retry cannot extend it. The receipt records a deadline but cannot enforce provider deletion. [[spec/services/proton_snapshot_export_spec.rb|The fixture rehearsal]] checks recovery of committed WAL rows, an interrupted connection, duplicate attempts and tampered output.
