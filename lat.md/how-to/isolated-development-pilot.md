---
lat:
  mode: how-to
---

# Pilot isolated development for Sway and Open Legislator

Use one local Docker Sandbox to test both projects with disposable credentials. Keep the current setup available until the checks pass. This is a proposed rollout, not a production deployment.

**Operator** means the person controlling the Mac, vault and releases. **Agent** means the coding agent assigned to the step. Run host commands in a trusted Mac terminal from the Sway root. Run guest commands only inside the pilot. Leave a failed check unticked. Resume only after correcting and retesting it. If abandoning a running pilot, go to F. If isolation is in doubt, stop the sandbox immediately and review any recovery from a trusted environment.

1. Review the Mac setup and prepare a sandbox.
2. Test the normal development workflow with synthetic data.
3. Decide whether to adopt it before migrating any credentials.

Run `scripts/agent-lab/checklist` to create or resume the Git-ignored `AGENT-PILOT.md` in the project root. Run `scripts/agent-lab/checklist done A1` for a completed step, `scripts/agent-lab/checklist skip E2` for a step you omit, and `scripts/agent-lab/checklist undo A1` to reopen either. When leaving early, record the failed gate as failed beside its unticked box, mark only unattempted steps you bypass as skipped (`[-]`), and go directly to F even if the failed gate still appears first. Keep this tracked template blank. The pilot export and image build contexts exclude the local checklist. Host development containers can read it through the checkout bind mount. The local copy retains its own edits when the template changes.

Use the checkboxes in order. The operator confirms the isolation and release gates. Record only pass/fail and commit IDs. Keep tokens, raw logs, database contents and decrypted configuration out of this file and chat.

## Prepare the Mac

Start with the two Git checkouts as siblings. If necessary, set `OPEN_LEGISLATOR_DIR` to the other checkout's absolute path. Keep the vault locked during the pilot.

