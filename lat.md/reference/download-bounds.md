---
lat:
  mode: reference
---
# Download bounds

Attachment limits must constrain received bytes and elapsed download time while the response is arriving.

- A limit checked after `response.body` has been read does not bound download memory, and idle socket read timeouts do not bound slow dribbling downloads.
- The streaming callback must enforce received-byte limits (`MAX_ATTACHMENT_BYTES = 32.megabytes`), preserve HTTP-status handling, and avoid accumulating a failed or retried body.
- Attachment downloads enforce a 30-second elapsed ceiling across the redirect walk, checked around the redirect loop, inside the chunk callback, and after provider pacing before each HTTP attempt. Expiry at the pacing check counts one deferred download and zero additional requests. Expiry during an attempt counts only the request.
- Hearing attachment downloads allow up to two attempts per hop via `LEGISTAR_ATTACHMENT_DEFAULTS`. All attempts share the same elapsed ceiling.
- Bill discovery and bill-PDF fetching use the Legistar connection profile. The pipeline and background import limit these connections to two retries via [[pipeline-request-traffic#Counting network attempts]]. Outside that scope the profile allows three retries.
- The retry divergence is compensated by [[attachment-attempts#Attachment download attempts#Later retry selection rules|RetryFailedAttachmentsJob]]: hearing attachments have an asynchronous scheduled retry mechanism (14-day lookback, 4-hour delay / 24-hour wait window) that pays for the lower immediate retry count, whereas bill discovery has no separate asynchronous recovery pass.
- Refusal errors for size and elapsed time are dedicated `StandardError` subclasses (not Faraday timeout or transport retry exceptions), translated to subclasses of `Legistar::AttachmentFetch::Rejected` so `faraday-retry` does not multiply the bound.
- Tests cover oversized streamed responses, slow responses across redirects, waits past the elapsed ceiling, and request counts when dispatch is skipped.
- Evidence: `lib/sway/faraday_stack.rb`, `app/services/bounded_response_body.rb`, `app/services/legistar/attachment_fetch.rb`, `app/services/fetch_hearings_service.rb`, `app/services/fetch_bills_service.rb`, `app/jobs/retry_failed_attachments_job.rb`, and `app/services/fetch_law_corpus_service.rb`, with `spec/lib/sway/faraday_stack_spec.rb`, `spec/services/legistar/attachment_fetch_spec.rb`, `spec/services/fetch_hearings_service_spec.rb`, `spec/jobs/retry_failed_attachments_job_spec.rb`, and `spec/services/fetch_law_corpus_service_spec.rb`. Verify the current Faraday callback contract before changing the downloader.
