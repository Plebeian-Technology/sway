---
lat:
  mode: explanation
---

# WellKnownController design notes

This controller serves the WebAuthn "related origin requests" file and the mobile app-link files (Apple's AASA, Android's assetlinks.json).

Background: [web.dev: WebAuthn related origin requests](https://web.dev/articles/webauthn-related-origin-requests).

## Why both hosts are authoritative

The mobile app's `linking.ts` targets BOTH the bare domain and the `app.` host, and Apple and Google look for the association files on the EXACT host the app claims.

So every host the app claims must be listed in the association hosts setting ([[well-known-controller-notes#Why the served hosts are configuration]]). The production reverse proxy (Caddy / Cloudflare tunnel) MUST forward `.well-known/*` on each of those hosts to Rails — see the launch checklist.

## Why the served hosts are configuration

The hosts that answer the association files and the WebAuthn related-origin file are an instance's own domain names, so they are settings, not code: [[lib/sway/settings/mobile.rb#Mobile|`APP_ASSOCIATION_HOSTS`]] and [[lib/sway/settings/webauthn.rb#Webauthn|`WEBAUTHN_RELATED_HOSTS`]].

Each is a comma-separated list read through the array caster and compacted on load like the fingerprint list ([[settings-groups#Why the fingerprint list is compacted on load]]). Neither has a default naming a real domain: unset reads as an empty list, and an empty list makes every host answer the way an unknown host always has — `204 No Content`. A fork that sets nothing therefore publishes no claim on anyone's domain.

Production renders both from `RAILS_ALLOWED_HOSTS` in `config/deploy.yml`, keeping only the names and dropping IP addresses and anything carrying a port. Host authorization already refuses any request whose host is not on that list, so these lists could never usefully hold a name outside it; deriving them keeps one place to change when a domain is added. A name that looks like an address would publish nothing Apple, Google or a browser can use.

Development needs no entry for the tunnel: the dev tunnel host is appended on its own ([[well-known-controller-notes#Why the dev tunnel host is appended only in development]]), so the two settings name only extra hosts a contributor wants to test against.

## Why the related origins are the related hosts

`/.well-known/webauthn` lists `https://` plus each host that serves it, rather than a separately configured origin list.

One list cannot drift from the other, and every host that serves the file is a host a passkey ceremony may legitimately start on. The list used to be a hand-kept subset of the serving hosts; the only production difference is that the `www.` origin is now listed too, which the WebAuthn allowed-origins fallback already accepts.

## Why the dev tunnel host is appended only in development

A contributor running their own Cloudflare tunnel serves the app from a host the configured lists cannot know in advance, and Apple/Google require the association files on the EXACT claimed host.

`dev_tunnel_host` returns `nil` unless `Rails.env.development?`, so this is development-only: production must never widen its host allowlist from an environment variable.

## Why the AASA paths list is tested against the real route table

Every pattern in `#aasa`'s `paths` list has to match a real Rails route, or iOS keeps handing that address to the browser and nothing anywhere reports it.

`well_known_spec` walks this list against the route table with `recognize_path`, which resolves controller routes only, so the retired `/bill_of_the_week` path (a 301 redirect route) is exempted by name. It must be kept in step with `mobile/src/navigation/linking.ts` and the Android intent filters in `mobile/app.config.ts`.

## Why the request spec compares against Android's list, not just asserts it

Android's assetlinks carried its own, shorter path list than iOS's AASA, so a membership link opened the app on iPhone and the browser on Android — and a code comment claimed the two lists matched when they did not.

`spec/requests/well_known_spec.rb` compares the two lists directly rather than asserting each in isolation, because comparing them is the only thing that actually keeps that claim true.

## Mobile: deepLinkPatterns.ts

`mobile/src/navigation/deepLinkPatterns.ts` lists the addresses this app claims, in Apple's wording, because Rails serves exactly this list at `/.well-known/apple-app-site-association`.

A spec compares the two, so changing one without the other fails.

A hyphenated `/bill-of-the-week` matched nothing for months: the Rails route is underscored.

Android matches a path by prefix, by exact value, or by a limited pattern — never by Apple's glob, so each one has to be translated (`androidPathData`):

A prefix is only usable when the trailing `*` is the ONLY one. Reaching for it whenever a pattern merely ENDS in `/*` turned `/organizations/*/memberships/*` into the prefix `/organizations/*/memberships`, which no real address begins with — so the membership link stayed broken on Android, which is the whole thing this fix set out to repair.

The trailing slash is KEPT. Apple needs a character after it, so `/bills/*` leaves the bills list to the browser; an Android prefix is a plain string prefix, so dropping the slash claims `/bills` and `/billsomething` as well and the two platforms disagree again.

## Mobile: linking.ts

`mobile/src/navigation/linking.ts` says which web addresses open which screen in the app.

The list of prefixes must contain both `https://sway.vote` and `https://app.sway.vote`. Apple and Google only hand a link to the app if the exact host serves the small proof-of-ownership file they look for, and Rails serves that file on both hosts. Any address on either host that matches a path below opens the app instead of a browser. The `sway://` scheme keeps working too, for links used inside the app itself.

`DEEP_LINK_PATTERNS` is the claimed list. Rails serves it in the ownership file, and a web link to anything else here opens the browser however well the app could answer it. The claimed paths are:

- `bills/:id` — a bill's detail, in the Bills section
- `bill_shares/:shareUuid` — a bill share link, which opens the shared bill ([[well-known-controller-notes#Mobile: linking.ts#A bill share link opens the shared bill]])
- `bills` — the All Bills list
- `past_bills_of_the_month` — the Past Bills of the Month list
- `legislators/:id` — a legislator's detail
- `legislators` — the legislators list
- `bill_of_the_month` / `bill_of_the_week` — the Bill of the Month, and its retired name, which
  redirects there so old links still open the app. Underscored, because that is the Rails route;
  a hyphen here matched no address at all.
- `organizations/:orgId/memberships/:id` — one membership
- `organizations/:id` — an organization's detail. On iOS the claim leaves out `organizations/:id/positions/…`, the admin's web form for adding a position ([[well-known-controller-notes#Mobile: linking.ts#The organization position form stays on the web]])
- `organizations` — the organizations list
- `feed` — the feed
- `users/address/edit` opens the address screen in the Profile section.
- `users/passkeys` opens passkey management in the Profile section.
- `users/organization_memberships` — the memberships list
- `profile` — the profile screen, at the same path as the web Profile page ([[web-profile-page#Web profile page]])
- `s/:key`, `invite/:userId/:inviteUuid` and `invites/:userId/:inviteUuid` — a user invite link, which opens no screen ([[well-known-controller-notes#Mobile: linking.ts#Invite links store a key and open no screen]])

The `bills/:id` entry parses its id with `Number`, so a link's id reaches the bill screen as a number. A value that is not a positive integer, such as `..%2Fsomething`, shows the bill screen's empty state and never requests a path under `/bills/`. See [[mobile-bill-detail-and-bill-of-the-month-screens#BillDetailScreen and BillOfTheMonthScreen#Loading and error states]].

The `sign-in` path is the only one left unclaimed, and only because it is not a web address. It answers `sway://` links from inside the app only.

### Signed-in pages are claimed too

The feed, memberships list, profile, address editor and passkey management open the app for the signed-in account.

The [[mobile/src/navigation/linking.ts#linking|linking config]] puts the profile page behind a deep-linked Profile screen so Back returns to the profile on a fresh visit. The address editor uses that same destination when the person cancels or saves.

They were once left unclaimed. A public page reads the same for everyone, so opening it in the app was simply better; a personal page opened the app on a sign-in wall, and the link was lost by the time the person had signed in, which was worse than a browser page that showed the reader why.

That objection is gone. A link that arrives before the main screens is now kept and opened after sign-in ([[mobile-auth-and-onboarding-flow#RootNavigator#A link that arrives before the main screens is kept]]), so the person lands where the link pointed either way. With it gone, the rule is the simple one: every Sway web address the app has a screen for opens the app when the app is installed.

### The organization position form stays on the web

An organization admin's web form for a new position, `GET /organizations/:id/positions/new`, has no app screen, so a tap on it must open the browser.

On iOS, Rails puts `NOT /organizations/*/positions/*` at the top of the ownership file's path list. Apple reads that list in order and stops at the first entry that matches, so the exclusion has to come before `/organizations/*`, whose star matches any rest of the path, slashes included. The excluded pattern lives in `IOS_UNCLAIMED_PATTERNS` in [[mobile/src/navigation/deepLinkPatterns.ts]] beside the claimed list, and the request spec checks that Rails serves it first.

Android still opens the app for that address, which shows nothing there. Its link rules cannot leave one path out of a claim: a `pathPrefix` or `pathPattern` rule has no negation and no character class, so `/organizations/` cannot be narrowed to one segment after it. `pathAdvancedPattern` could say that, but only Android 12 and later read it, and the app supports Android 9, where the organization links would stop opening the app at all. Android 15's exclusion groups are not something the Expo config can write. An admin on Android with the app installed reaches the form through the web app's own navigation or by opening the link in a browser.

### A bill share link opens the shared bill

A share link names a share, not a bill, so the app asks the server which bill it is before it can show anything.

[[mobile/src/screens/BillShareScreen.tsx#BillShareScreen]] sits in the Bills section. It requests the same `GET /bill_shares/:share_uuid` address the link points at and receives the share as JSON, which is also what redeems the share, so a tap counts for the sharer exactly as it does on the web. It then replaces itself with the bill's detail screen, so Back does not return to a spent loading screen. If another bill opens during the request, that bill stays visible and Back can reach the resolved share.

A share uuid that is not hex digits and hyphens never reaches the server, the same guard `bills/:id` has. That case, an unknown share and a failed request all show "Bill not found." with a button to the bills list, the words the web uses for the same link.

### Invite links store a key and open no screen

A user invite link gives the app nothing to show, so the app remembers who invited the person and stays where it is.

The paths are `s/<key>`, the short link, and `invite/<user id>/<invite uuid>` with its twin `invites/…`. `linking.getStateFromPath` in [[mobile/src/navigation/linking.ts]] recognises them before React Navigation looks for a screen, stores `s:<key>` or `invite:<invite uuid>` in [[mobile/src/state/inviteAttribution.ts#inviteAttribution]], and answers that there is no screen. Those are the two forms the web writes into its own funnel cookie, so the server reads one format from both.

The key lives in memory for the life of the app process, and a newer invite link replaces an older one. Only letters, digits, hyphens and underscores are accepted, so a crafted link cannot place other text in a request.

Because they open no screen, the three invite patterns are the one named exemption in the test that every claimed address has a screen. That test also fails if an exempted pattern stops being claimed or gains a screen, so the exemption cannot outlive its reason.

Claiming `/s/*` has a cost on the web side. With the app installed, a tap on a short link never reaches the server, so the shortener's click count and the web funnel cookie record nothing for it. Every shortened address today belongs to a user invite link, so the claim takes nothing else with it.

An invite link is never kept for replay after sign-in ([[mobile-auth-and-onboarding-flow#RootNavigator#A link that arrives before the main screens is kept]]). Replaying it would store the key a second time, after registration had already used and cleared it.

### Why each path maps to one screen

A path that two screens share stops every link, not only links to that path.

React Navigation builds its whole path table before it matches anything, and it throws when one pattern resolves to two screens. The link handler catches the error, logs it and opens nothing. `bills/:id` was once mapped under both Home and Bills, and while it was, no web link and no `sway://` link opened any screen.

The bill detail screen is still registered in several stacks for navigation inside the app. Only the link table names it once, under Bills, which is where a push notification and the feed already open a bill.

### Why androidPathData must never hand back a prefix containing a star

A prefix carrying a literal star is the failure case above happening again: it reads as a working translation rule and matches nothing.

## deepLinkPatterns.test.ts: the third link in the deep-link chain

Rails and the phone agree on the list (above), and the list translates correctly into Android's wording (`androidPathData`, above) — and both of those can be true of an address no screen answers.

Then the app opens to nothing, which reads to a person as the app being broken rather than the link being unclaimed. `mobile/__tests__/navigation/deepLinkPatterns.test.ts` adds that third check: every pattern in `DEEP_LINK_PATTERNS` has to match a route `linking.config` actually serves. `/bills/*` and `bills/:id` are the same address written two ways: one segment at a time, a literal must match and a wildcard answers a name. Unanswered patterns are collected rather than asserted one at a time, since Jest's `expect` takes no message, so an empty list is what puts the offending address in the failure.
