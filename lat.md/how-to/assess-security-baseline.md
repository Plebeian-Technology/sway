---
lat:
  mode: how-to
---
# Assess the security baseline

Compare a dated current profile with the [[security-baseline|target controls]]. This internal assessment uses the examine, interview and test methods from [NIST SP 800-53A](https://csrc.nist.gov/pubs/sp/800/53/a/r5/final).

1. Identify the service, revision, review period, responsible people and limits of authorization. Include the release path, physical custody, vendors and any systems able to act on the service's behalf.
2. Classify information before collecting it. Public material needs release approval. Internal procedures stay with operators. Confidential findings need access controls and encryption. Restricted secrets, personal records and raw backups stay in their designated systems. Check whether combining harmless observations could reveal sensitive details.
3. Create one current assessment per control ID. Record scope, reviewer, date, method, expected outcome, result, evidence ID, limitations and next review. Interview the owner about changes since the last review. Distinguish declared settings from observed enforcement.
4. Start with repository checks. Record the commit and run `bundle exec brakeman --no-pager --exit-on-warn --exit-on-error` from the project root. Record the version, exit status, errors and warnings. Compare [[.github/workflows/brakeman.yml]] with [[scripts/dip/verify.sh]] and the [[verify-sh-lane-contract-design#Why brakeman's exit codes are read specially in classify_lane|exit code handling]]. A failed or incomplete run cannot support a pass.
5. Compare approved, redacted operational evidence with the target. Use [[verify-operational-visibility#Verify operational visibility]] for service health and [[litestream-restore#Verify the restore path by hand]] for recovery. Only authorized operators perform live checks. Keep agents outside production and withhold isolated assessment access until independent containment evidence exists.
6. Rate each control. **Verified** requires current evidence across its stated scope. **Failed** requires a demonstrated violation. **Partial** indicates evidence for only part of the outcome. **Unknown** covers missing, stale or inconclusive evidence. **Not applicable** requires a recorded scope decision. A missing prerequisite never counts as a pass.
7. Assign gaps an owner, risk, action and due date. Record compensating controls, human approval and expiry for exceptions. Keep the original finding visible until reassessment. Escalate suspected incidents immediately to the incident lead.
8. Preserve dated results including failures in a restricted, encrypted, backed-up store with version history and independent protection against changes. Record the source, time, digest, retention deadline and approver. Keep only evidence IDs and sanitized conclusions in the current profile. A checksum alone cannot establish who collected a record or prevent replacement.
9. Reassess after material changes and at each control's interval. Review coverage across the full period, including missed reviews. Refresh the current profile and retain prior evidence separately. Run `lat check` to verify documentation links. It cannot establish runtime compliance.