- [ ] **A1 · Operator** Review [[scripts/agent-lab/pilot]] and [[scripts/agent-lab/inventory]] from a trusted revision. Install the [local Docker Sandboxes CLI](https://docs.docker.com/sandboxes/) on the Mac. Run `sbx login` if needed from a trusted terminal. Confirm `sbx create --help` supports `--skills` and `--static-mcp`. Before creating anything, check the host credentials and global network policy below.
- [ ] **A2 · Operator** Run the checks below. Confirm that the host Docker engine is local, the sandbox name `sway-lab` is unused and both printed commits are the ones you intend to share. Review tracked files in both commits for credentials, real data and untrusted startup hooks.
- [ ] **A3 · Agent** Classify the variable names by consumer. Separate plain configuration, synthetic test data, Rails-only development secrets, pre-boot settings and production-only secrets. Check [[scripts/dip/secrets-root.sh]], [[.dockerdev/compose.yml]], preview, mobile and the Open Legislator launchers.

```bash
scripts/agent-lab/test-inventory
scripts/agent-lab/test-checklist
scripts/agent-lab/test-pilot
scripts/agent-lab/test-export
scripts/agent-lab/inventory
scripts/agent-lab/pilot check
```

Before creation, run these checks privately. A failed command or an unreviewed result blocks creation.

1. Run `sbx secret ls --global --quiet`. The host proxy can authorize guest requests without putting a token in the guest environment. Require an empty list or only explicitly approved, disposable credentials needed for this pilot. Use a clean, independently configured sandbox daemon/account if existing grants are unrelated.
2. Check `sbx settings get kit.shortcuts.codex` and review the effective kit, including requested credentials, mounts, startup hooks and SSH access during build and runtime. The helper requests the Codex kit by name. Proceed only with a trusted kit whose effective permissions match the pilot.
3. Before changing SSH forwarding, run `sbx settings get --json ssh.agentForwardingEnabled`. Record the effective value, its source and any prior user override in the local checklist for F3. Require an effective value of `false` for the pilot. Forwarding defaults to enabled and can authorize authentication and signing with host keys. If forwarding is enabled, only the operator may change this daemon-wide setting with `sbx settings set ssh.agentForwardingEnabled false` and `sbx daemon restart`. Coordinate the restart and loss of forwarding with other sandbox users, then recheck the effective value. Use an isolated daemon if the shared one must keep forwarding. [Docker credential settings](https://docs.docker.com/ai/sandboxes/configuration/credentials/)
4. Inspect the active global network rules with `sbx policy ls --wide`. Require a deny-by-default baseline with only pilot-compatible grants. On a fresh, dedicated local daemon with uninitialized policy, the operator runs `sbx policy init deny-all` once, then inspects the rules again. If the effective baseline is unclear or incompatible, stop and use a separately configured daemon. Leave shared policy intact.

The inventory reads tracked example files by default. The operator can run `scripts/agent-lab/inventory .env.development .env.test .env.preview` privately to compare names. It rejects unsupported multiline records. Never source an unfamiliar dotenv file.

## Seed the two repositories

[[scripts/agent-lab/pilot]] creates a local [sandbox without a host workspace](https://docs.docker.com/reference/cli/sbx/create/). The guest has a separate Docker engine. The two exports share that guest and its development credentials.

- [ ] **B1 · Operator** After A1 passes, run `scripts/agent-lab/pilot create` once. Before seeding or attaching any agent, repeat the A1 checks and run `sbx secret ls --sandbox sway-lab --quiet`. Require a successful listing and review every name against the pilot’s minimum authority. Repeat before each later attachment. Scope each required development host and port grant to `--sandbox sway-lab`, then inspect all effective rules with `sbx policy ls sway-lab --wide`. Hostname policy can permit access to a denied service sharing an allowed IP (see `sbx policy --help`). Where that overlap could expose production, private LAN, tailnet, host administration or vault services, require independent network isolation. Proceed to seed only after verifying the boundary with the B2 canaries. Leave shared skills and MCP disabled for the first trial.
- [ ] **B2 · Operator** Run `scripts/agent-lab/pilot verify`. Check the sandbox mounts and Docker context independently. The helper compares daemon IDs, checks Compose, Git and tar, and rejects selected inherited variables. It cannot prove containment. Use disposable canaries for denied file and network access, never production endpoints.
- [ ] **B3 · Operator** Substitute the two reviewed full commit IDs from A2 below. Before attaching an agent, record each project name, full guest baseline commit ID and tree ID in the Mac checklist using the command below. Require one commit and no remotes for each project. Keep the trust settings on the Mac outside the guest.
- [ ] **B4 · Agent** From the guest, confirm both project directories are usable and that no host checkout, production key, database snapshots or host Docker socket are shared. Report missing tools without requesting secrets.

```bash
scripts/agent-lab/pilot seed SWAY_COMMIT OPEN_LEGISLATOR_COMMIT
sbx exec sway-lab sh -ec '
  cd "$HOME/workspace"
  for project in sway open-legislator; do
    cd "$project"
    test "$(git rev-list --count HEAD)" = 1
    test -z "$(git remote)"
    printf "%s (commit, tree)\n" "$project"
    git rev-parse HEAD "HEAD^{tree}"
    cd ..
  done
'
sbx run --name sway-lab
```

The export omits uncommitted work, Git history, dotenv files including examples, encrypted credentials and common key and SQLite filenames. Filename exclusions cannot detect secrets under other names. Seeding refuses existing project folders. Inspect a partial import before starting over.

## Prove development works without production access

Keep the pilot disposable. The guest can run downloaded code and read any credentials supplied to it. Use synthetic data until both projects pass the trial.

- [ ] **C1 · Agent** Install both projects’ pinned tools in the guest. Adapt Sway’s [[scripts/dip/provision.sh]], [[scripts/dip/dev.sh]] and Compose inputs for synthetic dotenv and deployment settings, with preview and tunnels off. Test a missing secret and a fresh worktree. Adapt Open Legislator’s `dip.yml`, `scripts/dip/dev.sh`, certificates and seeds for the guest. Replace live imports with synthetic fixtures, including one public Baltimore matter with file number `PILOT-001`. Complete the network and certificate setup below before C2.
- [ ] **C2 · Agent** Verify the guest engine ID from B2 and separate Compose projects and volumes. Provisioning resets data. In each guest checkout run its commands below. Require passing suites and healthy web, jobs, Vite and Caddy in both stacks. After changing job code, drain and restart that project’s guest jobs service.
- [ ] **C3 · Operator** Publish only Sway’s guest HTTPS listener on Mac loopback with `sbx port publish sway-lab 127.0.0.1:13333:3333`. Use a fresh, unsynced browser profile without personal accounts, extensions or saved credentials. Browse only `https://sway-pilot.test:13333`. Verify TLS, redirects, assets, hot reload and registration/sign-in with a disposable local passkey or virtual authenticator. Localhost cookies can reach other localhost ports, and passkey relying-party IDs do not include a port.
- [ ] **C4 · Agent** From Sway’s running web container, run both read-only checks below. Require the synthetic matter from both. Exercise a local background job and check persistence after restarting the sandbox. From each intended agent client, run `docker info --format '{{.ID}}'` and `dip compose ps` in each guest checkout. Require the verified guest daemon, expected services and no per-command operator approval. Run one ordinary Compose exec in each project through each client to confirm it can operate the guest stack. Test only the required host llama.cpp port with operator approval. Record gaps in mobile simulator access, Lat, CQ and issue tracking.
- [ ] **C5 · Operator** Decide whether the two projects and required agent clients can share the stack with acceptable performance. If either fails, retain the existing workflow and go to F. Consider a separate Lima trial after cleanup. Do not relax production access to make a test pass.

1. **C1, operator and agent.** Resolve `sway-pilot.test` only to `127.0.0.1` on the Mac. Issue a dedicated, single-name leaf certificate from an already trusted development CA on the operator side. Deliver only the leaf and its key to guest Caddy. Omit the mkcert CA directory mount and bypass certificate regeneration in the pilot launchers. Keep the CA key on the operator side and decline guest-issued roots. In the guest set `DEV_TUNNEL_HOST`, `WEBAUTHN_RP_ID` and `SWAY_DEV_BROWSER_HOST` to `sway-pilot.test`, `SWAY_DEV_BROWSER_PORT=13333` and `WEBAUTHN_ALLOWED_ORIGINS=https://sway-pilot.test:13333`. Verify Caddy accepts this host on guest port 3333, preserves the browser authority and proxies the Vite assets and HMR socket at that same public origin.
2. **C1, agent.** In the verified guest engine run `docker network create --internal sway-pilot-api` once. In each guest Compose configuration declare this network as external by that exact name. Add only Sway’s API consumers (web and jobs) and Open Legislator’s web service to it, preserving each service’s existing project networks. Give the latter the alias `ol-api-pilot` and permit that exact host in its development Rails host allowlist. Set `OPEN_LEGISLATOR_BASE_URL=http://ol-api-pilot:4400/baltimore/api/v1` in the Sway containers and align any locale override. Keep databases, Open Legislator ports and this network inside the guest. Its Caddy listens on 4443, Rails on 4400 and Vite on 4436.
3. **C2, agent.** Run each sequence in its own guest terminal. Leave each dev launcher running.

```bash
# Guest terminal 1
cd "$HOME/workspace/open-legislator"
dip provision && dip run rspec && dip run vitest && dip run dev
```

```bash
# Guest terminal 2
cd "$HOME/workspace/sway"
dip provision && dip run verify && dip run dev
```

4. **C4, agent.** In another guest terminal run the following from the Sway root. The first check exercises Open Legislator’s jurisdiction-scoped route. The second exercises the Sway client. Its current absolute `/api/v1/` request path can discard the jurisdiction prefix. A direct GET alone cannot pass C4. If the client fails, correct the integration in the pilot and rerun both checks before adopting it.

```bash
dip compose exec -T web bin/rails runner '
  require "net/http"
  base = Sway::Settings.upstream.open_legislator_base_url
  abort "Unexpected pilot API URL" unless base == "http://ol-api-pilot:4400/baltimore/api/v1"
  uri = URI("#{base}/matters?file_number=PILOT-001")
  response = Net::HTTP.get_response(uri)
  abort "Pilot API check failed" unless response.code == "200" &&
    JSON.parse(response.body).fetch("data").any? { |m| m["file_number"] == "PILOT-001" }
'
dip compose exec -T web bin/rails runner '
  base = Sway::Settings.upstream.open_legislator_base_url
  abort "Unexpected pilot API URL" unless base == "http://ol-api-pilot:4400/baltimore/api/v1"
  client = OpenLegislator::Client.new(base_url: base)
  abort "Pilot client check failed" unless client.matter_by_file_number("PILOT-001")&.fetch("file_number") == "PILOT-001"
'
```

## Introduce development credentials

Give each application a distinct development key. A process with that key can read every secret in its development file.

- [ ] **D1 · Agent** Build the development credential path behind the existing configuration interface. Pin the development file and key paths, prevent fallback to shared or production credentials, and keep tests independent of real keys. Use Rails 8.1 [credentials:fetch](https://guides.rubyonrails.org/v8.1/8_1_release_notes.html) only for a required individual setting. Check the host boot guard and avoid a Compose startup dependency cycle.
- [ ] **D2 · Operator** Before creating or delivering a key, check both the trusted checkout and its guest checkout for each project. From each repository root, require `git check-ignore -v config/credentials/development.key` to show the project’s ignore rule and `git ls-files -- config/credentials/development.key` to succeed with empty output. Stop if any checkout fails either check. Create low-privilege development accounts with quotas. In a separate trusted checkout with no production keys or exported master key, run `bin/rails credentials:edit --environment development` in an approved Rails environment. Back up the new development key separately. Deliver only that application's development key and encrypted development file to the guest. Never share an unlocked vault session.
- [ ] **D3 · Agent** Check that a wrong key fails safely, test runs need no secrets, and guest shell output, build layers and browser assets contain no private test canaries. Re-run C2–C4. Commit only reviewed changes. Keep development keys out of Git.
- [ ] **D4 · Operator** Inspect the changes outside the guest. Recover a clean pilot from the backed-up development key. On a failed review or recovery, keep the existing setup and go to F. Adopt the workflow only after both succeed. Retire old development secrets and rotate any confirmed production exposures with a service-specific recovery plan.

## Keep production changes separate

The pilot can finish without any production change. Treat the following as a separate decision for a trusted release checkout. Existing production and backup keys must remain recoverable.

- [ ] **E1 · Operator** Keep current Bitwarden delivery by default, mark E2 through E4 skipped and go to F. If you choose to migrate, first back up the encrypted file and key separately. Before creating or restoring either file in the trusted release checkout, add the exact line `/config/credentials/production.yml.enc` to its local exclude file (locate it with `git rev-parse --git-path info/exclude`). From the checkout root, run `git check-ignore -v -- <path>` separately for `config/credentials/production.yml.enc` and `config/credentials/production.key`. Require an excluding pattern for each. Run `git ls-files -- config/credentials/production.yml.enc config/credentials/production.key` and require success with empty output. Stop if any check fails. Prove recovery with a matching release before proceeding.
- [ ] **E2 · Agent** Using synthetic fixtures, test the release preflight for a missing, incorrect or stale encrypted file. Inspect [[config/deploy.yml]], [[docker/dockerfiles/production.alpine.dockerfile]] and its sibling ignore file. Verify the local build includes the intended ciphertext, excludes keys, and can compile assets without the production master key before removing the build secret.
- [ ] **E3 · Operator** Keep [[active-record-encryption-keys#A lost key is a permanent loss|database encryption keys]], infrastructure and signing credentials independent. Preserve existing values during migration. Review the exact revision, dependencies, build hooks and deploy scripts in a trusted checkout. Rehearse a restore and rollback before authorizing a release.
- [ ] **E4 · Operator** After a separately authorized release, check decryption, application health, jobs and backup freshness. On failure restore the previous image with its matching credential set. Re-encrypting the credentials file does not revoke any exposed provider token.

## Preserve work and stop safely

The guest repositories start from independent baseline commits. Keep the sandbox until all wanted changes have been reviewed and exported.

- [ ] **F1 · Agent** In each guest repository, check `git status --short` and commit each finished change separately. Identify the commits after the baseline. Do not include keys or local data.
- [ ] **F2 · Operator** Pause guest edits. For each project, use its saved B3 commit in the Mac export below. Keep the sandbox if the saved baseline is missing or no longer an ancestor (including an amended root). Recover against the recorded B3 tree in isolation before cleanup. Inspect all exports as untrusted data.
- [ ] **F3 · Operator** Stop with `sbx stop sway-lab`. Confirm the original stack still works. Remove the sandbox only after verifying exports and backups. If abandoning the pilot, revoke its temporary credentials and remove only the pilot hostname mapping, leaf certificate and key, disposable passkey and dedicated browser profile. If isolation failed, keep the guest stopped and skip any agent or export steps that would require restarting it until the operator has reviewed the exposure.

After removing the sandbox, restore SSH forwarding only if A1 changed it and the operator and affected daemon users agree to the rollback and restart. Restore the recorded override with `sbx settings set ssh.agentForwardingEnabled VALUE` (substitute its prior value), or run `sbx settings unset ssh.agentForwardingEnabled` if A1 introduced the override. Run `sbx daemon restart` and verify the effective value and source against the A1 record. [Docker settings commands](https://docs.docker.com/reference/cli/sbx/settings/)

```bash
# Mac, once per project. Substitute its full B3 guest commit ID.
(
  set -eu
  umask 077
  project=sway
  base=FULL_B3_GUEST_COMMIT_ID
  out=$(mktemp -d)
  guest_git() { sbx exec sway-lab sh -ec 'cd "$HOME/workspace/$1"; shift; exec git --no-replace-objects "$@"' sh "$project" "$@"; }
  tip=$(guest_git rev-parse HEAD)
  guest_git merge-base --is-ancestor "$base" "$tip"
  guest_git rev-parse "$tip^{tree}" > "$out/expected-tree"
  guest_git diff --binary --full-index --no-ext-diff --no-textconv "$base" "$tip" -- > "$out/changes.diff"
  merges=$(guest_git rev-list --count --merges "$base..$tip")
  if [ "$merges" = 0 ] && [ "$tip" != "$base" ]; then
    guest_git format-patch --stdout --binary --full-index "$base..$tip" > "$out/series.mbox"
  fi
  printf 'Review %s for %s at %s\n' "$out" "$project" "$tip"
)
```

1. In a fresh disposable review environment with no credentials or host mounts, recreate the filtered snapshot from the reviewed A2 revision using B3’s export filters. Require its clean index and `git write-tree` to match the B3 tree ID recorded on the Mac.
2. Transfer the export there as data. Inspect the changes and any commit messages before replaying. For a linear series, apply `git am --empty=keep series.mbox` in that checkout. For a merge, apply `git apply --index --binary changes.diff` to the clean filtered baseline. An empty cumulative diff needs no application.
3. Run `git write-tree` and compare its full output with `expected-tree`. If replay fails or differs, retry the cumulative diff on a fresh copy of the same verified baseline. Keep the sandbox until both projects match and all wanted work has been reviewed and preserved outside it. Integrate approved edits through normal code review.
