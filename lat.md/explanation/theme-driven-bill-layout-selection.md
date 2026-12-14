---
lat:
  mode: explanation
---

# Theme-driven layout selection on Bill.tsx and Bills.tsx

`Bill.tsx` and `Bills.tsx` each let the active theme decide which layout component to draw via `billLayoutFor` and `billListLayoutFor`. Both pages call `createElement` to resolve the component dynamically at runtime.

The `banner`, `cornerstore`, and `monochrome` layouts (for both the single-bill and list variants) are loaded on demand with `lazy()`, so their code lives in its own file and only downloads when needed. Both `Bill.tsx` and `Bills.tsx` pass `<ThemeLayoutPlaceholder />` (with `shape="detail"` or `shape="list"`) as the `<Suspense>` fallback so the page keeps matching placeholder geometry while the chunk loads.

## Why BillOfTheMonth.tsx draws from the same layouts as every other bill

Bill of the Month uses the same set of bill-detail layouts as every other bill rather than hard-coding a dedicated layout. A theme with its own bill layout displays Bill of the Month using that theme.

The locale picker sits outside the layout: it is part of the page frame, not part of presenting a bill.

## Testing billLayoutFor against lazy-wrapped layouts

`billLayoutFor` resolves whether an active theme provides a specialized bill layout or falls back to the default layout.

The `banner`, `cornerstore`, and `monochrome` layouts load on demand through `React.lazy`, so the registry hands back a lazy wrapper rather than the component module itself, and comparing against the raw component no longer works. The test instead checks that each theme still resolves to its own layout, the same one every time, and never to the default fallback: it returns the same module-level constant on every call, so switching themes and resolving again never rebuilds the layout.

`billListLayoutFor` (the list-page counterpart) works the same way: the `banner`, `cornerstore`, and `monochrome` list layouts are code-split with `React.lazy`, so the registry returns a lazy-loading wrapper rather than the actual component, and comparing directly against the raw component with `.toBe` fails. Its test checks each theme still resolves to its own stable, distinct layout that is not the default fallback: each theme gets its own layout (a copy-paste registration pointing two themes at one component would otherwise pass every other check), and the result stays stable across calls as a module-level constant so re-resolving a theme never causes the layout to remount.

## Why BillLayoutProps carries only display data, no fetching

`BillLayoutProps` (`layouts/types.ts`) carries presentation data for bill-detail layouts without performing data fetching. Page-level hooks manage polling and score synchronization and supply the resolved data down.

Per-theme layouts can rearrange this data without re-running those page hooks. The per-theme layouts (`banner`, `cornerstore`, `monochrome`) are code-split so the browser downloads a theme's layout code only when a user activates that theme. `Bill.tsx` wraps the resolved layout in `<Suspense>`, hiding lazy loading from callers. Any theme absent from `BILL_LAYOUTS` (`sway` and `protocol`) falls back to `DefaultBillLayout`.

## Why VotePanel.tsx's For/Against buttons carry meaning in colour, not a token name

For and Against vote buttons express vote intent through theme color variables rather than static token names. The colors correspond to `--vote-for` and `--vote-against`.

The colors come from `--vote-for` and `--vote-against`, which each theme sets for itself.

## Why CornerstoreBillLayout.tsx looks the way it does

`CornerstoreBillLayout.tsx` renders a bill as a neighbourhood poster with bold wood-type headlines.

The corner-store layout presents the bill as a screen-printed neighbourhood poster. A loud label at the top, a wood-type headline over an offset colour wash, flat blocks with hard shadows, and the poster-block vote control give it its visual identity. Unlike the original sketch, the headline uses the bill's own short title rather than invented editorial wording because Sway reports on legislation rather than writing slogans about it.

## Monochrome bill detail layout

`MonochromeBillLayout.tsx` structures bill details as an editorial proof sheet using authentic legislative data and theme tokens.

The monochrome layout treats legislation as a typographic proof sheet. Its sixty-five-character reading measure and IBM Plex Mono metadata strip prioritize continuous reading and linear scrutiny, while high-contrast voting with a hatched against bar makes community sentiment legible without color dependence.

## Monochrome bill list layout

`MonochromeBillListLayout.tsx` provides a theme-tailored list view for legislation directories.

The monochrome list layout adapts the theme's structural principles to browsing, searching, and filtering bills, emphasizing an editorial measure with monospace identifiers.

