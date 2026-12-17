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

When `IOS_SIMULATOR_DESTINATION` is unset, [[mobile/scripts/test-ios-ui.sh]] excludes `iPhone Duo` and picks the highest available iPhone simulator. The script also unsets `SENTRY_DSN_MOBILE` and `SENTRY_AUTH_TOKEN`. The simulator can still report errors to [[mobile-sentry-init-design#Mobile Sentry init design|local Rustrak]] when `RUSTRAK_DSN_MOBILE` is configured.

The simulator suite covers recovery from expired phone verification, vote badge updates after returning to the bill list, and cancellation and confirmation of account deletion. For an App Store candidate, complete the live passkey and SMS flow, open a production universal link and push notification, and check VoiceOver and large text on a physical iPhone.
