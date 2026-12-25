# frozen_string_literal: true

require "rails_helper"
require "json"
require "open3"
require "sqlite3"
require "tempfile"

RSpec.describe "docs/litestream-restore.md" do
  let(:doc) { Rails.root.join("docs", "litestream-restore.md").read }

  # @lat: [[litestream-restore#Litestream — replication and restore runbook#Health checks#Recovering from a Litestream replication stall (STALL_ALARM)]]
  describe "the supervised stall procedure" do
    let(:procedure) { doc.split("### Recovering from a Litestream replication stall (STALL_ALARM)").fetch(1).split("\n### ").first.to_s.strip }

    it "keeps both copies aligned and distinguishes repeated sync chatter from a WAL failure" do
      lat = Rails.root.join("lat.md", "how-to", "litestream-restore.md").read
      expect(lat).to include(procedure)
      expect(procedure).to include("docker logs", %q(grep -Fv 'msg="replica sync"'), "DB.monitor", "five minutes",
        "prev WAL offset is less than the header size", "known commit", "same prefix", "PRAGMA page_size",
        "Header().PageSize", "4096", "16384", "-12256", "ltx -level all -json")
    end

    it "pins the new RustFS writer and readers before restarting and verifies the new generation" do
      expect(procedure).to include("SWAY_LITESTREAM_PREFIX", "SWAY_LITESTREAM_TARGET_ID", "backup-target.env",
        "monitor.json", "replica_generation", "pending/", "standby-restore.sh drill", "SWAY_REPLICA_URL")
      expect(procedure).to match(%r{/etc/sway/litestream-<target>\.yml.*mv -Tn.*kamal accessory reboot litestream}m)
      expect(procedure).not_to include("This release uses native GCS", "uploads the rendered configuration during boot")
    end

    it "rejects a native Google writer paired with the current S3 monitor before diagnosis" do
      target = procedure.split("2. **Look beyond").first.to_s
      expect(target).to include("compatible legacy release", "monitor reads GCS", "Stop on a mixed deployment")
    end

    it "checks archive access as the approved host operator before pausing any service" do
      preflight = procedure.split("5. **Preserve the old generation.**").fetch(1).split("Pause competing automation").first.to_s
      expect(preflight).to include("approved host operator", "0755", "container UID", "sudo",
        "test -w \"$SWAY_STORAGE_DIR\"", "test -x \"$SWAY_STORAGE_DIR\"", "test -r \"$meta\"", "test -x \"$meta\"",
        "docker inspect", "mktemp", "mv", "Do not change ownership or widen permissions")
    end

    it "distinguishes a persistent local segment from one fetched after a local reset" do
      preserve = procedure.split("5. **Preserve the old generation.**").fetch(1).split("6. **Prepare").first.to_s
      expect(preserve).to include("Rebooting the accessory", "bind mount", "incompatible local L0", "checkDatabaseBehindReplica")
    end

    it "keeps the job role stopped until the new writer has made progress" do
      expect(procedure).to match(/Keep the job role stopped.*fresh remote snapshot.*9\. .*start the job role under supervision/m)
      expect(procedure).to include("bin/jobs", "queued work")
      expect(procedure).not_to include("refresh only the Rails containers")
    end

    it "reloads the edited settings and checks both pins before packaging or rebooting" do
      setup = procedure.split("6. **Prepare a fresh destination.**").fetch(1).split("LitestreamWriter.package").first.to_s
      expect(setup).to include("clean shell", ". deploy/config/sway.env", "test \"${SWAY_LITESTREAM_PATH:?}\" = \"${NEW_PREFIX:?}\"",
        "test \"${SWAY_LITESTREAM_PREFIX:?}\" = \"$NEW_PREFIX\"")
      expect(procedure).to include("before rendering", "before rebooting")
    end

    it "directs current operators away from the old Google settings and alert schedule" do
      lat = Rails.root.join("lat.md", "how-to", "litestream-restore.md").read
      [doc, lat].each do |guide|
        expect(guide.split("## Health checks").first.to_s).to include("Legacy GCS only", "RustFS")
        expect(guide.split("### Check by hand").fetch(1).split("gcloud storage").first.to_s).to include("Legacy GCS only", "RustFS")
      end
      expect(doc).to include("../lat.md/how-to/litestream-restore.md#health-checks", "Legacy alert timing only", "Legacy cron timing only")
    end

    it "installs the writer package from staging into the host mount" do
      expect(procedure).to match(%r{\$WRITER_STAGE/litestream-<target>\.yml.*?/etc/sway/litestream-<target>\.yml})
    end

    it "preserves the old role files and verifies the replacements at their host bind sources" do
      setup = procedure.split("6. **Prepare a fresh destination.**").fetch(1).split("7. **Archive").first.to_s
      expect(setup).to include("/etc/sway/backup-target.env", "/etc/sway/snapshot.json", "/etc/sway/monitor.json",
        "/etc/sway/legislation.json", "[Role files][backup-roles]")
      expect(setup).to match(/Preserve.*for rollback.*Install.*Verify the installed/m)
      expect(doc).to include("[backup-roles]: ../lat.md/explanation/backup-storage.md#role-files")
      expect(Rails.root.join("lat.md", "how-to", "litestream-restore.md").read).to include("[backup-roles]: ../explanation/backup-storage.md#role-files")
    end

    it "checks the replacement legacy monitor against the new Google prefix before resetting its heartbeat" do
      monitor = procedure.split("9. **Reconcile monitoring.**").fetch(1).split("ReplicationHeartbeat.transaction").first.to_s
      expect(monitor).to match(/legacy GCS.*workers paused.*recreate the legacy web and job containers.*SWAY_LITESTREAM_PATH.*NEW_PREFIX.*effective monitor target.*reset approval/m)
    end

    it "recreates both Rails containers and verifies their targets before startup" do
      monitor = procedure.split("9. **Reconcile monitoring.**").fetch(1).split("10. **Prove recovery.**").first.to_s
      expect(monitor).to include("already deployed image", "Do not run `kamal app start`")
      expect(monitor).to match(/recreate the web and job containers.*SWAY_LITESTREAM_TARGET_ID.*start the job role under supervision/m)
    end

    it "checks the rendered settings and deployed images before booting each role" do
      monitor = procedure.split("9. **Reconcile monitoring.**").fetch(1).split("10. **Prove recovery.**").first.to_s
      expect(monitor).to include("starts immediately", "config/deploy.yml", "env.clear", "servers.<role>.options.mount",
        "docker image inspect", "{{.Id}}", "{{.Image}}")
      expect(monitor).to match(/preflight.*kamal app boot --roles web --version .*WEB_VERSION.*kamal app boot --roles job --version .*JOB_VERSION/m)
      expect(monitor).not_to include("Leave the job container stopped")
    end

    it "retargets the installed standby service for either backend before scheduled pulls resume" do
      proof = procedure.split("10. **Prove recovery.**").fetch(1).split("11. **Rollback.**").first.to_s
      installed = proof.split("For both backends").fetch(1)
      expect(installed).to include("/etc/default/sway-standby-restore", "SWAY_REPLICA_URL", "gs://$SWAY_GCS_BUCKET_DB/$NEW_PREFIX",
        "s3://$SWAY_GCS_BUCKET_DB/$NEW_PREFIX", "SWAY_LITESTREAM_TARGET_ID", "overrides", "before resuming scheduled pulls")
    end

    it "requires cron and heartbeat evidence even when progress sends no recovery message" do
      proof = procedure.split("10. **Prove recovery.**").fetch(1).split("11. **Rollback.**").first.to_s
      expect(proof).to include("heartbeat progression", "successful cron check-in", ":healthy", ":recovered")
      expect(proof).not_to include("confirmed notification delivery")
    end

    it "checks a closed synthetic database against reviewed L0 evidence and fails closed on corrupt input" do
      probe = Rails.root.join("scripts", "litestream-page-size.rb")
      evidence = {level: 0, txid: "00000000000027b1", page_size: 4096, wal_offset: 32, wal_size: 4120}
      Tempfile.create do |copy|
        copy.close
        SQLite3::Database.new(copy.path) do |db|
          db.execute("PRAGMA page_size = 16384")
          db.execute("CREATE TABLE marker (id INTEGER)")
        end
        check = lambda do |payload|
          Open3.capture3(RbConfig.ruby, probe.to_s, copy.path, stdin_data: payload)
        end
        output, _, status = check.call(JSON.generate(evidence))
        expect(status.exitstatus).to eq(2)
        expect(output).to include("mismatch", "16384", "4096", "-12256")
        output, _, status = check.call(JSON.generate(evidence.merge(page_size: 16384, wal_size: 16408)))
        expect(status.exitstatus).to eq(0)
        expect(output).to include("match only")
        ["{", "{}", JSON.generate(evidence.merge(page_size: 123)), JSON.generate(evidence.merge(wal_size: 42))].each do |bad|
          _, _, status = check.call(bad)
          expect(status.exitstatus).to eq(1)
        end
      end
    end

    it "protects the source and requires an empty generation, a matching baseline and isolated restore proof" do
      expect(procedure).to include("production.sqlite3-wal", "production.sqlite3-shm", "$SWAY_STORAGE_DIR/.production.sqlite3-litestream",
        "checkDatabaseBehindReplica", "ReplicationHeartbeat", "last_replica_txid", "integrity_check", "exact marker", "Rollback")
      expect(procedure).to match(/kamal accessory stop litestream.*mv -Tn.*kamal accessory reboot litestream/m)
      expect(procedure).not_to match(/docker exec litestream sh|gcloud storage (?:mv|rm)|rm -rf|restore -o \/data\/production/)
    end
  end

  # @lat: [[litestream-restore#Litestream — replication and restore runbook#The standby copy#Rehearse standby recovery from RustFS]]
  it "documents an isolated RustFS restore and a supervised return to the previous schedule" do
    lat = Rails.root.join("lat.md", "how-to", "litestream-restore.md").read
    heading = "### Rehearse standby recovery from RustFS"
    rehearsal = doc.split(heading).fetch(1).split("\n### ").first.to_s.strip
    expect(lat).to include(rehearsal)
    expect(rehearsal).to include("SWAY_LITESTREAM_TARGET_ID", "SWAY_REPLICA_URL", "SWAY_S3_ENDPOINT", "SWAY_S3_CA_FILE", "SWAY_S3_CREDENTIALS_FILE",
      "0600", "read-only", "integrity_check", "committed marker", "standby-restore.sh drill")

    schedule = doc.split("### Change or roll back the standby schedule").fetch(1).split("\n## ").first.to_s.strip
    expect(lat).to include(schedule)
    expect(schedule).to include("refuses existing files or timer enablement links", "leaves the timer disabled and inactive",
      "standby-restore.timer", "daemon-reload", "Google")
  end
