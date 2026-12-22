# Configure shared bill assets

Use a private RustFS bucket to share bill assets between Sway environments that can reach its HTTPS endpoint. Each Rails installation opts in with a read-only configuration mount.

## Prepare RustFS access

Give each participating installation its own identity for the same dedicated bucket and key namespace.

1. Create a private bucket whose name uses lowercase letters, digits and hyphens. Choose a name distinct from the signed exchange, backup and public asset buckets.
2. Create an identity for each installation. Grant `s3:GetObject` and `s3:PutObject` on `arn:aws:s3:::BUCKET/bill-assets/v1/*` and `s3:ListBucket` on `arn:aws:s3:::BUCKET`, substituting the bucket name. The list grant lets object reads distinguish missing keys from forbidden access. Leave delete, bucket administration and other bucket grants out of the policy.
3. Check that the RustFS listener uses HTTPS on its Tailscale IPv4 address at port 9000 and presents a certificate with that address as an IP subject alternative name. Verify that the Rails containers can reach it. If the runtime sets an HTTP proxy, include this IP in its `no_proxy` setting.
4. Make a protected directory outside the checkout. Install the CA chain as a regular `ca.pem` file without group or world write permissions. Install `config.json` as a single-link regular file with mode 0600 or 0400 and grant the Rails process read access. Fill in the endpoint, bucket and dedicated credentials in this format. The client signs requests in `us-east-1`.

   ```json
   {
     "role": "shared-bill-assets",
     "endpoint": "https://100.64.0.1:9000",
     "bucket": "example-bill-assets",
     "access-key-id": "REPLACE_WITH_DEDICATED_ACCESS_KEY",
     "secret-access-key": "REPLACE_WITH_DEDICATED_SECRET_KEY"
   }
   ```

## Enable in development

The optional [[.dockerdev/compose.shared-bill-assets.yml|Compose overlay]] mounts the configuration into the web and jobs services and one-off Rails commands. Rails ignores the mount in the test environment.

1. Export `SWAY_SHARED_BILL_ASSETS_DEV_DIR` with the absolute host path to the configuration directory and run `dip run dev`. Keep the variable in the same shell for `dip run rails` commands and service restarts.
2. Run the connection check below. To disable sharing, unset `SWAY_SHARED_BILL_ASSETS_DEV_DIR` and recreate the stack with `dip run dev`.

## Enable in production

[[config/deploy.yml|Kamal]] mounts the same configuration into web and job containers. Each application host needs its own copy of the files before rollout.

1. Install the configuration under `/etc/sway/shared-bill-assets` on each application host. Make the directory traversable and the files readable by the Rails container user.
2. Set `SWAY_SHARED_BILL_ASSETS=enabled` in your deploy settings and redeploy. Run the connection check in a Rails app container.
3. Restart Rails processes after changing the CA or rotating credentials. To disable sharing, remove the deploy setting and redeploy.

## Check the connection

The bucket listing checks the configured endpoint, CA and identity without modifying objects or printing credentials.

1. Save the snippet as a Ruby script and pass the script path to `dip run rails runner` in development or `bin/rails runner` in a production Rails container.

   ```ruby
   store = Legislation::SharedAssetStore.open || abort("Shared bill assets are disabled")
   store.client.list_objects_v2(bucket: store.bucket, prefix: "bill-assets/v1/", max_keys: 1)
   puts "Shared bill assets reachable"
   ```
