---
lat:
  mode: explanation
---
# The Litestream credential

The default Google replica uses a service-account key file on disk. [[deploy-configuration#Private Litestream replica selection]] describes the optional S3 credentials.

Getting that file onto the right machine, with the right permissions, has several sharp edges.

## Why the key has to be a file on the host

The native client reads the provider's standard credential chain: a service-account JSON file plus the variable naming it. It cannot take the JSON from an environment variable.

The accessory starts the replication binary directly. The file must exist on the host before the accessory boots. The file remains available for Google rollback.

The credential never lands in the working tree: it goes from the password
manager straight down the SSH pipe to the host. Pushing it is idempotent, so
running it on every deploy also handles rotation, and it exits non-zero on any
failure so the deploy stops rather than continuing with a stale key.

## Two accounts, and they are not interchangeable

The writing account can delete objects in the backup bucket, because replicating means tidying up old segments as it goes. The reading account can only look.

The machine serving production needs the writer. A standby only ever pulls a
copy down for itself, and giving it the writer's key would mean the machine
holding the second copy could erase the first. Doubling the
number of machines that can destroy the only offsite copy buys nothing.

Naming a machine by hand without also asking for the reading key is therefore
refused. That combination is almost always a slip, and the cost of the slip is
the paragraph above.

## Why the destination is read out of the deploy configuration

[[lib/sway/deploy/litestream_key.rb#LitestreamKey|Sway::Deploy::LitestreamKey]] skips native key provisioning after validating an S3 destination. In native mode it invokes [[scripts/provision-litestream-key.sh]], which reads the machine, SSH identity, and path from `config/deploy.yml` so the credential cannot drift from the deploy.

The destination comes from the accessory's own volume mount, which makes that
one file the place to change when the accessory moves to another machine. It
also means the host override that moves the application to another machine in a
single command moves the credential with it: sending the app to a new machine
while the credential still goes to the old one leaves the replicator on the new
machine starting up healthy and copying nothing, which is hard to notice.

That file is read the way the deploy tool reads it — rendered as a template
first, then parsed as YAML. Parsing it as plain YAML works only while
every template tag in the file sits inside quotes; a bare tag for the machine's
address would come back as the tag's own characters, as though they were a
hostname. That fails loudly rather than sending the credential somewhere wrong,
but it still fails.

A practice run skips it. The script can only resolve the production machine, a
practice machine runs no replication at all, and two copies writing to the same
place in cloud storage corrupt each other's history.

## Why the key file needs no elevated privileges

The key lives under the deploy account's own home rather than under a system directory.

The deploy account owns the credential in a private directory. [[scripts/provision-litestream-key.sh]] prepares a new file before replacing the old one. For the writer, a POSIX access control list grants read access only to the additional UID configured in [[config/deploy.yml]]. The standby reader stays owner-only. A failed grant leaves the previous credential intact.

Litestream uses the Rails UID and GID to write SQLite sidecars and replication state. With all capabilities dropped, even UID zero cannot bypass ordinary file permissions. The credential mount is read-only. Docker checks access to the key, directory and database. The [[replication-lag-check-job-design#ReplicationHeartbeat holds exactly one row|replication monitor]] separately checks cloud progress.

## Why the accessory is restarted after each deploy

Deploying restarts the application containers and leaves accessories alone, so the replicator keeps running with the key and configuration it started with.

Restarting it explicitly is what picks up a rotated key or a changed replication
configuration. The gap while it restarts costs nothing, because replication
resumes from where it stopped. [[lib/sway/deploy/accessories.rb#Accessories|Sway::Deploy::Accessories]] runs `kamal accessory reboot`
on routine deploys (`--initial-deploy` false, the default) and `kamal accessory boot`
when `--initial-deploy` is passed on a fresh machine.
