---
lat:
  mode: explanation
---
# The public organizations endpoint

`Public::OrganizationsController` serves read-only organization browsing to everyone, signed in or not. It is a separate controller from the admin one so that the admin gate and the public reads cannot drift into the same class.

`OrganizationsController` keeps its admin gate on `#create`. This controller
answers four shapes: every organization, the ones eligible for one locale,
the ones the signed-in reader follows, and one organization with its bill
positions.

## What a signed-out reader is never sent

Follow state and membership state ride on the payload only when
`current_user` is present.

The index adds a map of the reader's own follows and the ids of the
organizations they belong to; the show adds the reader's own follow id and the
same membership ids. Both read through `current_user`, so the widest thing
either can disclose is the requesting reader's own relationships. A signed-out
request gets the payload the endpoint has always returned.

No payload carries a follower count
([[organization-follower-set-queries#Organization's follower-set queries#No public follower count]]).

## Why the list preloads icons and the detail does not

Resolving an organization's icon reads the attachment row and then the blob
row, so the question is whether saying that up front costs less than asking per
record.

On the index it does, because every returned row resolves an icon. On the show
it does not, because preloading for one row adds a query. The measured
single-record case and the list savings are owned by
[[lazy-inertia-props#Preload savings depend on result size]]. The same
row-scaled rule makes the memberships list preload its organizations and their
icons, because every row there draws one.

## Why the name search escapes its own wildcards

`?org_search=` narrows the index to organizations whose name contains the text,
in any case, and combines with the locale filter. `applied_filters` echoes it,
nil when absent.

The search uses the same [[app/models/organization.rb#Organization#name_key_for|normalized name key]] as exact lookup. It runs before the 100-row limit, so a match past the first hundred names is still found. SQLite's `LIKE` has no escape character
unless the query names one, so escaping `%` and `_` alone leaves them acting as
wildcards. The match names a backslash as its escape character, which makes a
search for `50%` find "50% Coalition" and not "500 Club".

The web page's search box writes `org_search` into the address after a short
pause and reloads the list and its applied filters. The search box uses the
server's applied term because repeated query keys can parse differently on
the server and in the browser. Editing or clearing the search also writes the
applied locale when the address has no explicit locale. Both filters survive
reloads and shared links. An empty result with a search names the search.

A dedicated polite status starts empty. When the applied locale, search, or
filtered result count changes, it announces the locale and the count of
organizations shown or the empty state. It also announces when search clears.

## Why the name search waits for a locale switch

The locale visit carries the search draft and cancels its timer. Typing during the switch keeps the newer draft and sends it once the locale visit finishes.

[[app/frontend/hooks/useDebouncedUrlSearch.ts#useDebouncedUrlSearch|The search hook]]
builds a search request from the current address. While a locale visit is in
flight, that address still names the previous locale. The directory pauses
search navigation until the locale visit finishes and preserves the page state
so typing during the switch survives the response.

Inertia's before event drops a queued search so its timer cannot interrupt a
foreground visit. This event also covers links that reuse a prefetched response.
A locale switch takes the draft into its own request before the event fires.

During a foreground write, the locale picker is disabled and new typing waits
for the write's finish event before starting a search. This protects tracking,
untracking, and preference updates even when they end in an error.

A cancelled search, search network failure, or failed locale switch restores
the applied search if the request still holds the draft. A newer edit
or a second locale switch keeps the text it carries.

Directory polls use the address they start with. The page cancels outstanding
polls and skips poll ticks whenever a foreground directory visit starts, so
old results cannot overwrite a new filter. Polling resumes when that visit
finishes, including when it is cancelled.

Polls reload the applied filters with the rows because another tab can change
the current locale cookie while this tab's address stays the same.

## Why the web list defaults to the current locale and JSON does not

The web page shows the reader's current locale, with the shared locale picker
to switch, the same shape the mobile list has
([[mobile-orgs-list-screen#OrgsListScreen]]).

An Inertia request with no locale parameter is therefore filtered by the
current locale and reports it in `applied_filters`. The
[[app/frontend/pages/Organizations.tsx#Organizations|directory]] uses that
applied locale for its picker and empty-list message, so a bookmark with the
legacy `locale_id` parameter displays the same locale as its results. An
applied locale outside the reader's choices appears as a generic disabled
option, which leaves the reader free to choose one of their available locales.

A public JSON request with no locale parameter spans every locale. The mobile
app leaves the parameter off when no locale is chosen, preserving its unfiltered view.

The directory and `/api/organizations` select matching local organizations
and global organizations through [[app/models/organization.rb#Organization|Organization]]'s
eligibility scope. Each eligible row appears once. Global scope uses null in the
existing locale fields (see [[mobile-organizations-hook#Payload fields]]), so a
global group and its same-name local chapter can appear side by side with their
own IDs and scope labels.

## Former organization URLs use the surviving identity

Organization detail reads use the aliases from [[consolidate-house-organization#Consolidate reviewed house organizations]] to serve the surviving organization at a former URL. The same aliases keep [[partner-article-engagement#Administrative interface|numeric partner-report URLs]] and [[organization-position-removal#Organization position JSON preserves its empty shapes|admin position reads]] working.

The same response shape keeps a bookmarked page and a mobile deep link readable. The payload identifies the surviving organization by its own ID so memberships and tracking apply to the shared identity.
