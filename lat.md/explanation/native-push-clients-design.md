---
lat:
  mode: explanation
---

# Why the native push clients are built the way they are

`NativePushDispatcher` picks the delivery client by `UserDevice.platform`: `FcmClient` for Android, `ApnsClient` for iOS.

Each client raises its own `DeviceNotRegistered` error; `NativePushDispatcher` wraps both into a single `DeviceNotRegisteredError` so `SendNativePushJob` can rescue one class and revoke the dead device — see [[docs/explanation/device-push-token-management.md|device-push-token-management.md]] for what happens on that revocation.

## Why FcmClient caches its OAuth token in process memory, not Rails.cache

`TOKEN_MUTEX` guards an in-process OAuth token cache.

Google hands out tokens per client freely, so each Solid Queue worker process caching its own bearer token is fine — and in-memory caching keeps the live credential off disk (`Rails.cache` is a disk-backed store on the Pi).

## Why ApnsClient keeps one connection pool per thread

Each Solid Queue worker reuses one APNs connection for successive deliveries. The client keeps the size-one pool in fiber-local storage via `Thread.current[]`.

Apnotic requires a setup block when constructing the pool, then invokes it for each newly opened connection. The client uses an empty block because all of its connection settings are supplied as constructor options. The [[spec/services/apns_client_spec.rb|delivery spec]] exercises the real pool with a stubbed APNs connection, so it verifies initialization and reuse without contacting Apple.

A fork reloads registered pools even after the fiber drops its reference. The spec drains its pool before RSpec expires the connection double so later forks can reload safely. Each example restores the original pool and APNs configuration.

## Why FcmClient never logs the push token

Privacy guard: this client never logs the push_token; only the truncated error reason is surfaced (Rails filter_parameters scrubs request-side leaks).
