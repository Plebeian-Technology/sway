---
lat:
  mode: reference
---
# Security baseline

This target profile covers Sway's web and mobile services, voting and scoring, operators, software delivery, hosts, providers, backups and agents. [[assess-security-baseline]] describes how to compare an installation with these requirements.

- Every security control must have a defined purpose, an accountable owner, a repeatable verification method and evidence of its effectiveness. Controls that cannot be verified must be treated as unverified.
- The service owner assigns a named person to each role. One person may hold several roles. Independent approval requires another person.
- The sections follow [NIST CSF 2.0 profiles](https://www.nist.gov/cyberframework/profiles). Each row suggests a [NIST SP 800-53 Rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final) control and an [AICPA Trust Services Criteria](https://www.aicpa-cima.com/resources/download/2017-trust-services-criteria-with-revised-points-of-focus-2022) reference for internal SOC 2 Type II preparation.
- Mappings are starting points for review. They provide no assurance of coverage or independent attestation. Intervals are Sway targets. Material changes trigger reassessment of affected controls.

## Govern

The service owner defines boundaries, accepts residual risk and ensures decisions can be reconstructed.

| ID | Required outcome | Owner | Evidence and frequency | NIST | AICPA |
|---|---|---|---|---|---|
| GOV-001 | Service commitments, boundaries, dependencies, physical custody and responsible people are explicit. | Service owner | Annual system description and continuity review against the [description criteria](https://www.aicpa-cima.com/resources/download/get-description-criteria-for-your-organizations-soc-2-r-report) | PL-2 | CC2.1 |
| GOV-002 | Risks have impact, likelihood, treatment, owner and due date. Exceptions require approval and expiry. | Service owner | Quarterly risk and exception decisions | RA-3 | CC3.2 |
| SUP-001 | Each provider has an approved purpose, data scope, access limit and failure plan. | Service owner | Onboarding and annual supplier review | SR-6 | CC9.2 |
| EVD-001 | Review records survive alteration or loss of the assessed system. | Operator | Quarterly access, retention and recovery check on protected evidence | AU-9 | CC4.1 |

## Identify

An inventory makes unexpected access and unintended disclosures visible.

| ID | Required outcome | Owner | Evidence and frequency | NIST | AICPA |
|---|---|---|---|---|---|
| AST-001 | Devices, software, service identities and data flows have owners and a business purpose. | Operator | Weekly comparison of approved inventory with dated observations | CM-8 | CC6.1 |
| OPS-001 | Public material and agent inputs disclose only approved information, including in combination. | Maintainer | Review of diffs, reports and metadata before sharing | AC-22 | CC6.7 |

## Protect

Access, changes and data processing stay within the approved scope.

| ID | Required outcome | Owner | Evidence and frequency | NIST | AICPA |
|---|---|---|---|---|---|
| IAM-001 | Human, service and agent access is attributable, least privilege and revocable. Privileged human access requires strong authentication. | Operator | Grant and revocation records at each change and quarterly review | AC-2 | CC6.2 |
| NET-001 | Only approved ingress reaches public services. Administration requires an authorized identity on every network path. | Operator | Weekly comparison of effective bindings and access rules with intended audiences | SC-7 | CC6.6 |
| NET-002 | Each external transfer has an approved caller, destination, purpose and data class, including proxies and jobs. | Operator | Weekly policy and redacted traffic review | AC-4 | CC6.7 |
| HOST-001 | Hosts use supported, patched software and restrict physical access to equipment and media. | Operator | Weekly patch review and quarterly custody check | SI-2, PE-3 | CC7.1, CC6.4 |
| CTR-001 | Workloads have only justified capabilities, mounts, host access and network membership. | Operator | Effective configuration and exception review at each deploy | AC-6 | CC6.1 |
| REG-001 | Only authenticated publishers can write images. Delivery uses authenticated encryption and separate read access. | Operator | Registry policy, TLS and role verification at each release | AC-3, SC-8 | CC6.1, CC6.7 |
| REG-002 | The running image matches an approved immutable artifact, including accessories. | Maintainer | Approved and running digests at each deploy | SI-7 | CC8.1 |
| CHG-001 | Releases have attributable review, passing checks and a recovery plan. Security-sensitive changes require independent approval. | Maintainer | Change record and deployment result per release | CM-3 | CC8.1 |
| APP-001 | Rails changes undergo static security analysis. Findings and scanner errors block acceptance until resolved or explicitly reviewed. | Maintainer | Brakeman result for every pushed revision | SA-11 | CC7.1 |
| DATA-001 | Identity, address and vote links stay restricted. Nonproduction uses synthetic or approved sanitized data. | Data owner | Review of exports, retention, deletion and redaction at each transfer and quarterly | AC-4 | C1.1, C1.2 |
| INT-001 | Authorized votes produce accurate, reproducible scores and unauthorized changes are rejected. | Maintainer | Vote, authorization and scoring checks per release | SI-10 | PI1.3 |

## Agent isolation

These controls apply before access is granted and after any change to tools, privileges, connectivity or data. AGENT-001 applies specifically to isolated assessments.

| ID | Required outcome | Owner | Verification evidence | NIST | AICPA |
|---|---|---|---|---|---|
| AGENT-001 | No action available to the agent may cause an external network communication, whether initiated by the agent itself or by another component acting on its behalf. | Operator | Independent containment results covering direct, delegated and delayed effects | AC-4 | CC6.7 |
| AGENT-002 | Agents cannot change enforcement, approve exceptions or obtain production credentials or raw backups. | Operator | Independent review of effective permissions, mounts and approval paths | AC-6 | CC6.3 |

## Detect

Monitoring identifies failures early enough for a person to act.

| ID | Required outcome | Owner | Evidence and frequency | NIST | AICPA |
|---|---|---|---|---|---|
| DET-001 | Access changes, delivery failures and abnormal activity reach a responsible reviewer without disclosing sensitive data. | Operator | Weekly alert review and quarterly delivery exercise | SI-4 | CC7.2 |

## Respond

The incident lead coordinates containment and communication.

| ID | Required outcome | Owner | Evidence and frequency | NIST | AICPA |
|---|---|---|---|---|---|
| IR-001 | Incidents have a severity, containment decision, preserved evidence, notification decision and corrective review. | Incident lead | Each incident and annual exercise, including [[SECURITY.md]] intake | IR-4 | CC7.4 |

## Recover

Recovery covers loss of a host, storage provider or operator.

| ID | Required outcome | Owner | Evidence and frequency | NIST | AICPA |
|---|---|---|---|---|---|
| BAK-001 | An encrypted off-site copy survives loss of production access and storage. | Operator | Daily backup health and quarterly recovery access review | CP-9 | A1.2 |
| BAK-002 | Restored data meets approved loss and downtime limits and passes integrity checks. | Operator | Monthly isolated restore with measured duration and data age | CP-10 | A1.3 |
