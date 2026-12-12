# Pipeline request traffic

[[app/services/legislation/traffic.rb#Legislation#Traffic]] groups legislative source activity by pipeline run, stage and provider. Deleting a run removes its counts. Health reflects the provider's current state.

[[app/jobs/run_legislation_pipeline_job.rb#RunLegislationPipelineJob#execute_pipeline_run]] sets the stage before dispatch, including automatically selected stages. The context lives in [[app/models/pipeline/current.rb]] only for this execution. Its local cache disappears on failure, resume or completion. Counter increments persist immediately so a polling admin can see a long fetch in progress. A counter write failure logs the error class and lets the fetch continue.

The counters cover legislative source clients. LLM SDK requests are outside their scope.

## Private HTTP proxy

[[lib/sway/faraday_stack.rb]] applies the optional HTTP proxy to source connections for bills, hearings, attachments and law downloads. The same connections handle single imports and scheduled retries outside a tracked run.

The [[legislation-proxy#Route legislation requests through Mullvad|Mullvad deployment guide]] covers enrollment and verification. An unset `LEGISLATION_HTTP_PROXY` preserves Faraday's ordinary routing. A configured address must be an HTTP origin without credentials. Faraday keeps the explicit proxy across redirects and retries. A failed proxy connection fails the request, including when discovery switches from Legistar to DocketCity. The existing provider limits still apply.

The proxy belongs to the source client. It also covers other callers of the shared Legistar and Congress.gov profiles. Registration, language models, the local PDF extractor and unrelated background clients keep their own network settings. The application cannot verify the proxy's upstream route from its connection alone.

## Counting network attempts

[[app/services/legislation/traffic_middleware.rb]] runs inside the retry and redirect handlers. Each attempt that reaches a transport counts once, including attempts that time out. A paused source can have zero attempts for the stage.

The [[legislation-provider-gate#Legislation provider gate]] groups Legistar API, public site and attachment hosts together. DocketCity has an independent allowance. Other legislative sources use their hostname. Grouping removes a trailing DNS dot and ignores case. No request path, query, credential or response body is stored in the counters.

[[app/jobs/import_bill_and_run_pipeline_job.rb#ImportBillAndRunPipelineJob#import_under_locale_lock|The background import]] shares the provider gate during bill lookup. Its temporary context has no run ID, so these requests do not write run counters.

GET profiles built for the pipeline allow at most two retries, retaining any lower profile limit. A 429 goes straight to the caller so the shared pause governs the next request. A blocked file transfer or a download skipped after its time budget contributes to deferred downloads. Failed requests that already reached the provider count as attempts.

## Reusing public records

Reusing a law corpus counts once, whether the source confirms it is unchanged or the pipeline uses a verified local copy during an outage.

A cache hit represents a reused result or artifact. Its size can range from a single verified PDF to a complete catalog, so it cannot be converted directly into a count of avoided HTTP requests.

[[app/services/legistar/client.rb]] shares successful collection reads and hearing event details across stages, keyed by origin, tenant, resource and parameters. The execution stores up to 16 MiB of serialized results and returns independent copies so filters in one stage cannot mutate later results.

[[app/services/legislation/docket_city.rb]] caches the complete validated Baltimore catalog for one hour. A failed page leaves no partial catalog. The next execution can retry once the provider is available. The mirror can lag behind official records as described in [[fetch-bills-service-overview#Baltimore discovery during outages]].
