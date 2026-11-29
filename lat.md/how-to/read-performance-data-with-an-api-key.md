---
lat:
  mode: how-to
---

# Read performance data with an API key

Authenticate automated agents against Sway's admin performance JSON endpoints using a bearer API key without opening a browser session.

Background on phone-list authorization, PDF extraction telemetry, pipeline run summaries, and Rails Pulse isolation lives in [[lat.md/explanation/identity-and-access]], [[lat.md/explanation/pdf-extraction-mutool-ocr-fallback#Where extraction measurements are stored]], [[lat.md/explanation/pipeline-runs-index-only-surface]], and [[lat.md/explanation/rails-pulse-spike]].

## Steps

Follow these steps in order to provision a key for an admin operator, store it outside the repository, query the JSON endpoints, and revoke the key when no longer needed.

1. Make sure the operator's account phone is on the lists for your environment (see [[lat.md/reference/settings-and-secrets#Phone lists that decide access|settings-and-secrets]] and [[lat.md/explanation/identity-and-access#The phone number is the account#Admin and API phone lists represent separate privileges|Admin and API phone lists represent separate privileges]]):
   - In production, the phone must be on both `ADMIN_PHONES` and `API_USER_PHONES`, because `/api_keys` requires `API_USER_PHONES`.
   - In development, the phone needs only `ADMIN_PHONES`, because `sway:dev:api_key` skips `API_USER_PHONES`. Also set `API_KEY_HMAC_SECRET_KEY` in `.env.development`, the file the dip containers load, and restart the stack, because the task aborts without it and the web server must check keys with the same value (see [[lat.md/explanation/api-key-hmac-secret-handling]]).

   An API key owned by a non-admin receives `403` with error code `"forbidden"`, and a `.json` request with no key receives `401` with error code `"unauthenticated"`.
2. Provision the API key for that operator account:
   - In development, run `bin/rails sway:dev:api_key PHONE=...` (via `dip run rails sway:dev:api_key PHONE=...` when using the local Docker stack) and filter stdout with `grep '^SWAY_API_'` rather than evaluating all stdout.
   - In production, sign in as that operator and create the key at `/api_keys`. The raw token is shown once at creation time, and each user can hold only one developer key.
3. Store the credentials outside the repository, for example in `~/.config/sway/credentials` with file mode `600`, defining `SWAY_API_KEY` and `SWAY_API_BASE_URL` for the target host (`https://localhost:3333` in development).

   ```sh
   mkdir -p ~/.config/sway
   chmod 700 ~/.config/sway
   cat <<'EOF' > ~/.config/sway/credentials
   SWAY_API_KEY=<paste-token>
   SWAY_API_BASE_URL=https://localhost:3333
   EOF
   chmod 600 ~/.config/sway/credentials
   ```

   The file only defines the variables. Load them into the shell, once per shell session, before you run the commands in the steps below:

   ```sh
   set -a; . ~/.config/sway/credentials; set +a
   ```

   Once loaded, the `sway-api` command reads the same two variables and can replace `curl` below (see [[lat.md/how-to/use-the-sway-api-cli]]).

4. When targeting `https://localhost:3333` in development, point Ruby and `curl` at the local mkcert root CA (`SSL_CERT_FILE="$(mkcert -CAROOT)/rootCA.pem"`), because Ruby's OpenSSL does not read the macOS keychain. Put it in front of each command in step 5, as in `SSL_CERT_FILE="$(mkcert -CAROOT)/rootCA.pem" curl -fsS ...`, rather than exporting it: it replaces the default CA bundle, so every other host would then fail certificate checks.

5. Call each JSON endpoint with `curl -H "Authorization: Bearer $SWAY_API_KEY"` and the query parameters it accepts:
   - `GET /admin/pdf_extraction.json` accepts `time_range` (`24h`, `7d`, `30d`, or `all`; defaults to `30d`) and `extractor` (`MupdfExtractor`, `TestimonyTextExtractor`, or `TestimonyOcrProbe`), returning `time_range`, `time_ranges`, `extractor`, `groups`, and `slowest`:

     ```sh
     curl -fsS -H "Authorization: Bearer $SWAY_API_KEY" \
       "$SWAY_API_BASE_URL/admin/pdf_extraction.json?time_range=7d&extractor=MupdfExtractor"
     ```

   - `GET /pipeline_runs.json` takes no query parameters and returns the latest 50 runs under the top-level `runs` key:

     ```sh
     curl -fsS -H "Authorization: Bearer $SWAY_API_KEY" \
       "$SWAY_API_BASE_URL/pipeline_runs.json"
     ```

   - For request, SQL, and job timings from Rails Pulse, use the separate Rails Pulse API described in [[lat.md/how-to/verify-operational-visibility#Reading the Rails Pulse dashboard]].

6. Revoke a key by deleting it on `/api_keys` (or, in development, by re-running `sway:dev:api_key` to destroy and replace the user's developer key).
