---
lat:
  mode: explanation
---

# Mobile Sentry init design

`mobile/src/observability/sentry.ts` sets up Sentry (the crash and error reporting service) deliberately bare:

- No session replay, so a user's on-screen actions are never recorded.
- Only 20% of traces are sampled in production, to keep bandwidth and cost
  down.
- [[mobile/src/observability/sentry.ts#initSentry]] uses the Sentry SDK to send errors to local Rustrak in development and on virtual devices, including release-mode simulator bundles. Only physical devices running a release bundle can use hosted Sentry.
- [[mobile/src/observability/local_error_dsn.ts#dsnForThisPlatform]] maps `localhost` and `127.0.0.1` to `10.0.2.2` only on an Android emulator. The guard also accepts explicit `10.0.2.2` only on an Android emulator. Loopback addresses remain available on iOS and physical devices. A missing or nonlocal collector address leaves reporting off. A failed local send never switches destinations.

For how the push-token breadcrumb hook (`scrubPushTokenBreadcrumb`) keeps native push tokens out of Sentry events, see [[docs/explanation/sway-error-scrubber-design.md|SwayErrorScrubber design notes]].

Uploading source maps from real release builds is the build pipeline's job, via the Expo plugin, not this file's. The values that job and this file need reach the build as described in [[mobile-sentry-init-design#Why the store build requires the Sentry values]].

## How Android emulator release builds reach the collector

Android release builds block HTTP by default. The local emulator reaches the collector through `10.0.2.2`, Android's alias for the host machine's loopback interface.

[[mobile/app.config.ts#withAndroidEmulatorReleaseNetwork]] adds a release manifest overlay during a local prebuild with `SWAY_ANDROID_EMULATOR_RELEASE=1`. The overlay permits HTTP only to `10.0.2.2`. Debug builds use Expo's Metro manifest, and EAS builds use Android's secure defaults. A prebuild with the flag unset removes the generated overlay.

The opt-in prebuild from the repository root is `SWAY_ANDROID_EMULATOR_RELEASE=1 pnpm --dir mobile exec scripts/with-vault-env.sh APPLE_BUNDLE_ID -- expo prebuild --platform android --no-clean --no-install`. The subsequent `pnpm --dir mobile run android --variant release` builds the emulator app from that native project.

## Why debug: true only in the local-collector branch

The SDK normally stays silent when a send fails, even when the collector address is valid.

Development bundles enable SDK debug logging so failed sends are visible in Metro. Release bundles on virtual devices still send to the local collector with SDK debug logging off.

`environment: "development"` is set explicitly for the same reason as the Ruby side: Sentry writes `"production"` when nothing sets this, so every stored development error was labelled production until someone read one.

## Why the replay opt-out sits at the root, not under _experiments

Session replay is turned off explicitly (`replaysSessionSampleRate: 0`, `replaysOnErrorSampleRate: 0`) at the ROOT of the `Sentry.init` config, not under `_experiments`.

This SDK marks the `_experiments` copies of those settings deprecated and says they go in the next major version, so writing them there would mean a privacy setting that disappears on an upgrade with nothing to show for it. The `MobileReplay` integration loads either way; a rate of zero is what stops it recording.

The production branch (`initSentry`'s non-`__DEV__` path) carries the same placement note, since it is the branch that reports to Sentry for real and so is the one that matters most.

## Why the Metro config comes from Sentry

`mobile/metro.config.js` builds its config with Sentry's `getSentryExpoConfig` rather than Expo's own `getDefaultConfig`, so every release bundle carries a Debug ID.

The Sentry helper calls Expo's default config and adds a serializer that stamps each bundle and its source map with a matching Debug ID. The build uploads the map under that ID and an event from the bundle names the same ID, which is how Sentry finds the map for a production stack trace. Without the stamp the match is not guaranteed, and a trace can stay minified even though the upload succeeded. NativeWind still wraps the result.

## Why the DSN is trimmed at config time

`mobile/app.config.ts` strips whitespace from `SENTRY_DSN_MOBILE` before it becomes `extra.sentryDsn`, and a blank value reads as absent.

A newline pasted into the vault item along with the DSN would otherwise ride into the binary unseen. The browser build lost its reporting that way — [[browser-error-reporting#A trailing newline in a DSN turns reporting off without saying so]]. Reading blank as absent makes `initSentry` return early exactly as it does when the variable is unset, so the two cases look alike.

## Why the store build requires the Sentry values

The store build scripts ask `with-vault-env.sh` for all four Sentry values, so a vault missing any of them stops the build instead of shipping an app that reports nothing.

`app.config.ts` treats Sentry as optional: the plugin is added only when a token exists, and `initSentry` returns without a DSN. That keeps development runs and type checks free of Sentry. A store build is different, because a missing value would ship without crash reports or readable traces, and the gap would surface during an incident. A fork without a Sentry project exports the four names itself, or drops them from the build scripts' lists.

The organization and the auth token are shared with the web build, read from `SWAY_SENTRY_ORG` and `SWAY_SENTRY_AUTH_TOKEN`; an organization token uploads to every project in it. The project has a mobile-only item. The web project item is `SWAY_SENTRY_PROJECT`, and an item name may not contain another's, so the mobile one is `SWAY_MOBILE_SENTRY_PROJECT`. Both builds export the token as `SENTRY_AUTH_TOKEN` because `sentry-cli` fixes that name. The item list is in [[settings-and-secrets#Mobile Sentry credentials]].

## Why `@sentry/cli` is a direct dependency

`mobile/package.json` lists `@sentry/cli` itself, pinned to the version `@sentry/react-native` pins, although only Sentry's iOS build phase uses it.

That build phase resolves `@sentry/cli` from `mobile/ios` with Node's ordinary lookup, under `set -e`, before it tries its own pnpm fallback. pnpm links a package's dependencies only inside that package, so a transitive `@sentry/cli` cannot be found from `mobile/ios`: the lookup throws `Cannot find module '@sentry/cli/package.json'` and the archive fails. A direct dependency puts it at `mobile/node_modules/@sentry/cli`. Upgrading `@sentry/react-native` means moving this pin to the version it names.