end

RSpec.describe "lat.md/how-to/litestream-restore.md" do
  let(:doc) { Rails.root.join("lat.md", "how-to", "litestream-restore.md").read }

  it "quotes the stall alarm exactly as the job sends it" do
    expect(doc).to include(ReplicationLagCheckJob::STALL_ALARM), <<~MESSAGE
      lat.md/how-to/litestream-restore.md does not contain the exact text of
      ReplicationLagCheckJob::STALL_ALARM. Either the constant changed and the
      doc needs the same edit, or the doc's copy picked up a typo. Quote the
      constant's current value word for word.
    MESSAGE
  end

  it "quotes the read-failure alarm exactly as the job sends it" do
    expect(doc).to include(ReplicationLagCheckJob::READ_FAILURE_ALARM), <<~MESSAGE
      lat.md/how-to/litestream-restore.md does not contain the exact text of
      ReplicationLagCheckJob::READ_FAILURE_ALARM. Either the constant changed
      and the doc needs the same edit, or the doc's copy picked up a typo.
      Quote the constant's current value word for word.
    MESSAGE
  end

  it "quotes the empty-listing alarm exactly as the job sends it" do
    expect(doc).to include(ReplicationLagCheckJob::EMPTY_LISTING_ALARM), <<~MESSAGE
      lat.md/how-to/litestream-restore.md does not contain the exact text of
      ReplicationLagCheckJob::EMPTY_LISTING_ALARM. Either the constant changed
      and the doc needs the same edit, or the doc's copy picked up a typo.
      Quote the constant's current value word for word.
    MESSAGE
  end

  it "quotes the recovery message exactly as the job sends it" do
    expect(doc).to include(ReplicationLagCheckJob::RECOVERY_MESSAGE), <<~MESSAGE
      lat.md/how-to/litestream-restore.md does not contain the exact text of
      ReplicationLagCheckJob::RECOVERY_MESSAGE. Either the constant changed
      and the doc needs the same edit, or the doc's copy picked up a typo.
      Quote the constant's current value word for word.
    MESSAGE
  end

  it "names the cron monitor's slug exactly as the job sets it" do
    expect(doc).to include(ReplicationLagCheckJob::MONITOR_SLUG), <<~MESSAGE
      lat.md/how-to/litestream-restore.md does not contain
      ReplicationLagCheckJob::MONITOR_SLUG. The monitor is runtime state that
      lives only in the Sentry project — nothing in this repository can
      rebuild it, which is why the slug has to be written down here. If the
      slug changed, update the doc to match.
    MESSAGE
  end

  it "does not claim a healthy replica reports a recent transaction and no repeated errors" do
    expect(doc.downcase).not_to include("healthy replica"), <<~MESSAGE
      lat.md/how-to/litestream-restore.md still contains "healthy replica" somewhere.
      That claim can read as healthy while every upload fails, because the
      field it relied on advances on an upload ATTEMPT, not a successful
      one. Remove it — the three alarm constants above are what a reader
      should trust instead.
    MESSAGE
  end

  it "does not tell the reader to run the copier's own status subcommand" do
    expect(doc).not_to match(/^docker exec litestream litestream status\b/), <<~MESSAGE
      lat.md/how-to/litestream-restore.md has a line starting with
      `docker exec litestream litestream status`. That command reports the
      local position and the write-ahead-log size, not the copy's position,
      and it can report "replicating" while every upload fails. Do not
      present it as something to run — remove the line, or move it out of
      any fenced command block if it is only being named as something not
      to run.
    MESSAGE
  end

  it "does not tell the reader to run a hand-run Rails command for checking replication" do
    expect(doc).not_to match(/bin\/rails (litestream|replication)|rake (litestream|replication)/), <<~MESSAGE
      lat.md/how-to/litestream-restore.md names a bin/rails or rake command for
      checking replication. This phase deliberately adds none: every
      fault announces itself through the three alarms within 30 minutes with
      nobody watching. Remove the command.
    MESSAGE
  end

  it "still says the litestream container is distroless" do
    expect(doc).to include("distroless"), <<~MESSAGE
      lat.md/how-to/litestream-restore.md no longer says the litestream container is
      distroless. That fact is still true after the rewrite — `docker exec`
      still has to invoke the binary directly, since there is no shell
      inside the container. Restore the paragraph.
    MESSAGE
  end

  it "still explains that authentication fails on every attempt rather than when the config is read" do
    expect(doc).to include("fails on every attempt"), <<~MESSAGE
      lat.md/how-to/litestream-restore.md no longer explains that an authentication
      fault fails on every attempt rather than when the config is read. That
      fact is still true, and it is now the explanation behind the stall and
      read-failure alarms — restore the paragraph.
    MESSAGE
  end
end
