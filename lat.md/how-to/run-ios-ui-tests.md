---
lat:
  mode: how-to
---

# Running the iOS XCUITest suite

Run the native iOS UI tests in [[mobile/ios-uitests]] against an iOS simulator using the in-process mock HTTP server, with no Docker stack or Metro server required. Background: [[mobile-expo-config#Why SwayUITests lives in an Expo config plugin]].

1. Confirm `APPLE_BUNDLE_ID` is set in `mobile/.env.local` or exported in your shell.
2. Prebuild the generated `mobile/ios/` project if it is absent or stale:
   ```zsh
   pnpm --dir mobile run clean:ios
   ```
3. Run the full `SwayUITests` suite on an available iPhone simulator:
   ```zsh
   pnpm --dir mobile run test:ios-ui
   ```
4. Pass `-only-testing:` to run a single test class or method, or set `IOS_SIMULATOR_DESTINATION` to pin a simulator:
   ```zsh
   pnpm --dir mobile run test:ios-ui -only-testing:SwayUITests/AuthUITests
   ```
5. Pass `--prebuild` to regenerate `mobile/ios/` before testing:
   ```zsh
   pnpm --dir mobile run test:ios-ui --prebuild
   ```

Because Expo 55 does not yet adopt `UIScene` (which iOS 27 requires at launch), [[mobile/scripts/test-ios-ui.sh]] prefers an available non-Duo iPhone simulator below iOS 27 when `IOS_SIMULATOR_DESTINATION` is unset; it also unsets `SENTRY_DSN_MOBILE` and `SENTRY_AUTH_TOKEN` so the non-dev UI-test bundle never reports errors to Sentry.
