---
lat:
  mode: reference
---

# OrgsListScreen

`OrgsListScreen` (`mobile/src/screens/OrgsListScreen.tsx`) lists organizations eligible for the selected locale.

- Built like the bills list, but with no category chips, because organizations are not sorted into categories, and with no filter bar.

- Pinned header: the "Organizations" title. `SwayLocalePickerSheet` is the list header (or sits above the loading skeletons, error state, or empty state in a scroll view), updates global `BootstrapContext` via `refetch(id)`, and syncs `activeLocaleId` during render via `resolveActiveLocaleId` from `selectedSwayLocaleId` (when present in `sway_locales` or before `sway_locales` loads) or `bootstrap.locale.id` (matching [[mobile-bills-list-screen#Why the active-locale state re-derives during render instead of in a useEffect]], [[mobile-chrome-and-scroll-layout#Filters live inside the list, not above it]]).
- Loading: `SkeletonCard` placeholders (`orgs-list-loading`) while bootstrap is loading with no active locale (`activeLocaleId <= 0`), or while `useOrganizations` is fetching for a positive locale with no loaded organizations.
- Error: a retryable `EmptyState` (`orgs-error-state`) when bootstrap settles without a locale (retry calls `refetch()`) or when `useOrganizations` fails with no loaded organizations (retry calls `refresh()`).
- List: `OrgCard` rows with their [[locale-name-is-derived#Why localeLabelFor takes a fallback slug|scope label]]; pull down to refresh, and nothing polls in the
  background. Each row's `keyExtractor` includes `user_follows[item.id] ?? "none"` so the card remounts and `useState` picks up the new `initialFollowId` whenever server follow state changes on refresh. `isSignedIn` is inferred from `data?.user_follows !== undefined` (sent only for signed-in users), and `onRequestSignIn` navigates to `"Auth"` on the root navigator when a signed-out user taps Follow.
- Empty: an empty state (`orgs-empty-state`) naming the locale when settled with a positive locale, no error, and no organizations
- Offline: an offline banner when `isOnline` is false
