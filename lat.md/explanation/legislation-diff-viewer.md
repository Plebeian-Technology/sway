---
lat:
  mode: explanation
---

# Legislation diff viewer

Readers and Bill Creator operators inspect statutory changes against existing law in a GitHub-style diff view across web and mobile.

## Why diff content loads lazily from on-disk Markdown

[[app/services/bill_diff_report.rb#BillDiffReport]] parses the on-disk Markdown diff file rather than reading `bill_llm_provisioning.diff_content`.

`GenerateDiffsService` strips `_diff_block` before persisting JSON into `bill_llm_provisioning.diff_content`, leaving rendered diff blocks only in the on-disk Markdown artifact. Parsing that file on demand avoids duplicating multi-kilobyte diff payloads in SQLite and keeps initial bill page payloads light.

[[app/serializers/bill_page_resource.rb#BillPageResource]] sends a small eager `bill_diff_summary` count object and defers full line payloads behind an optional `bill_diff` prop. Web pages open [[app/frontend/components/bill/LegislationDiffModal.tsx#LegislationDiffModal]] from a button and request `bill_diff` through an Inertia partial reload, while mobile omits `bill_diff` via `X-Sway-Omit-Props` and opens [[mobile/src/components/LegislationDiffSheet.tsx#LegislationDiffSheet]] backed by [[app/controllers/bills/diffs_controller.rb#Bills#DiffsController]].

## Why empty lines inside diff fences are skipped

[[app/services/bill_diff_report.rb#BillDiffReport#parse_diff_lines]] and [[app/frontend/sway_utils/legislationDiff.ts#parseMarkdownDiffDocument]] skip bare empty lines inside `diff` fences because `DiffRenderer.make_diff_block` joins `String#lines` elements with an extra newline.

Each real line emitted by `DiffRenderer` starts with a space, plus, or minus prefix, even when the underlying statutory line is blank. Bare empty lines between prefixed lines are join artifacts rather than source lines, so skipping them preserves exact line numbering.

## Why readers and admins see different section subsets

Public bill pages filter sections to `modified` entries and hide the launch button altogether when no section changes exist, while the Bill Creator requests `include_non_modified: true` so operators can audit every pipeline outcome.

Voters reading a bill need the text being added to or struck from standing law without internal diagnostics such as unresolved corpus references or failed amendment operations. Operators in the Bill Creator Summary tab need those non-modified entries collapsed beneath modified sections so failures remain inspectable without overshadowing real changes.

## Why the prompt modal keeps a raw toggle

The "What the model read" modal parses `source_text` with [[app/frontend/sway_utils/legislationDiff.ts#parseMarkdownDiffDocument]] and defaults to the formatted diff when fenced diff blocks are present, while retaining a one-click switch to raw text.

Reading raw unified diff markers inside a monospace block slows summary verification, yet operators still need the exact byte-for-byte prompt text to inspect boundary tags and truncation notices. Keeping both views in the same modal serves both tasks without maintaining two separate dialogs.
