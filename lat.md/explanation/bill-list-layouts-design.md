---
lat:
  mode: explanation
---

# Bill-list layout components (app/frontend/components/bill/list-layouts/)

Why the banner, cornerstore, monochrome, and default bill-list layouts carry their visual identities.

## BannerBillListLayout.tsx

Banner-style bill list presents bills as a local newsroom digest using hairline rules, orange section kickers, and Mona Sans typography matching `banner-list-layout.css`.

## CornerstoreBillListLayout.tsx

Corner-store-style bill list: shows bills like a bulletin board in a shop window — a masthead, then one screen-printed-looking poster per bill. Uses the same flat, hard-edged, offset-shadow look as `cornerstore-list-layout.css`.

The bill number looks like a poster's stencilled code, the chamber is plain text underneath it, and the category filters are the only clickable chips. Three different kinds of information get three different visual shapes.

## DefaultBillListLayout.tsx

Core responsive layout organizing bill grid items, filter drawers, search bars, and pagination controls across viewports.

### The one-row control layout

One row of controls instead of three stacked full-width fields (sort and search stay URL-driven — see [[docs/reference/url-driven-list-controls.md|URL-driven list controls]]).

Locale gets the widest, most flexible column, because jurisdiction names like "Baltimore, Maryland, United States" are the longest text in the row — cutting one off mid-word would look like a bug. On small screens, locale still gets the full width for the same reason, while sort and search share the second row.

### The category filter list

The row of boxed category buttons is a plain text list: an underline marks which filter is active, and the buttons drop their box styling entirely (bill cards elsewhere still keep their pill-shaped badges).

Buttons show each category's exact text so the system test, which looks for those exact button labels, keeps working. On small screens the list becomes a single-line horizontal scrolling strip — the same pattern the mobile app's `CategoryChipStrip` component uses — instead of wrapping into many lines; on medium screens and up it wraps in place instead.

`py-1` adds tap-target padding without shifting the text baseline that the label aligns to; `shrink-0` and `whitespace-nowrap` keep each button from breaking apart inside the small-screen horizontal strip.

## BillsSearchInput.tsx

The shared search box keeps one placeholder text and test id across all four list layouts, styled by each layout's `className` (`NEO_SELECT_CLASS`, `bnl-select`, `csl-select csl-input`, `monochrome-select mcl-input`).

Using `type="search"` gives the browser's built-in "clear" button for free. The page that renders this component handles debouncing (waiting for typing to pause before acting, via `useDebouncedUrlSearch`) — `onChange` fires on every keystroke with the raw text typed so far.

## MonochromeBillListLayout.tsx

Monochrome bill list presents legislation as an editorial proof sheet with a strict single-column measure.

A sixty-five-character reading measure and pure black, white, and gray rules prioritize linear reading and scannability. Bill identifiers appear as IBM Plex Mono codes, and vote sentiment displays as high-contrast tabular tally figures.

## Featured release dates on Past Bills of the Month

In `"past_bills_of_the_month"` mode, every bill-list layout displays a `<time>` element showing when the bill was featured (`Featured <date>`).

[[app/frontend/sway_utils/datetimes.ts#formatCalendarDay]] formats `scheduled_release_date_utc` through [[app/frontend/sway_utils/datetimes.ts#calendarDayToDate]] so a bare `YYYY-MM-DD` calendar day never shifts to the prior day in Western timezones ([[bill-schedule-calendar-dates#Why local midnight instead of formatting in UTC]]). The timestamp appears as running metadata rather than a clickable chip so its shape reflects non-interactive context, and it is omitted in `"all_bills"` mode.
