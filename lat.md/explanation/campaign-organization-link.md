---
lat:
  mode: explanation
---

# About linking a campaign to an organization

Why naming the organization behind a campaign is a second approval with four states, how candidates are proposed from letters and bill positions, and why the two columns must agree.

## Why this is a second approval and not part of the first

Approving a campaign position answers one question: what is this group of letters arguing, and on which bill.

Naming the organization behind them is a different question, and often a harder one — several organizations can be plausible, or none can be identified at all.

The framing is that this is a **second approval**, used when the organization cannot be determined automatically, and that it **sits beside the position approval rather than replacing it**. Folding it into the first approval would force an operator to answer both questions at the same moment or answer neither, and the second one frequently cannot be answered then.

That is also why the decision lives on the campaign row rather than on the draft. A draft is derived data, re-read from the cleaned artifact on every request; a campaign is a record that already exists by the time this question is worth asking.

For a long time the column existed with no writer at all. `campaigns.organization_id` and `Campaign belongs_to :organization` shipped with the original campaign model, and nothing ever set them — the approval service built `Campaign.create!(name:, sway_locale:)` and stopped. This is the surface that fills them.

## Why there are four states and not two

An organization link that is merely present-or-absent cannot record the answer this step most often produces. Three decisions are stored, and the absence of a decision is a fourth state in its own right:

- **Linked** — the operator identified the organization.
- **None** — the operator looked and there is genuinely no organization behind
  this campaign. Members of the public do organize letter-writing without one.
- **Undetermined** — the operator looked and could not tell yet.
- **No decision recorded** — nobody has been asked.

The distinction that carries the most weight is the last two. "Nobody looked" and "somebody looked and could not tell" are different facts about the same campaign, and collapsing them would silently convert an unanswered question into an answered one. Because that fourth state is the absence of a row value, it is `NULL` rather than a fourth decision string: a campaign that has never been asked about should not have to be written to in order to say so.

## Why the two columns must agree

`organization_id` and `organization_link_decision` are validated against each other: `linked` requires an organization, and every other decision requires its absence.

Without that rule the table can hold two states nobody can read. A row saying `linked` with no organization asserts an identification that names nobody. A row carrying an organization under `none` says both that an organization was identified and that there is none. Neither is a state an operator could have intended, so both are refused at the model rather than tolerated and interpreted later.

This is why the two columns are written together under a lock, and why setting `organization` alone is now refused. A link nobody recorded a decision for is exactly the ambiguity this second approval exists to remove — an earlier model spec asserted that a campaign "may belong to an organization" with nothing else set, and that example now supplies the decision alongside it.

## How candidates are proposed, and why the evidence travels with them

Two kinds of evidence are read, and both are things that already exist rather than anything inferred:

- **Signature block** — organizations named in the signature blocks of this
  campaign's own non-repeat, non-excluded letters, matched case-insensitively
  against [[domain-entities#Organizations and campaigns|eligible organizations]]. A shared name gives each distinct organization the same evidence. This comes from
  `source_evidence["org_name"]` (written by `Testimony::SourceKindClassifier`
  onto a letter classified as someone speaking for an organization), falling
  back to `extracted_org["org_name"]` (extracted by
  [[app/services/testimony/organization_entity_extractor.rb#OrganizationEntityExtractor]]).
  Excluding repeat copies (`repeat: true`, which remain in `letter_positions`
  for disclosure) and manually removed letters (`excluded: true`) ensures the
  candidate's `letter_count` agrees with the campaign's active letter count and
  never proposes an organization from a removed letter.
- **Bill position** — organizations that already hold an active position on this bill.
  Weaker evidence, but it covers the common case of an organization running a
  letter campaign on a bill it had already taken a public position on. Deactivated (`active: false`) positions are excluded so soft-removed organizations are not falsely offered as holding a position on the bill.

A signature block is the stronger claim, because it is the campaign's own letters naming the organization rather than something that organization did elsewhere on the bill. So when both kinds name one organization it is offered once, with the signature-block evidence, rather than twice — asking an operator to choose between two rows that mean the same thing is not a choice.

The evidence is shipped to the screen with each candidate, and the operator is shown how many letters signed off with the name and the name **as a letter actually wrote it**. Sway is a civic transparency platform: someone asked to attribute a campaign to a named organization has to be able to see why it was offered before agreeing. A picker that listed bare names would be asking for a judgement while withholding the grounds for it.

Matching is deliberately literal. No fuzzy or embedding-based similarity is used here, for the same reason `Testimony::SourceKindClassifier` avoids it: "closest match in embedding space" is not an explanation an operator can read, and a wrong attribution of a campaign to a real organization is a public record about that organization.

An empty candidate list is a real answer — nothing on this bill matches — and not an inability to ask. Both decisions that need no organization stay recordable when the list is empty.

## Why an organization from another locale is refused

A campaign identifies an organization on one bill. A local chapter cannot speak for a campaign in another jurisdiction, while a global organization can work in every jurisdiction.

[[app/services/link_campaign_organization_service.rb#LinkCampaignOrganizationService]] and [[app/validators/organization_eligibility_validator.rb#OrganizationEligibilityValidator]] enforce the same rule for explicit decisions and direct model writes. This keeps an attributed campaign consistent with the organization positions on its bill.

## Creating an organization when none of the candidates match

When the organization behind a campaign is not among the proposed candidates, the operator can create and link it directly in [[app/frontend/components/admin/creator/campaign-position-card/CampaignOrganizationLink.tsx#CampaignOrganizationLink]].

A letter can name an organization even before it has a position on the bill. The picker shows evidence-backed suggestions first and also lists other eligible records from [[app/controllers/bills_controller.rb#BillsController#bill_creator_props]]. Scope labels distinguish a local chapter from a global group. Choosing a row submits its ID, while typing a name clears that selection.

The web and phone send `organization_scope: "local"` with a typed name. [[app/services/link_campaign_organization_service.rb#LinkCampaignOrganizationService]] creates or reuses the organization in the bill's locale, even when a global organization shares the name. Creation and linking share one transaction, and a concurrent insert can only supply a match in the requested scope.

Older clients can still send the name by itself. That request reuses a single eligible local or global match after normalizing whitespace and case. If both scopes match, the operator must select a record by ID. An unmatched name creates a local record.

The card keeps its selected value in sync with the saved decision across Inertia redirects. Its fallback option keeps an existing link visible when the latest suggestions omit it.

## What this does not do

Linking an organization never touches the campaign's own position.

Stance, name, summary and counts stay as the first approval set them. Linking by `organization_id` uses the selected record.
