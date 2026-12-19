# Legislation provider gate

Legislation pipeline workers share provider pacing and outage state across runs because their requests count against the same upstream limits.

[[app/services/legislation/provider_gate.rb#Legislation#ProviderGate]] holds one file lock per provider through the request and spaces Legistar request starts by at least five seconds, including outside tracked runs. Other providers have a one-second minimum. Both add 0.1 to 0.5 seconds. The lock and state files under `storage/legislation-provider-gates` live on the volume shared by Rails processes on the same host. The lock file keeps a stable inode while [[app/services/legislation/atomic_write.rb#Legislation#AtomicWrite]] replaces the state file in one rename. A pacing timestamp written before the request stays available if the worker dies while the request is in flight. Health readers see a complete snapshot even during a request. Ordinary test calls pass through the gate, while focused specs supply their own state directory and clock.

## Provider pauses

A provider can request a pause explicitly, and a failure streak opens the circuit when an outage persists.

HTTP 401, 403 and 429 pause the provider immediately. The Legistar public Gateway is an exception for 401 and 403. Those responses pause Gateway lookups alone because the official API and attachment hosts can remain accessible. All Legistar requests share pacing and provider-wide pauses, including those triggered by 429. The run health indicator shows the provider-wide cooldown.

A failure response can name the next attempt in `Retry-After` as seconds or an HTTP date. Without that header, immediate pauses and streaks of three transient failures use a fifteen-minute cooldown. Connection, TLS and timeout errors, HTTP 408 and 5xx count toward a streak. After the first two failures, the provider waits two seconds and then four seconds plus the sampled jitter from the end of the failed request. The longer of this wait and the provider minimum applies. The shared deadline includes any delay the HTTP retry handler has already spent waiting. A responsive provider resets the streak when it gives no pause instruction.

After the cooldown, the same lock lets one request probe the provider. A responsive provider clears the pause, and a transient probe failure starts a new cooldown. Until the deadline arrives, the caller gets a deferred error before any request is sent. Health shows `probe_due` from the deadline until the probe records its outcome.
