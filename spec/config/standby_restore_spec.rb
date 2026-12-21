# frozen_string_literal: true

require "rails_helper"
require "open3"
require "tmpdir"
require "digest"
require "json"
require "sqlite3"

# @lat: [[litestream-restore#The standby copy]]
RSpec.describe "scripts/standby-restore.sh" do
  let(:standby_script) { Rails.root.join("scripts", "standby-restore.sh").read }

  it "is executable, so systemd can run it without a wrapper" do
    expect(Rails.root.join("scripts", "standby-restore.sh").executable?).to eq(true)
  end

  describe "holding no value of its own" do
    it "names no address" do
      # Both shapes: a numeric address, and a name on a private network.
      expect(standby_script).not_to match(/\b\d{1,3}(\.\d{1,3}){3}\b/)
      expect(standby_script).not_to match(/\b[\w-]+\.local\b/)
    end

    it "names no cloud folder" do
      expect(standby_script).not_to match(%r{\b(gs|s3)://[a-z0-9]}),
        "a baked replica URL goes on quietly fetching a folder nobody writes to " \
        "any more, and every run still reports success"
    end

    it "names no folder on anybody's disk" do
      # @lat: [[litestream-restore#Verify the restore path by hand]]
      allowed = %r{\A/(usr/local/sbin|etc/(default|systemd)|usr/bin/env|dev/null|etc/litestream|etc/litestream\.yml|standby|data|var/run)(/|\z)}
      paths = standby_script.scan(%r{(?<![\w$"'/])/(?:[\w.-]+/)+[\w.-]+}).uniq #: Array[String]

      offenders = paths.reject { |path| path.match?(allowed) }

      expect(offenders).to eq([]),
        "these describe somebody's own machine and must come from the settings " \
        "file instead: #{offenders.inspect}"
    end

    it "stops and names what is missing rather than guessing" do
      expect(standby_script).to include("need SWAY_STANDBY_DIR SWAY_STANDBY_MOUNT SWAY_REPLICA_URL SWAY_S3_CREDENTIALS_FILE")
    end

    it "accepts environment overrides for ordinary settings" do
      expect(standby_script).to include('[[ -z "${!name:-}" ]] && export "$name=${line#*=}"')
    end
  end

  describe "handing the values to the timer" do
    it "writes them into the file the timer reads" do
      # The timer runs with an empty environment. Without this the installed job
      # knows nothing, and the first anyone hears of it is a fetch that never
      # happened.
      %w[SWAY_STANDBY_DIR SWAY_STANDBY_MOUNT SWAY_REPLICA_URL SWAY_S3_CREDENTIALS_FILE SWAY_S3_CA_FILE SWAY_S3_ENDPOINT SWAY_LITESTREAM_TARGET_ID SWAY_STANDBY_USER].each do |name|
        expect(standby_script).to match(/^#{name}=\$\{[A-Z0-9_]+\}$/),
          "install must write #{name} into /etc/default/sway-standby-restore"
      end
    end

    it "points the unit at that file" do
      expect(standby_script).to include("EnvironmentFile=${DEFAULTS_FILE}")
    end

    it "does not overwrite a settings file somebody has already edited" do
      expect(standby_script.index("refusing to replace")).to be < standby_script.index("install -m 0755")
    end
  end

  describe "the safety properties that make a failed fetch harmless" do
    it "fetches into a scratch name, never straight over the copy it already has" do
      expect(standby_script).to match(/restore -config .* -integrity-check full -o "\/standby\/\$\(basename "\$SCRATCH"\)"/),
        "the fetch must write to the scratch path. Writing straight to the real path means a " \
        "fetch that dies halfway destroys the good copy it was meant to replace."
    end

    it "puts the new copy in place only after the checks have run" do
      integrity_at = standby_script.index("PRAGMA integrity_check")
      promote_at = standby_script.index('mv -f "$SCRATCH" "$LIVE"')

      expect(integrity_at).to be_present
      expect(promote_at).to be_present
      expect(integrity_at).to be < promote_at
    end

    it "refuses to run when the removable disk is missing" do
      # @lat: [[standby-restore#Why the fetch refuses to run without its disk]]
      expect(standby_script).to include("mountpoint -q \"$STANDBY_MOUNT\"")
      expect(standby_script).to include("RequiresMountsFor=${STANDBY_MOUNT}")
    end

    it "hands the fetched file to the account that runs it, not to root" do
      # A root-owned companion file beside a database locks its own owner out
      # afterwards, which is a trap already paid for when the standby moved to new hardware.
      expect(standby_script).to include('--user "$(id -u):$(id -g)"')
    end

    it "records how long the fetch took, because that is the real recovery time" do
      expect(standby_script).to include("\"restore_seconds\":")
    end
  end

  def standby_fixture(tmp, action, overrides = {})
    tmp = File.realpath(tmp)
    bin = File.join(tmp, "bin")
    FileUtils.mkdir_p(bin)
    script = standby_script.sub('DEFAULTS_FILE="/etc/default/${SERVICE_NAME}"', "DEFAULTS_FILE=#{tmp}/defaults")
    File.write(File.join(tmp, "restore.sh"), script)
    File.write(File.join(tmp, "defaults"), "SWAY_GCS_KEY=obsolete\n") if action == "drill"
    File.write(File.join(bin, "findmnt"), <<~SH)
      #!/bin/sh
      case "$3" in
        TARGET) echo "${TEST_TARGET:-$SWAY_STANDBY_MOUNT}" ;;
        FSROOT) echo / ;;
        *) exit 1 ;;
      esac
    SH
    %w[flock mountpoint].each { |tool| File.write(File.join(bin, tool), "#!/bin/sh\nexit 0\n") }
    %w[sudo systemctl].each { |tool| File.write(File.join(bin, tool), "#!/bin/sh\nexit 1\n") }
    File.write(File.join(bin, "docker"), <<~SH)
      #!/bin/bash
      set -eu
      [[ $1 == info ]] && exit 0
      [[ $DOCKER_HOST == unix:///var/run/docker.sock && "$*" == *--read-only* && "$*" == *--cap-drop=ALL* ]]
      [[ $1 == run && "$*" != *fixture-secret* ]]
      for arg in "$@"; do
        case "$arg" in
          type=bind,src=*,dst=/standby) source=${arg#type=bind,src=}; source=${source%,dst=*} ;;
          type=bind,src=*,dst=/etc/litestream.yml,readonly) config=${arg#type=bind,src=}; config=${config%,dst=*} ;;
          /standby/*) output=${arg#/standby/} ;;
        esac
      done
      grep -Fq 'force-path-style: true' "$config"
      grep -Fq '${AWS_SECRET_ACCESS_KEY}' "$config"
      grep -Fq 'https://100.70.1.2:9000' "$config"
      grep -Fq 'litestream/fixture' "$config"
      [[ "$*" == *--pull=never* && "$*" == *--env-file* && "$*" == *SSL_CERT_FILE=* ]]
      [[ "$*" == *'-integrity-check full'* && "$*" == *'/data/production.sqlite3' ]]
      cp "$FIXTURE" "$source/$output"
    SH
    File.write(File.join(bin, "timeout"), <<~SH)
      #!/bin/sh
      shift 3
      exec "$@"
    SH
    File.write(File.join(bin, "mv"), <<~SH)
      #!/bin/sh
      case "$2" in
        */status.json) [ -z "$FAIL_STATUS" ] || exit 1 ;;
      esac
      exec /bin/mv "$@"
    SH
    FileUtils.chmod(0o700, Dir.glob("#{bin}/*"))
    File.write(File.join(bin, "stat"), <<~SH)
      #!/bin/sh
      if [ "$2" = %d ] && [ "$3" = / ]; then echo "${TEST_BOOT:--1}"; exit 0; fi
      if [ "$(uname -s)" = Linux ]; then exec /usr/bin/stat "$@"; fi
      case "$2" in
        %u) f=%u ;; %g) f=%g ;; %a) f=%Lp ;; %h) f=%l ;; %s) f=%z ;; %d) f=%d ;; *) exit 1 ;;
      esac
      exec /usr/bin/stat -f "$f" "$3"
    SH
    File.chmod(0o700, File.join(bin, "stat"))
    Dir.children(bin).each { |name| expect(File.executable?(File.join(bin, name))).to be(true), name }
    key = File.join(tmp, "reader")
    File.write(key, "AWS_ACCESS_KEY_ID=fixture-id\nAWS_SECRET_ACCESS_KEY=fixture-secret\n", perm: 0o600)
    ca = File.join(tmp, "ca")
    File.write(ca, "synthetic trust anchor", perm: 0o600)
    env = {
      "PATH" => "#{bin}:/usr/bin:/bin:/sbin",
      "SWAY_STANDBY_USER" => `id -un`.strip,
      "SWAY_STANDBY_DIR" => File.join(tmp, "scheduled"),
      "SWAY_DRILL_PARENT" => File.join(tmp, "drills"),
      "SWAY_STANDBY_MOUNT" => tmp,
      "SWAY_REPLICA_URL" => "s3://example-bucket/litestream/fixture",
      "SWAY_S3_ENDPOINT" => "https://100.70.1.2:9000",
      "SWAY_LITESTREAM_TARGET_ID" => Digest::SHA256.hexdigest(["https://100.70.1.2:9000", "example-bucket", "litestream/fixture"].join("\n")),
      "SWAY_S3_CA_FILE" => ca,
      "SWAY_S3_CREDENTIALS_FILE" => key,
      "FIXTURE" => File.join(tmp, "input")
    }
    Open3.capture3(env.merge(overrides), "bash", File.join(tmp, "restore.sh"), action, unsetenv_others: true)
  end

  it "rejects missing or mismatched writer targets before creating a drill" do
    Dir.mktmpdir("standby-restore", "/var/tmp") do |tmp|
      dir = File.join(tmp, "drills")
      Dir.mkdir(dir, 0o700)
      [{"SWAY_LITESTREAM_TARGET_ID" => ""},
        {"SWAY_S3_ENDPOINT" => "https://100.70.1.3:9000"},
        {"SWAY_REPLICA_URL" => "s3://other-bucket/litestream/fixture"},
        {"SWAY_REPLICA_URL" => "s3://example-bucket/litestream/other"}].each do |values|
        _, stderr, result = standby_fixture(tmp, "drill", values)
        expect(result.success?).to be(false)
        expect(stderr).to include("SWAY_LITESTREAM_TARGET_ID")
        expect(Dir.children(dir)).to be_empty
      end
    end
  end

  it "keeps the installed writer target when the environment changes" do
    Dir.mktmpdir("standby-restore", "/var/tmp") do |tmp|
      File.write(File.join(tmp, "defaults"), "SWAY_LITESTREAM_TARGET_ID=#{Digest::SHA256.hexdigest("different")}\n")
      _, stderr, result = standby_fixture(tmp, "check")
      expect(result.success?).to be(false)
      expect(stderr).to include("replica does not match")
    end
  end

  it "binds only a protected S3 reader and a pinned image" do
    expect(standby_script).to include('--env-file "$S3_CREDENTIALS_FILE"', "--pull=never", "@sha256:", "SSL_CERT_FILE=")
    expect(standby_script).not_to match(/GCS_KEY|gcs-key|GOOGLE_APPLICATION_CREDENTIALS/)
  end

  it "creates distinct checked drills without reading installed defaults or replacing scheduled data" do
    Dir.mktmpdir("standby-restore", "/var/tmp") do |tmp|
      parent = File.join(tmp, "drills")
      Dir.mkdir(parent, 0o700)
      SQLite3::Database.new(File.join(tmp, "input")) do |db|
        %w[users user_votes bills].each { |name| db.execute_batch("CREATE TABLE #{name}(id INTEGER); INSERT INTO #{name} VALUES (7);") }
      end
      2.times do
        stdout, stderr, result = standby_fixture(tmp, "drill")
        expect(result.success?).to be(true), stderr
        expect(stdout + stderr).not_to include("fixture-secret")
      end
      expect(Dir.children(parent).size).to eq(2)
      Dir.children(parent).each do |name|
        path = File.join(parent, name)
        db = File.join(path, "production.sqlite3")
        status = JSON.parse(File.read(File.join(path, "status.json")))
        expect(status.fetch("sha256")).to eq(Digest::SHA256.file(db).hexdigest)
        expect(status.fetch("bytes")).to eq(File.size(db))
        expect(status.fetch("counts").values).to eq([1, 1, 1])
        expect(status.fetch("restore_seconds")).to be >= 0
      end
      expect(File.exist?(File.join(tmp, "scheduled"))).to be(false)
    end
  end

  it "promotes a checked WAL database and refuses stale status evidence" do
    Dir.mktmpdir("standby-restore", "/var/tmp") do |tmp|
      dir = File.join(tmp, "scheduled")
      Dir.mkdir(dir, 0o700)
      SQLite3::Database.new(File.join(tmp, "input")) do |db|
        db.execute("PRAGMA journal_mode=WAL")
        %w[users user_votes bills].each { |name| db.execute_batch("CREATE TABLE #{name}(id INTEGER); INSERT INTO #{name} VALUES (7);") }
      end
      live = File.join(dir, "production.sqlite3")
      File.write(live, "prior")
      _, stderr, result = standby_fixture(tmp, "run", "FAIL_STATUS" => "1")
      expect(result.success?).to be(false)
      expect(stderr).to include("status publication failed")
      expect(File.read(live)).to eq("prior")
      _, stderr, result = standby_fixture(tmp, "run")
      expect(result.success?).to be(true), stderr
      _, _, result = standby_fixture(tmp, "status")
      expect(result.success?).to be(true)
      File.write(File.join(dir, "production.sqlite3"), "changed")
      _, _, result = standby_fixture(tmp, "status")
      expect(result.success?).to be(false)
    end
  end

  it "rejects duplicate fields, extra settings, readable-by-group files and overlap" do
    Dir.mktmpdir("standby-restore", "/var/tmp") do |tmp|
      tmp = File.realpath(tmp)
      parent = File.join(tmp, "drills")
      Dir.mkdir(parent, 0o700)
      file = File.join(tmp, "alternate")
      fields = "AWS_ACCESS_KEY_ID=fixture\nAWS_SECRET_ACCESS_KEY=fixture\n"
      [[fields + "AWS_ACCESS_KEY_ID=duplicate", 0o600], [fields + "OTHER=extra", 0o600], [fields, 0o640]].each do |content, mode|
        File.write(file, content)
        # @type var mode: Integer
        File.chmod(mode, file)
        _, _, result = standby_fixture(tmp, "drill", "SWAY_S3_CREDENTIALS_FILE" => file)
        expect(result.success?).to be(false)
      end
      _, _, result = standby_fixture(tmp, "drill", "SWAY_STANDBY_DIR" => parent)
      expect(result.success?).to be(false)
      expect(Dir.children(parent)).to be_empty
    end
  end

  it "preserves previous data when the restored SQLite file is corrupt or incomplete" do
    Dir.mktmpdir("standby-restore", "/var/tmp") do |tmp|
      dir = File.join(tmp, "scheduled")
      Dir.mkdir(dir, 0o700)
      live = File.join(dir, "production.sqlite3")
      File.write(live, "prior")
      source = File.join(tmp, "input")
      SQLite3::Database.new(source) { |db| db.execute("CREATE TABLE users(id INTEGER)") }
      2.times do
        _, _, result = standby_fixture(tmp, "run")
        expect(result.success?).to be(false)
        expect(File.read(live)).to eq("prior")
        File.write(source, "corrupt")
      end
    end
  end

  it "refuses unsafe targets and credentials before touching the drill directory" do
    Dir.mktmpdir("standby-restore", "/var/tmp") do |tmp|
      dir = File.join(tmp, "drills")
      Dir.mkdir(dir, 0o700)
      File.symlink("reader", File.join(tmp, "linked"))
      [{"TEST_TARGET" => "/unexpected/nested"},
        {"TEST_BOOT" => File.stat(tmp).dev.to_s},
        {"SWAY_S3_ENDPOINT" => "http://100.70.1.2:9000"},
        {"SWAY_S3_ENDPOINT" => "https://100.063.1.2:9000"},
        {"SWAY_S3_ENDPOINT" => "https://100.128.1.2:9000"},
        {"SWAY_REPLICA_URL" => "s3://example-bucket/litestream/../other"},
        {"SWAY_REPLICA_URL" => "s3://example-bucket/litestream/fixture?key=value"},
        {"SWAY_S3_CREDENTIALS_FILE" => File.realpath(tmp) + "/linked"}].each do |values|
        _, _, result = standby_fixture(tmp, "drill", values)
        expect(result.success?).to be(false)
        expect(Dir.children(dir)).to be_empty
      end
    end
  end

  describe "check, run for real" do
    # Runs `check` with a throwaway settings set and returns its stdout.
    # @lat: [[standby-restore#What check has to try, and for whom]]
    def standby_check_output(standby_dir, tmp, run_user)
      stdout, _stderr, status = standby_fixture(tmp, "check", "SWAY_STANDBY_USER" => run_user, "SWAY_STANDBY_DIR" => standby_dir.sub(tmp, File.realpath(tmp)))

      expect(status.exitstatus).to eq(0)
      stdout
    end

    it "reports NO when nothing can be created where the copy would go" do
      Dir.mktmpdir("standby-check", "/var/tmp") do |tmp|
        File.write(File.join(tmp, "key.json"), "")
        # A plain file, so the folder beneath it cannot be written to by any
        # account, root included.
        File.write(File.join(tmp, "blocked"), "")

        output = standby_check_output(File.join(tmp, "blocked", "sway"), tmp, `id -un`.strip)

        expect(output).to include("can write there:  NO")
      end
    end

    it "reports NO when the folder exists and the run account may not create in it" do
      skip "root can create a file in any folder" if Process.uid.zero?

      Dir.mktmpdir("standby-check", "/var/tmp") do |tmp|
        File.write(File.join(tmp, "key.json"), "")
        standby_dir = File.join(tmp, "standby")
        FileUtils.mkdir_p(standby_dir)
        File.chmod(0o500, standby_dir)

        output = standby_check_output(standby_dir, tmp, `id -un`.strip)

        expect(output).to include("can write there:  NO")
      end
    end

    it "reports yes on a folder it can write, and leaves nothing behind" do
      Dir.mktmpdir("standby-check", "/var/tmp") do |tmp|
        File.write(File.join(tmp, "key.json"), "")
        standby_dir = File.join(tmp, "standby")
        FileUtils.mkdir_p(standby_dir)

        output = standby_check_output(standby_dir, tmp, `id -un`.strip)

        expect(output).to include("can write there:  yes")
        expect(Dir.children(standby_dir)).to eq([])
      end
    end

    it "says which account it is reporting on when that is not the caller" do
      Dir.mktmpdir("standby-check", "/var/tmp") do |tmp|
        File.write(File.join(tmp, "key.json"), "")
        standby_dir = File.join(tmp, "standby")
        FileUtils.mkdir_p(standby_dir)

        output = standby_check_output(standby_dir, tmp, "sway-standby-account-that-does-not-exist")

        expect(output).to include("runs as:          sway-standby-account-that-does-not-exist")
        expect(output).to include("Every line below reports on sway-standby-account-that-does-not-exist")
        expect(output).to include("can write there:  unknown")
      end
    end
  end

  describe "the install command it tells people to run" do
    it "names the values inline rather than relying on sudo carrying them" do
      expect(standby_script).not_to include("sudo -E"),
        "sudo -E drops every value unless sudoers allows it, and the documented " \
        "invocation was the one that fails"
      expect(standby_script).to include("SWAY_STANDBY_DIR=... SWAY_STANDBY_MOUNT=...")
    end

    it "gives sudo the full path, which root can read even where the caller cannot" do
      expect(standby_script).to include("sudo $(this_file) install")
    end
  end

  it "does not pin the row counts it checks, which would rot within a week" do
    # It must reject an empty copy and warn on a fall, without asserting today's
    # figures. 18 users and 218 bills were true at the cutover and will not be
    # true next month.
    counted = standby_script[/^COUNTED_TABLES=\(([^)]+)\)/, 1].to_s.split
    expect(counted).to match_array(%w[users user_votes bills])
    expect(standby_script).not_to match(/-(eq|ne) (18|26|27|218)\b/)
  end
end
