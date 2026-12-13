---
lat:
  mode: reference
---

# NotificationPrefsScreen

`NotificationPrefsScreen` (`mobile/src/screens/NotificationPrefsScreen.tsx`) shows mobile notification preferences, device push registration, and organization defaults.

- The top of the screen:

- heading and intro text from `PARITY_COPY.notifications.{title,lead}`
- two switches inside a Card. They become editable after preferences load. The error state offers a retry when loading fails.
- each switch's label and description come from
  `PARITY_COPY.notifications.{botmAnnouncement,orgPositionTaken}`
- `PreferenceToggle` is a `ListRow` with a native `Switch` on it
- The API retains `legislator_voted` and `vote_window_closing` for existing clients. The mobile screen omits those switches because the corresponding delivery paths do not read them.

- The push section refreshes iOS permission when returning from Settings and starts registration if permission was granted while away. The screen offers a test only after the server confirms registration:

1. The first permission check shows a spinner.
2. When permission can be requested, the screen shows "Enable push notifications".
3. When permission was denied and the OS will not prompt again, the screen shows "Go to Settings".
4. Registration in progress shows "Registering this device…". A failed registration offers "Retry registration".
5. Confirmed registration enables "Send test notification". The button stays disabled while the request is pending, then the screen shows whether the test was queued for the current device.

- Below the switches sits an "Organization position updates" card — see [[docs/explanation/org-notification-cascade-and-defaults.md|org-notification-cascade-and-defaults.md]] for what it fetches and the asymmetric on/off cascade.

- A rule this component must keep about push tokens is documented in [[docs/explanation/test-push-device-targeting.md|test-push-device-targeting.md]].

- Styling is NativeWind classes only; no inline style tokens. The one inline style is the footer's bottom padding, which comes from the safe-area inset.

## Save feedback and pinned footer

The "Save preferences" button for the organization defaults card is pinned in a footer below the scroll view, so it needs no scrolling to find and always shows what the last save did.

- The footer (`notification-prefs-footer`) is a sibling of the scroll view, padded by the larger of the bottom safe-area inset and 12pt.
- The form state lives in `useOrgDefaultsForm`; the card only renders the fields, and the footer owns the button.
- Save is disabled while the defaults load and after a load failure. During a save, the switches, cadence picker, and button are disabled, and the button reads "Saving…". A ref also blocks a second request.
- Success shows `PARITY_COPY.notifications.saved` (the web flash wording) in a polite live region, announces it with `AccessibilityInfo`, and clears after four seconds or on the next edit.
- Failure shows an alert in the footer and keeps every chosen value so the user can retry. A 4xx `ApiRequestError` message is shown as is; a network, 5xx or bare "HTTP nnn" message falls back to `PARITY_COPY.notifications.saveError`.
