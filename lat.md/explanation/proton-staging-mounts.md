# Encrypted snapshot mounts

In private S3 mode, [[config/deploy.yml]] adds two bind mounts to the job container when SWAY_PROTON_STAGING equals enabled. Other deployments keep the worker isolated from the staging directory.

The read-only /etc/sway/proton directory supplies the public recipient certificate and acknowledgements. The writable /var/lib/sway/proton-stage directory holds private scratch and sealed output outside database storage. Neither mount gives the worker a recovery key or a synced destination.

[[proton-snapshot-export#Twice-daily snapshot staging]] describes the worker checks. [[spec/config/proton_staging_spec.rb]] covers the default, explicit selection and rollback.

The [[docker/dockerfiles/production.alpine.dockerfile|runtime image]] includes the OpenSSL executable. Its build checks the CMS command so a missing executable fails before the first scheduled export.
