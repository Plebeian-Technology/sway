---
lat:
  mode: explanation
---
# Organizations controller

The controller keeps eligibility tied to the bill and reserves changes to shared organizations for Sway admins.

## A missing organization returns a real 404

The `show` action answers missing ids with JSON `not_found` and HTTP 404 for its browser-facing and mobile callers.

Returning HTTP 200 with `{success: false}` would look successful to clients that inspect only status.

[[app/controllers/organizations_controller.rb#OrganizationsController#show]] handles `/organizations/:id` and `/api/organizations/:id`; the public HTML page is served by the separate `Public::OrganizationsController`.

## Create errors retain their row and field shape

The create response stores validation messages under the plural `organizations` key, with one hash per submitted row and one entry per failed field.

The Bill Creator reads that nested shape to display errors beside the corresponding input. `ActiveModel::Errors#objects` yields error objects, so the controller reads each object's `attribute` and `message` instead of destructuring it as a pair. [[app/controllers/organizations_controller.rb#OrganizationsController#create]] builds and fills the response shape.

## A failed batch rolls back every row write

Organization and position writes share one transaction; if any row fails, successful writes earlier in the batch roll back with the error response.

A second row resolved to the same organization reports a label error before changing its icon or position. Each organization has one position per bill, so accepting both rows would lose the first stance and summary. An icon uploaded during a batch that later rolls back can leave an unused file for storage cleanup. [[app/controllers/organizations_controller.rb#OrganizationsController#create]] applies that transaction boundary.

## Icon addresses keep their source meaning

An uploaded icon has no outside source address, and a Sway Active Storage URL must not be stored as an organization's source `icon_url`.

The provenance check matches the URL path rather than host so local development addresses are rejected too; blank values carry no source. Organization readers prefer an attached mirrored copy and otherwise use the retained source address, as described by [[sway-google-cloud-storage#A mirrored photo keeps its source address]]. [[app/controllers/organizations_controller.rb#OrganizationsController#our_own_asset_url?]] performs the source-address check.

[[app/controllers/organizations_controller.rb#OrganizationsController#assign_icon]] ignores an existing icon's submitted preview URL. Only a signed upload or an explicit removal can replace the saved icon, and global changes require confirmation.

## Editing a shared organization

[[app/controllers/organizations_controller.rb#OrganizationsController#update]] changes the organization itself, so a scope change or global rename needs confirmation. Local scope comes from the selected bill and Global clears the locale. The [[domain-entities#Organizations and campaigns|house organization]] always keeps global scope.

[[app/serializers/bill_creator_organization_resource.rb#BillCreatorOrganizationResource]] shows the reach of an edit through counts of distinct linked bills, memberships and people tracking the organization. A bill counts once across positions, campaigns and partner articles. Withdrawn positions still belong to the organization. The counts travel only with admin candidates and disclose no member or tracker identities. [[domain-entities#Organizations and campaigns]] owns eligibility. [[bill-creator-shell#Why tab URLs retain legacy compatibility]] owns the return path.

## Choosing an organization for a bill

[[app/controllers/organizations_controller.rb#OrganizationsController#find_or_initialize_organization_from_param]] accepts only a selected global ID or an ID local to the bill. An ineligible ID fails the batch, since a label fallback could publish for an unrelated group.

A new row defaults to the bill’s locale. An explicit scope distinguishes a new chapter from a same-name organization elsewhere. An unscoped name can reuse one eligible match after case and whitespace normalization. When both scopes match, the admin must select an existing ID.
