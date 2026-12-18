# Use the sway-api CLI

Read Sway's API from a shell with `sway-api`, which prints one JSON document per call for `jq`. [[sway-api-client/lib/sway_api_client/cli.rb#SwayApiClient#CLI]] holds the commands.

1. Create an admin API key and store it in your credentials file by following the key and credentials steps in [[lat.md/how-to/read-performance-data-with-an-api-key#Steps]]. In development, also set `SSL_CERT_FILE` on each `sway-api` command, as its mkcert step shows for `curl`, because `sway-api` is Ruby and has the same certificate problem with `https://localhost:3333`. All named commands read admin data, so the key must belong to a Sway admin account.
2. If you did not load the credentials file in step 1, set the key and, for a server other than the default `https://app.sway.vote`, its base URL. The base URL must use https unless its host is `localhost` or `127.0.0.1`:

   ```bash
   export SWAY_API_KEY="<your key>"
   export SWAY_API_BASE_URL="https://sway.example.test"
   ```

3. From the repository root, print the usage to check the setup:

   ```bash
   ruby -I sway-api-client/lib sway-api-client/exe/sway-api --help
   ```

4. Run a command. `sway-api COMMAND --help` lists a command's options:

   ```bash
   ruby -I sway-api-client/lib sway-api-client/exe/sway-api pdf-extraction --time-range 7d --extractor MupdfExtractor
   ruby -I sway-api-client/lib sway-api-client/exe/sway-api pipeline-runs
   ruby -I sway-api-client/lib sway-api-client/exe/sway-api get /pipeline_runs.json
   ```

   To diagnose a queued or stalled run, run [[sway-api-client/lib/sway_api_client/client.rb#SwayApiClient#Client#pipeline_status|pipeline-status]] to check active runs and worker heartbeats. If `queue.available` is false, the API could not read the queue.

   ```bash
   ruby -I sway-api-client/lib sway-api-client/exe/sway-api --pretty pipeline-status
   ```

   `get PATH` reads any path that starts with one slash, for endpoints without a named command.

5. Pipe the output to `jq`, or add `--pretty` to read it directly:

   ```bash
   ruby -I sway-api-client/lib sway-api-client/exe/sway-api pipeline-runs | jq '.runs | length'
   ruby -I sway-api-client/lib sway-api-client/exe/sway-api --pretty pipeline-runs
   ```

6. On failure, read the one-line message on stderr and act on the exit status:

   | Status | Meaning |
   | --- | --- |
   | 0 | success, or help printed |
   | 1 | any other error, including 404 |
   | 2 | unknown command or option, or a bad path |
   | 3 | missing or refused configuration, 401 or 403 |
   | 4 | rate limited; the message gives the seconds to wait |
   | 5 | network error, or a 5xx response |
