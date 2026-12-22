---
lat:
  mode: explanation
---

# The standby copy of the production database

`scripts/standby-restore.sh` fetches Sway's production database from the replica into an isolated or nightly standby copy. Restore and installation use different privileges.

## Installing from an account that cannot sudo

The standby service account owns the restore directory and the protected reader file. The restore addresses the local Docker daemon.

Installation needs a separately authorized administrator. That account needs the reviewed script at a known absolute path when the service account's home directory cannot be traversed.

The administrator's preserved settings contain paths and deployment configuration. The restore receives its credentials from the separate reader file. The installer rejects an existing installation and leaves the service and timer inactive so configuration review can finish before a scheduled-path restore.

## Why the standby fetches instead of the live machine sending

The obvious arrangement — have the replicator on the serving machine send to two places at once — is not available, so the standby pulls a copy down for itself.

The pinned version accepts exactly one destination per database, and that slot
holds the replica. Measured against it directly rather than read from a
manual: a settings file listing two destinations is refused outright, and the
command-line help still advertises a list, so the help is wrong. Pulling is the
better shape anyway — nothing on the live machine changes, and no second copying
program sits beside the live database, which is the arrangement that damages
both.

The locally materialized standby copy helps when the serving machine or replica
source is unavailable. A corrupt replica can still invalidate this recovery
route. The scheduled snapshots provide a separate lineage.

Each successful run validates SQLite integrity and row counts and records the
restore duration. The isolated rehearsal also supports a comparison to a known
committed marker under the recovery runbook.

The directory it writes to is deliberately not the one the old live database
sat in, because the change that removes that directory must not touch this copy.

## Why continuous replication and six-hourly copies both run

Continuous replication and the scheduled six-hourly copy answer different
questions, so neither replaces the other.

Replication is how a dead disk is recovered from: it copies the primary
database continuously. A six-hourly copy is a snapshot of one moment, which is
what undoes a bad migration or an accidental delete — something replication
faithfully reproduces rather than protects against. The scheduled copy also
closes a gap the boot-time backup leaves: that one runs only when a container
starts, so between deploys there can be days or weeks with no new copy. Both
run, and each deletes only its own old copies.

The background-job database is deliberately not copied, for the reason recorded
where the copied set is chosen.

## Why a deploy makes at most one backup copy

The boot-time backup is bounded to one copy per deploy by a guard rather than
running whenever the container starts.

A container that keeps crashing keeps restarting, and an unbounded rule would
make a fresh copy on every restart — filling the disk fastest exactly when
something is already wrong, and burying the last copy taken while the
application was healthy under a run of copies taken while it was not.

## Why the fetch refuses to run without its disk

The run checks that the standby folder's data disk is mounted before it writes anything, and the service unit names the same mount as a requirement.

Without that check the copy lands on the memory card the machine boots from,
fills it, and reports success — the worst of the three outcomes, because it
looks like a working backup. That can happen on any machine whose data disk is unmounted,
which is why the check is on the mount rather than on the folder: an unmounted
mount point is an ordinary writable directory.

## What check has to try, and for whom

`check` existed to answer "would a run work", and answered a different question: whether four conditions held for whoever typed the command.

Both halves of that mismatch were measured on the first machine. The standby folder was `0755` and owned by the installing account, so the account the timer runs as could enter it and could not create anything in it — and every readiness line still said yes. Writing is the whole job, so a `check` that never attempts a write is reporting on the wrong thing.

The account is the other half. The install is done by a sudoer and the fetch is done by the service account, and those are routinely different people. Answers are therefore produced by running each test as the service account, and where that is impossible from the current account the line reads `unknown` rather than borrowing the caller's own answer.

The write test creates a file where the fetch would create one and removes it again, which is why `check` is no longer described as touching nothing.

## RustFS mount guard

[[scripts/standby-rustfs.sh]] keeps object data in a dedicated directory below the mounted disk. A directory left on the boot card can look like the SSD after an unplug, so existence alone cannot establish readiness.

The disk identity comes from the required SWAY_STANDBY_UUID setting. The exact mount must be an ext4 filesystem root on a USB block device matching its UUID link, separate from the boot filesystem. The data path allows neither symlinks nor intervening or descendant mounts. UID 10001 owns it with the service account’s primary group and mode 0770. The probe repeats these checks inside the directory and writes as the service account.

Installation refuses existing files, units, overrides and named containers. Each file is published without replacement after another disk check. The root-owned unit is 0644 and defaults are 0640 for the service group even with umask 077. Neither contains key material. A partial installation blocks a retry so an operator can inspect it. Reloading systemd leaves the unit disabled and inactive. Starting and enabling it are separate decisions.

Startup requires Docker and Tailscale. The service account compares the rendered unit and defaults to the installed files and checks ownership and permissions. A missing address on tailscale0 blocks the probe and startup. The API binds to the selected Tailscale IPv4 address with the console disabled. The local Docker socket uses the pinned Linux ARM64 RustFS 1.1.0 image without pulling. An explicit bind mount prevents Docker from creating a missing source on the boot card.

The HTTPS configuration supplies a protected certificate directory and a separate trusted CA file. The startup check verifies the certificate chain, the private address in the certificate SAN and the matching key before the container opens its listener. RustFS reads the leaf certificate and key through a read-only mount outside object storage. The CA signing key stays with the certificate issuer.

The administrator file belongs to the service account and its primary group with mode 0600 and contains only the administrator key pair. Docker access confers host privileges. Litestream and restore clients need separate credentials scoped to their own operations and bucket prefixes.

Objects and the restored database share one failure domain. Free space has to cover retained objects, growth and the next scratch restore alongside the existing database. A second independent copy remains necessary for disk loss.
