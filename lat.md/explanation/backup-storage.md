---
lat:
  mode: explanation
---
# Private backup objects

[[lib/sway_backup_storage.rb|SwayBackupStorage]] provides S3 operations for private backup objects. It shares the listing record with [[sway-google-cloud-storage|the existing storage client]]. Public assets stay on their existing backend.

The client requires S3 mode and uses the [[deploy-configuration#Private Litestream replica selection|validated HTTPS endpoint]] with path-style requests. Returning Rails backups to Google requires the previous release. Changing the replica selection alone leaves these clients inactive. A missing or mismatched target stops the request before the client reads credentials. [[backup-storage#Role files]] separate the identities. The storage policy determines the prefixes and operations allowed to each identity.

An upload streams a file. A download goes to a private temporary file beside the destination so a single rename publishes the complete object. An interrupted request leaves any existing destination intact. [[spec/lib/sway_backup_storage_spec.rb|The isolated examples]] exercise failures without a storage server.

Listings follow continuation tokens across pages. A missing or repeated token on a truncated page makes the inventory unreliable. A single 32-digit hexadecimal ETag can supply the base64 MD5 expected by existing callers. Multipart and opaque tags have no comparable checksum. An ETag alone cannot establish download integrity.

## Role files

[[config/deploy.yml]] mounts individual read-only files under `/etc/sway` in S3 mode. Web needs `snapshot.json` for the pre-migration backup. The job container also needs `legislation.json` and `monitor.json`.

Both roles receive the trusted `replica-ca.pem` and a dedicated `backup-target.env`. That file carries only the S3 backend, endpoint, optional signing region, Tailscale address, replica bucket and prefix from the [[deploy-configuration#Private Litestream replica selection|deployment pins]]. The deployment passes the expected target fingerprint independently through `SWAY_LITESTREAM_TARGET_ID`. [[lib/sway_backup_storage.rb#SwayBackupStorage#client|The client]] checks the fingerprint when opening a backup connection. Missing, blank and mismatched values all raise `ArgumentError` before the client reads a role file. The build and the web dashboard need none of these files. The replica writer keeps its own package.

The client accepts a regular CA bundle owned by root or the application account without group or world write permission. The SDK verifies the peer against that bundle. Each role file must be a single-link regular file owned by the application account with mode 0400 or 0600. A missing file or malformed identity stops the operation before SDK construction, so an ambient credential cannot take its place.

The JSON object has exactly four fields. The `role` matches the filename stem, and `target` matches the replica fingerprint. The `access-key-id` starts with `snap_`, `leg_` or `mon_` respectively for snapshot, legislation or monitor. A suffix of 8 to 16 letters, digits, underscores or hyphens identifies the key. The `secret-access-key` contains 32 to 128 base64 or URL-safe characters. These checks catch accidental file swaps. Only server-side grants can limit each key's permissions.
