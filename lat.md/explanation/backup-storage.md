---
lat:
  mode: explanation
---
# Private backup objects

[[lib/sway_backup_storage.rb|SwayBackupStorage]] provides S3 operations for private backup objects. It shares the listing record with [[sway-google-cloud-storage|the existing storage client]]. Public assets stay on their existing backend.

The client uses the [[deploy-configuration#Private Litestream replica selection|validated HTTPS endpoint]] and path-style requests. [[lib/sway_deploy_config.rb|Endpoint validation]] is independent of the Litestream backend selection, so an object client can be tested without switching replication. Its process supplies its own backup credentials. It has no access to the Litestream writer file through this interface. Missing settings stop construction before the SDK can search for ambient credentials. The storage policy determines the prefixes and operations allowed to each identity.

An upload streams a file. A download goes to a private temporary file beside the destination so a single rename publishes the complete object. An interrupted request leaves any existing destination intact. [[spec/lib/sway_backup_storage_spec.rb|The isolated examples]] exercise failures without a storage server.

Listings follow continuation tokens across pages. A missing or repeated token on a truncated page makes the inventory unreliable. A single 32-digit hexadecimal ETag can supply the base64 MD5 expected by existing callers. Multipart and opaque tags have no comparable checksum. An ETag alone cannot establish download integrity.

## Role files

[[config/deploy.yml]] mounts individual read-only files under `/etc/sway` in S3 mode. Web needs `snapshot.json` for the pre-migration backup. The job container also needs `legislation.json` and `monitor.json`.

Both roles receive the trusted `replica-ca.pem` and a dedicated `backup-target.env`. That file carries only the S3 backend, endpoint, optional signing region, Tailscale address, replica bucket and prefix from the [[deploy-configuration#Private Litestream replica selection|deployment pins]]. The deployment passes the expected target fingerprint independently through `SWAY_LITESTREAM_TARGET_ID`. The build and the web dashboard need none of these files. The replica writer keeps its own package.
