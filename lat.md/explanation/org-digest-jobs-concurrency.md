---
lat:
  mode: explanation
---

# Why the org digest jobs limit concurrency to one run

`DailyOrgDigestJob` and `WeeklyOrgDigestJob` each allow at most ONE run at a time (`limits_concurrency to: 1`).

This stops the scheduled run (23:00 UTC daily, or Sunday 23:00 UTC weekly, both via `config/recurring.yml`) and a manual admin trigger from splitting a recipient's pending entries across separate SMS digests. A second concurrent enqueue is discarded. [[pending-org-digest-entry-design#Why rows are claimed before sending|The database claim]] also protects each individual entry when dispatch runs overlap.
