---
lat:
  mode: explanation
---

# Mobile push registration gating

`DeviceRegistrationContext` (`mobile/src/state/DeviceRegistrationContext.tsx`) tracks whether the server has confirmed this device's push registration, separately from whether the OS has granted notification permission.

## Why the gate is server confirmation, not OS permission

The push section of `NotificationPrefsScreen` MUST only offer its "Send test notification" button once the SERVER has confirmed registration, not merely because the operating system granted permission.

The screen shows registration progress while `PATCH /api/v1/devices/push_token` is in flight and offers a retry if it fails. A test send before confirmation can return `404 no_device` because the server needs the device's registered token to target the push.

`usePushToken`, mounted at the top of the app, is what performs the PATCH. `DeviceRegistrationContext` EXPOSES the result, so the push section can read it through `useDeviceRegistration()`.

The rule holds here too: only `usePushToken` calls `getDevicePushTokenAsync`. Everyone else reads the `deviceToken` it leaves behind.
