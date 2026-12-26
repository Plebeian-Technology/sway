# Pipeline request traffic

[[app/services/legislation/traffic.rb#Legislation#Traffic]] groups legislative source activity by pipeline run, stage and provider. Deleting a run removes its counts. Health reflects the provider's current state.

[[app/jobs/run_legislation_pipeline_job.rb#RunLegislationPipelineJob#execute_pipeline_run]] sets the stage before dispatch, including automatically selected stages. The context lives in [[app/models/pipeline/current.rb]] only for this execution. Its local cache disappears on failure, resume or completion. Counter increments persist immediately so a polling admin can see a long fetch in progress. A counter write failure logs the error class and lets the fetch continue.

The counters cover legislative source clients. LLM SDK requests are outside their scope.

## Private HTTP proxy

[[lib/sway/faraday_stack.rb]] applies the optional HTTP proxy to source connections for bills, hearings, attachments and law downloads. The same connections handle single imports and scheduled retries outside a tracked run.

The [[legislation-proxy#Route legislation requests through Tailscale|Tailscale deployment guide]] covers enrollment and verification. An unset `LEGISLATION_HTTP_PROXY` preserves Faraday's ordinary routing. A configured address must be an HTTP origin without credentials. Faraday keeps the explicit proxy across redirects and retries. A failed proxy connection fails the request, including when discovery switches from Legistar to DocketCity. The existing provider limits still apply.

The proxy belongs to the source client. It also covers other callers of the shared Legistar and Congress.gov profiles. Registration, language models, the local PDF extractor and unrelated background clients keep their own network settings.

[[deploy/egress/guard.rb]] accepts HTTPS tunnels on port 443. It resolves the destination locally, prefers IPv4 and gives Tailscale a numeric address to keep the tunnel on the verified family. Each new tunnel requires a running client and an online exit before and after connection. A fixed selector must also match the exit's Tailscale address.

The guard shares the connection deadline between available address families. Each family gets one verification attempt before the guard divides its remaining time among distinct addresses. It can retry another IPv4 address or verify IPv6 separately when IPv4 fails. Either side closing the stream ends the tunnel.

The stock Tailscale HTTP proxy can dial directly if the exit route disappears between checks. [[deploy/egress/Dockerfile]] connects only that listener to [[deploy/egress/proxy_dial.go]]. The dialer requires a userspace route and sends TCP connections exclusively through Tailscale's network stack. Control traffic keeps the daemon's usual dialer.

[ipify](https://www.ipify.org/) sees a direct and a proxied lookup for the selected family. The guard rejects equal IPv4 addresses and IPv6 addresses sharing a /64. A missing route, timeout or invalid result blocks that family. The guard caches successful checks by exit ID and family for one minute and retains the last verified routed address and time per family for the current exit. The direct address never enters the cache.

Only the worker holding the verification lock can update or clear the cache. Atomic replacement lets status read the last complete record during a refresh. A failed lookup leaves the other family's verification valid for the same exit. An offline or changed exit invalidates both families during verification.

The [[deploy/legislation-proxy.sh|launcher]] disables subnet routes because a more specific route could send provider traffic through another router while ipify still sees the selected exit. The guard checks the effective preference at each exit check and blocks connections if policy enables subnet routes.

The private listener answers `GET /status` for [[app/services/legislation_proxy_status.rb]]. It checks local Tailscale status and reports cached observations only for the same online exit. The timestamps describe previous checks, even after the one-minute authorization expires. Polling neither authorizes tunnels nor calls providers or ipify.

The guard counts established tunnels and rejected CONNECT attempts across clients since the launcher started. A lock and atomic file replacement preserve concurrent increments. A worker skips an increment if it cannot get the lock within 100 ms so prolonged contention cannot stall a tunnel. TCP probes, other HTTP methods and disconnects after establishment leave these counters alone. Tunnel counts cannot identify the caller or measure provider responses.

The direct lookup measures the container's path to the internet. Split routing, changes between checks and already open tunnels limit what a comparison can prove. The exit operator and IP lookup service can observe connection metadata.

## Counting network attempts

[[app/services/legislation/traffic_middleware.rb]] runs inside the retry and redirect handlers. In a tracked run, each attempt that reaches a transport counts once, including timeouts. A paused source can have zero attempts for the stage.

The [[legislation-provider-gate#Legislation provider gate]] groups Legistar API, public site and attachment hosts together. DocketCity has an independent allowance. Other legislative sources use their hostname. Grouping removes a trailing DNS dot and ignores case. No request path, query, credential or response body is stored in the counters.

The middleware sets `User-Agent: Sway/1.0 (+https://sway.vote)` on each
Legistar attempt, including Gateway lookups, reader requests and attachment
redirects. Other hosts keep their own headers. The identifier carries no
credentials. [[legistar-client-design#Baltimore API access]] describes the
optional token and its narrower scope.

All Legistar requests through this middleware share the gate, even without a traffic context. Neither [[app/jobs/import_bill_and_run_pipeline_job.rb#ImportBillAndRunPipelineJob#import_under_locale_lock|background bill lookup]] nor the [[app/services/legislation/baltimore_reader_api.rb|reader API client]] has a pipeline run ID, so neither writes run counters. The [[baltimore-readers#Recover Baltimore bill text|desktop browser fallback]] manages its own pacing outside Rails.

GET profiles built for the pipeline allow at most two retries, retaining any lower profile limit. A 429 goes straight to the caller so the shared pause governs the next request. A blocked file transfer or a download skipped after its time budget contributes to deferred downloads. Failed requests that already reached the provider count as attempts.

## Reusing public records

Reusing a law corpus counts once, whether the source confirms it is unchanged or the pipeline uses a verified local copy during an outage.

A cache hit represents a reused result or artifact. Its size can range from a single verified PDF to a complete catalog, so it cannot be converted directly into a count of avoided HTTP requests.

[[app/services/legistar/client.rb]] shares successful collection reads and hearing event details across stages, keyed by origin, tenant, resource and parameters. The execution stores up to 16 MiB of serialized results and returns independent copies so filters in one stage cannot mutate later results.

[[app/services/legislation/docket_city.rb#DocketCity#matters|DocketCity catalog reads]] reuse each municipality's complete validated catalog for one hour from its source check. The optional shared copy retains the rows' Gateway URLs so each consumer can verify the tenant and parse the full catalog. Optional slugs and passage dates come from the parsed records, so the shared copy omits invalid values. Its remaining lifetime caps the local cache entry. A failed page leaves no partial catalog. The mirror can lag behind official records as described in [[fetch-bills-service-overview#Direct municipal discovery]].

Bulk Legistar discovery can reuse validated, nonempty public Matters pages for one hour under the exact tenant and paging query. The [[app/services/legistar/client.rb#Client#shared_collection|client]] shares only the public discovery fields and revision markers from anonymous reads at the official origin. Live and shared Matter fingerprints use those same fields.

A replayed page carries its source observation time. [[app/services/legislation/adapters/generic_legislation_adapter.rb#GenericLegislationAdapter#build_legistar_metadatas_within_budget|Discovery]] compares it to the last observation for the same locale, bill number and matter ID. A newer local revision wins. If a recently updated Bill row disagrees with the incoming title, status or [[fetch-bills-introduction-date-coercion#Coercing Legistar's MatterIntroDate|normalized introduction time]], discovery rechecks the matter and its attachment list upstream. A failed lookup defers the conflicting matter and preserves its current PDF selection while discovery processes the rest of the page. A successful empty attachment list can clear the selection. Missing status and date values leave existing fields alone. This protects [[import-bill-by-external-id#Import one bill without a pipeline run|exact imports]] that only updated the database.

A shared attachment list belongs to one matter revision. Discovery keeps its source check time for the local [[legislation-fetch-time-budgets#Incremental Baltimore discovery|Baltimore reconciliation interval]]. For Annapolis matters with prior official metadata, bulk attachment lookups use the upstream API because the attachment list can change independently of the Matters page. Exact imports and single-bill discovery also use the upstream API. Shared rows use recognized public attachment fields and [[app/services/legistar/attachment_url.rb#AttachmentUrl#public_pdf_attachment?|tenant-specific public PDF URLs]]. Lists with signed links, private rows or unknown fields stay available through the upstream API.

Only live attachment lookups enter the [[app/services/legislation/traffic.rb#Traffic#legistar_read|run-local cache]]. A hearing sweep needs a live result because it may retract previously collected testimony when a newer list omits an attachment. A live result can serve subsequent stages of the same run.
