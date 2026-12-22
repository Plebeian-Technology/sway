# frozen_string_literal: true

require "rails_helper"
require "open3"
require "openssl"
require "etc"
require "tmpdir"

RSpec.describe "scripts/standby-rustfs.sh" do
  let(:rustfs_script) { Rails.root.join("scripts", "standby-rustfs.sh") }

  let(:rustfs_uuid) { "11111111-2222-3333-4444-555555555555" }

  def stub_command(name, body)
    path = File.join(@root, name)
    File.write(path, "#!/bin/bash\n#{body}\n").tap do
      File.chmod(0o755, path)
      expect(File.executable?(path)).to be(true), path
    end
  end

  around do |example|
    Dir.mktmpdir("rustfs", "/var/tmp") do |dir|
      @root = File.realpath(dir)
      Dir.mkdir("#{@root}/objects")
      File.write("#{@root}/keys", "RUSTFS_ACCESS_KEY=testadmin\nRUSTFS_SECRET_KEY=exampleonlysecret123\n", perm: 0o600)
      File.write("#{@root}/device", "")
      File.symlink("#{@root}/device", "#{@root}/#{rustfs_uuid}")
      File.write("#{@root}/script", rustfs_script.read
        .sub("defaults=/etc/default/$service", "defaults=#{@root}/defaults")
        .sub("installed=/usr/local/sbin/$service", "installed=#{@root}/installed")
        .sub("unit_file=/etc/systemd/system/$service.service", "unit_file=#{@root}/unit")
        .gsub("/dev/disk/by-uuid/", "#{@root}/"))
      expect(File.read("#{@root}/script")).to include("defaults=#{@root}/defaults", "installed=#{@root}/installed", "unit_file=#{@root}/unit")
      stub_command("mountpoint", 'exit "${MISSING:-0}"')
      stub_command("findmnt", <<~SH)
        case "$*" in
          *SOURCE*) echo "/dev/sdz ${FS-ext4} ${UUID-$SWAY_STANDBY_UUID} /" ;;
          *-T*) echo "${TARGET-$SWAY_STANDBY_MOUNT}" ;;
          *) echo "$SWAY_STANDBY_MOUNT"; if [[ -n ${NESTED:-} ]]; then echo "$SWAY_RUSTFS_DATA_DIR/sub"; fi ;;
        esac
      SH
      stub_command("lsblk", 'echo "${TRAN-usb}"')
      stub_command("ip", '[[ "$*" == *"dev tailscale0"* ]] && echo "1: tailscale0 inet ${IP-100.80.1.2}/32"')
      stub_command("docker", <<~SH)
        [[ "$1 $2" == "--host unix:///var/run/docker.sock" ]] || exit 1
        case "$3" in
          info) exit 0 ;;
          image|version) echo "${ARCH-linux/arm64}" ;;
          ps) echo "${CONTAINER-}" ;;
          *) exit 1 ;;
        esac
      SH
      stub_command("stat", <<~SH)
        case "$*" in
          "-c %d /") echo "${BOOT:-boot}" ;;
          *"%F /dev/sdz") echo "${TYPE-block special file}" ;;
          *"%u:%g:%a "*"/objects") echo "${OWNER-10001:$(id -g):770}" ;;
          *) exec /usr/bin/stat "$@" ;;
        esac
      SH
      stub_command("realpath", <<~SH)
        value=$(/usr/bin/realpath "$@") || exit 1
        if [[ "$value" == "$SWAY_STANDBY_MOUNT/device" ]]; then echo /dev/sdz; else echo "$value"; fi
      SH
      stub_command("mktemp", 'if [[ $1 == .rustfs-* ]]; then echo probe >> "$TRACE"; fi; exec /usr/bin/mktemp "$@"')
      stub_command("systemctl", <<~SH)
        case "$*" in
          *LoadState*) echo "${LOAD-not-found}" ;;
          *DropInPaths*) echo "${DROPIN-}" ;;
          *ActiveState*) echo inactive ;;
          *UnitFileState*) echo disabled ;;
          daemon-reload) echo reload >> "$TRACE" ;;
          *) echo unsafe >> "$TRACE"; exit 1 ;;
        esac
      SH
      example.run
    end
  end

  it "is executable and contains no site configuration" do
    expect(rustfs_script.executable?).to be(true)
    expect(rustfs_script.read).not_to match(%r{\b\d{1,3}(\.\d{1,3}){3}\b|\.local\b|(?:gs|s3)://})
    paths = rustfs_script.read.scan(%r{(?<![\w$"'/])/(?:[\w.-]+/)+[\w.-]+}).uniq #: Array[String]
    expect(paths.reject { |path| path.match?(%r{\A/(usr/local/sbin|etc/(default|systemd)|usr/bin/env|dev/null|dev/disk/by-uuid|var/run/docker.sock|data)(/|\z)}) }).to be_empty
  end

  def rustfs_run(action = "check", overrides = {})
    env = {"PATH" => "#{@root}:#{ENV.fetch("PATH")}", "SWAY_STANDBY_UUID" => rustfs_uuid, "TRACE" => "#{@root}/trace",
           "SWAY_STANDBY_USER" => `id -un`.strip, "SWAY_STANDBY_MOUNT" => @root,
           "SWAY_RUSTFS_DATA_DIR" => "#{@root}/objects", "SWAY_RUSTFS_BIND_ADDR" => "100.80.1.2",
           "SWAY_RUSTFS_CREDENTIALS_FILE" => "#{@root}/keys"}
    Open3.capture2e(env.merge(overrides), "bash", "-c", 'umask 077; exec bash "$@"', "bash", "#{@root}/script", *action.split)
  end

  it "probes as the configured user and cleans up" do
    output, status = rustfs_run
    expect(status.success?).to be(true), output
    ["disk mounted", "credentials readable", "docker usable", "can write there"].each do |label|
      expect(output).to include("#{label}: yes")
    end
    expect(File.read("#{@root}/trace")).to eq("probe\n")
    expect(Dir.children("#{@root}/objects")).to be_empty
  end

  it "never probes an absent disk, escaped directory or symlink" do
    File.symlink("/", "#{@root}/escape")
    [{"MISSING" => "1"}, {"SWAY_RUSTFS_DATA_DIR" => "/"}, {"SWAY_RUSTFS_DATA_DIR" => "#{@root}/escape"}].each do |env|
      expect(rustfs_run("check", env).last.success?).to be(false)
    end
    expect(File.exist?("#{@root}/trace")).to be(false)
  end

  it "refuses a mount on the boot filesystem" do
    output, status = rustfs_run("check", {"BOOT" => File.stat(@root).dev.to_s})
    expect(status.success?).to be(false)
    expect(output).to include("disk mounted: NO")
    expect(File.exist?("#{@root}/trace")).to be(false)
  end

  it "reads defaults without executing them and prefers explicit settings" do
    File.write("#{@root}/defaults", "SWAY_RUSTFS_PORT=9010\nSWAY_RUSTFS_BIND_ADDR=0.0.0.0\ntouch #{@root}/unsafe\n")
    expect(rustfs_run("unit").first).to include("-p 100.80.1.2:9010:9000")
    expect(rustfs_run("unit", {"SWAY_RUSTFS_PORT" => "9020"}).first).to include("-p 100.80.1.2:9020:9000")
    expect(File.exist?("#{@root}/unsafe")).to be(false)
  end

  it "reports a failed write" do
    File.write("#{@root}/mktemp", "#!/bin/bash\nexit 1\n")
    output, status = rustfs_run
    expect(status.success?).to be(false)
    expect(output).to include("can write there: NO")
  end

  it "rejects insecure or extraneous credentials without printing them" do
    File.chmod(0o644, "#{@root}/keys")
    expect(rustfs_run.first).to include("credentials readable: NO")
    File.chmod(0o600, "#{@root}/keys")
    File.open("#{@root}/keys", "a") { |f| f.puts "RUSTFS_CONSOLE_ENABLE=true" }
    output, status = rustfs_run
    expect(status.success?).to be(false)
    expect(output).not_to include("exampleonly")
  end

  it "refuses administrator files with another link" do
    File.link("#{@root}/keys", "#{@root}/second")
    expect(rustfs_run.last.success?).to be(false)
    File.unlink("#{@root}/second")
    File.symlink("#{@root}/keys", "#{@root}/alias")
    expect(rustfs_run("check", {"SWAY_RUSTFS_CREDENTIALS_FILE" => "#{@root}/alias"}).last.success?).to be(false)
    expect(File.exist?("#{@root}/trace")).to be(false)
  end

  it "requires all settings and a private IPv4 listener" do
    %w[SWAY_STANDBY_UUID SWAY_STANDBY_MOUNT SWAY_RUSTFS_DATA_DIR SWAY_RUSTFS_BIND_ADDR SWAY_RUSTFS_CREDENTIALS_FILE].each do |key|
      expect(rustfs_run("unit", {key => ""}).last.success?).to be(false)
    end
    %w[10.0.0.1 0.0.0.0 8.8.8.8 100.128.1.1 10.1.2.256 ::].each do |address|
      expect(rustfs_run("unit", {"SWAY_RUSTFS_BIND_ADDR" => address}).last.success?).to be(false)
    end
  end

  it "guards every start and publishes only the private API" do
    unit, status = rustfs_run("unit", {"SWAY_STANDBY_USER" => "kamal"})
    expect(status.success?).to be(true), unit
    expect(unit).to include("RequiresMountsFor=#{@root}", "EnvironmentFile=#{@root}/defaults",
      "User=kamal", "ExecStartPre=#{@root}/installed check startup",
      "--env-file #{@root}/keys", "--mount type=bind,src=#{@root}/objects,dst=/data", "--pull=never",
      "Requires=docker.service tailscaled.service", "docker --host unix:///var/run/docker.sock run", "-p 100.80.1.2:9000:9000",
      "RUSTFS_CONSOLE_ENABLE=false", "rustfs/rustfs:1.1.0@sha256:")
    expect(unit).not_to match(/exampleonly|9001|0\.0\.0\.0/)
  end

  def fixture_certificate(key, ca, issuer_key, address)
    cert = OpenSSL::X509::Certificate.new
    cert.version = 2
    cert.serial = ca ? 2 : 1
    cert.subject = OpenSSL::X509::Name.parse(ca ? "/CN=Fixture server" : "/CN=Fixture CA")
    cert.issuer = ca ? ca.subject : cert.subject
    now = Time.now.utc
    cert.not_before = now - 60
    cert.not_after = now + 3600
    cert.public_key = key.public_key
    extensions = OpenSSL::X509::ExtensionFactory.new(ca || cert, cert)
    cert.add_extension(extensions.create_extension("basicConstraints", ca ? "CA:FALSE" : "CA:TRUE", true))
    if ca
      cert.add_extension(extensions.create_extension("subjectAltName", "IP:#{address}"))
      cert.add_extension(extensions.create_extension("extendedKeyUsage", "serverAuth"))
    else
      cert.add_extension(extensions.create_extension("keyUsage", "keyCertSign", true))
    end
    cert.sign(issuer_key, "SHA256")
    cert
  end

  context "with an explicit TLS route" do
    let(:rustfs_config_dir) { "#{@root}/service" }
    let(:rustfs_tls_dir) { "#{rustfs_config_dir}/candidate/certificates" }
    let(:rustfs_tls_options) do
      {"SWAY_RUSTFS_TLS_DIR" => rustfs_tls_dir, "SWAY_RUSTFS_TLS_CA_FILE" => rustfs_issuer_path,
       "SWAY_RUSTFS_CREDENTIALS_FILE" => "#{rustfs_config_dir}/keys"}
    end
    let(:rustfs_certificate_path) { "#{rustfs_tls_dir}/rustfs_cert.pem" }
    let(:rustfs_key_path) { "#{rustfs_tls_dir}/rustfs_key.pem" }
    let(:rustfs_issuer_path) { "#{rustfs_config_dir}/candidate/issuer.pem" }
    let(:rustfs_issuer_key) { OpenSSL::PKey::RSA.new(2048) }
    let(:rustfs_issuer) { fixture_certificate(rustfs_issuer_key, nil, rustfs_issuer_key, nil) }
    let(:rustfs_leaf_key) { OpenSSL::PKey::RSA.new(2048) }

    before do
      Dir.mkdir(rustfs_config_dir, 0o710)
      Dir.mkdir("#{rustfs_config_dir}/candidate", 0o710)
      Dir.mkdir(rustfs_tls_dir, 0o750)
      File.rename("#{@root}/keys", "#{rustfs_config_dir}/keys")
      File.write(rustfs_issuer_path, rustfs_issuer.to_pem, perm: 0o640)
      File.write(rustfs_certificate_path, fixture_certificate(rustfs_leaf_key, rustfs_issuer, rustfs_issuer_key, "100.80.1.2").to_pem, perm: 0o440)
      File.write(rustfs_key_path, rustfs_leaf_key.to_pem, perm: 0o440)
      File.chmod(0o550, rustfs_tls_dir)
      @base_stat = File.read("#{@root}/stat").delete_prefix("#!/bin/bash\n")
      stub_command("stat", <<~SH)
        case "$*" in
          *"%u:%a "*"/service"* )
            printf '0:%s\n' "$(/usr/bin/stat -c %a "$3")" ; exit ;;
          *"%u:%a "* )
            echo "0:755" ; exit ;;
          *"%u:%g:%a "*"/certificates")
            printf '10001:%s:%s\n' "$(id -g)" "$(/usr/bin/stat -c %a "$3")" ; exit ;;
          *"%u:%g:%a:%h "*"/certificates/"*)
            printf '10001:%s:%s\n' "$(id -g)" "$(/usr/bin/stat -c '%a:%h' "$3")" ; exit ;;
          *"%u:%g:%a:%h "*"/issuer.pem")
            printf '0:%s:%s\n' "$(id -g)" "$(/usr/bin/stat -c '%a:%h' "$3")" ; exit ;;
        esac
        #{@base_stat}
      SH
      original_findmnt = File.read("#{@root}/findmnt").delete_prefix("#!/bin/bash\n")
      stub_command("findmnt", <<~SH)
        if [[ "$*" == "-rn -o TARGET" && -n "${EXTRA_MOUNT:-}" ]]; then echo "$EXTRA_MOUNT"; fi
        #{original_findmnt}
      SH
    end

    it "renders a read-only native TLS mount and persists paths without key material" do
      unit, status = rustfs_run("unit", rustfs_tls_options)
      expect(status).to be_success
      expect(unit).to include("-e RUSTFS_TLS_PATH=/certs",
        "--mount type=bind,src=#{rustfs_tls_dir},dst=/certs,readonly", "-p 100.80.1.2:9000:9000")
      expect(unit).not_to include("BEGIN PRIVATE KEY", rustfs_issuer_path)
      settings, status = rustfs_run("settings", rustfs_tls_options)
      expect(status).to be_success
      expect(settings).to end_with("SWAY_RUSTFS_TLS_DIR=#{rustfs_tls_dir}\nSWAY_RUSTFS_TLS_CA_FILE=#{rustfs_issuer_path}\n")
      expect(settings).not_to include("BEGIN", "exampleonly")
      expect(rustfs_run("unit").first).not_to include("RUSTFS_TLS_PATH", "certificates")
      expect(rustfs_run("settings").first).not_to include("SWAY_RUSTFS_TLS_")
    end

    it "validates a trusted certificate and matching key for the pinned IP before probing" do
      output, status = rustfs_run("check", rustfs_tls_options)
      expect(status).to be_success, output
      expect(output).to include("TLS material valid: yes", "can write there: yes")
      expect(File.read("#{@root}/trace")).to eq("probe\n")
    end

    it "refuses a valid certificate for another private address" do
      File.chmod(0o640, rustfs_certificate_path)
      File.write(rustfs_certificate_path, fixture_certificate(rustfs_leaf_key, rustfs_issuer, rustfs_issuer_key, "100.80.1.3").to_pem)
      File.chmod(0o440, rustfs_certificate_path)
      output, status = rustfs_run("check", rustfs_tls_options)
      expect(status).not_to be_success
      expect(output).to include("TLS material valid: NO")
      expect(File.exist?("#{@root}/trace")).to be(false)
    end

    it "refuses an untrusted issuer and a mismatched leaf key" do
      stranger = OpenSSL::PKey::RSA.new(2048)
      File.write(rustfs_issuer_path, fixture_certificate(stranger, nil, stranger, nil).to_pem)
      expect(rustfs_run("check", rustfs_tls_options).last).not_to be_success
      File.write(rustfs_issuer_path, rustfs_issuer.to_pem)
      File.chmod(0o640, rustfs_key_path)
      File.write(rustfs_key_path, stranger.to_pem)
      File.chmod(0o440, rustfs_key_path)
      expect(rustfs_run("check", rustfs_tls_options).last).not_to be_success
      expect(File.exist?("#{@root}/trace")).to be(false)
    end

    it "refuses an incomplete route and TLS material that overlaps storage" do
      expect(rustfs_run("unit", rustfs_tls_options.slice("SWAY_RUSTFS_TLS_DIR")).last).not_to be_success
      expect(rustfs_run("unit", rustfs_tls_options.merge("SWAY_RUSTFS_TLS_DIR" => "")).last).not_to be_success
      expect(rustfs_run("unit", rustfs_tls_options.merge("SWAY_RUSTFS_TLS_DIR" => "#{@root}/objects/tls")).last).not_to be_success
      expect(rustfs_run("unit", rustfs_tls_options.merge("SWAY_RUSTFS_TLS_CA_FILE" => rustfs_key_path)).last).not_to be_success
    end

    it "refuses weak permissions, extra files and linked key material" do
      File.chmod(0o644, rustfs_key_path)
      expect(rustfs_run("check", rustfs_tls_options).last).not_to be_success
      File.chmod(0o440, rustfs_key_path)
      File.chmod(0o750, rustfs_tls_dir)
      File.write("#{rustfs_tls_dir}/additional.certificate", "")
      File.chmod(0o550, rustfs_tls_dir)
      expect(rustfs_run("check", rustfs_tls_options).last).not_to be_success
      File.chmod(0o750, rustfs_tls_dir)
      File.unlink("#{rustfs_tls_dir}/additional.certificate")
      File.chmod(0o550, rustfs_tls_dir)
      File.link(rustfs_key_path, "#{@root}/duplicate.key")
      expect(rustfs_run("check", rustfs_tls_options).last).not_to be_success
      expect(File.exist?("#{@root}/trace")).to be(false)
    end

    it "refuses an unexpected mount or a writable parent before probing" do
      [rustfs_config_dir, rustfs_tls_dir, rustfs_issuer_path, rustfs_key_path].each do |path|
        expect(rustfs_run("check", rustfs_tls_options.merge("EXTRA_MOUNT" => path)).last).not_to be_success
      end
      File.chmod(0o770, rustfs_config_dir)
      expect(rustfs_run("check", rustfs_tls_options).last).not_to be_success
      expect(File.exist?("#{@root}/trace")).to be(false)
    end

    it "checks the installed TLS route with the protected files readable by the run account" do
      skip "requires Linux root for real ownership changes" unless Process.uid.zero?
      @rustfs_account = Etc.getpwuid(65534)
      File.chmod(0o755, @root)
      File.chown(0, @rustfs_account.gid, rustfs_config_dir, "#{rustfs_config_dir}/candidate", rustfs_issuer_path)
      File.chown(10001, @rustfs_account.gid, rustfs_tls_dir, rustfs_certificate_path, rustfs_key_path, "#{@root}/objects")
      File.chown(@rustfs_account.uid, @rustfs_account.gid, "#{rustfs_config_dir}/keys")
      File.chmod(0o770, "#{@root}/objects")
      File.write("#{@root}/trace", "")
      File.chown(@rustfs_account.uid, @rustfs_account.gid, "#{@root}/trace")
      stub_command("sudo", <<~SH)
        while [[ "$1" != "--" ]]; do shift || exit 1; done
        shift
        exec setpriv --reuid=65534 --regid=#{@rustfs_account.gid} --clear-groups "$@"
      SH
      stub_command("stat", <<~SH)
        if [[ "$2" == "%u:%a" && "#{@root}" == "$3/"* ]]; then echo "0:755"; exit; fi
        #{@base_stat}
      SH
      settings = rustfs_tls_options.merge("SWAY_STANDBY_USER" => @rustfs_account.name, "OWNER" => "10001:#{@rustfs_account.gid}:770")
      output, status = rustfs_run("install", settings)
      expect(status).to be_success, output
      expect(startup_check.last).to be_success
      File.chmod(0o400, rustfs_key_path)
      expect(startup_check.last).not_to be_success
    end
  end

  it "does not probe an untrusted disk, nested mount, wrong interface or unsafe directory" do
    {"TRAN" => "mmc", "UUID" => "other", "TYPE" => "regular file", "FS" => "vfat",
     "TARGET" => "/", "NESTED" => "1", "IP" => "100.80.1.20", "OWNER" => "10001:12345:770",
     "ARCH" => "linux/amd64", "SWAY_RUSTFS_IMAGE" => "rustfs/rustfs:latest"}.each do |key, value|
      expect(rustfs_run("check", {key => value}).last.success?).to be(false), key
    end
    File.unlink("#{@root}/#{rustfs_uuid}")
    expect(rustfs_run.last.success?).to be(false)
    expect(File.exist?("#{@root}/trace")).to be(false)
  end

  it "rejects unsafe modes and owners before the probe" do
    ["10001:#{Process.gid}:777", "0:#{Process.gid}:770"].each do |owner|
      expect(rustfs_run("check", {"OWNER" => owner}).last.success?).to be(false)
    end
    File.chmod(0o400, "#{@root}/keys")
    expect(rustfs_run.last.success?).to be(false)
    expect(File.exist?("#{@root}/trace")).to be(false)
  end

  context "when installing as root" do
    before do
      skip "requires Linux root for real ownership changes" unless Process.uid.zero?
      @rustfs_account = Etc.getpwuid(65534)
      File.chmod(0o755, @root)
      File.chown(@rustfs_account.uid, @rustfs_account.gid, "#{@root}/keys")
      File.chown(10001, @rustfs_account.gid, "#{@root}/objects")
      File.chmod(0o770, "#{@root}/objects")
      File.write("#{@root}/trace", "")
      File.chown(@rustfs_account.uid, @rustfs_account.gid, "#{@root}/trace")
      stub_command("sudo", <<~SH)
        while [[ "$1" != "--" ]]; do shift || exit 1; done
        shift
        exec setpriv --reuid=65534 --regid="$(id -g 65534)" --clear-groups "$@"
      SH
    end

    let(:rustfs_settings) { {"SWAY_STANDBY_USER" => @rustfs_account.name, "OWNER" => "10001:#{@rustfs_account.gid}:770"} }

    it "rejects existing files, unit registrations and container names before writing" do
      %w[LOAD DROPIN CONTAINER].each do |key|
        expect(rustfs_run("install", rustfs_settings.merge(key => "present")).last.success?).to be(false)
      end
      File.symlink("#{@root}/missing", "#{@root}/defaults")
      expect(rustfs_run("install", rustfs_settings).last.success?).to be(false)
      expect(File.exist?("#{@root}/installed")).to be(false)
      expect(File.read("#{@root}/trace")).to be_empty
    end

    it "rechecks storage after probing and before publishing" do
      stub_command("mountpoint", "[[ ! -s $TRACE ]]")
      expect(rustfs_run("install", rustfs_settings).last.success?).to be(false)
      expect(File.read("#{@root}/trace")).to eq("probe\n")
      expect(File.exist?("#{@root}/installed")).to be(false)
    end

    it "leaves a readable, stopped installation and rechecks settings as the service user" do
      output, status = rustfs_run("install", rustfs_settings)
      expect(status.success?).to be(true), output
      {"defaults" => [@rustfs_account.gid, 0o640], "unit" => [0, 0o644], "installed" => [0, 0o755]}.each do |file, (gid, mode)|
        stat = File.stat("#{@root}/#{file}")
        expect([stat.uid, stat.gid, stat.mode & 0o777]).to eq([0, gid, mode])
        expect(File.read("#{@root}/#{file}")).not_to include("exampleonly")
      end
      expect(File.read("#{@root}/defaults")).to include("SWAY_STANDBY_UUID=#{rustfs_uuid}")
      expect(File.read("#{@root}/trace")).to eq("probe\nreload\n")
      expect(rustfs_run("install", rustfs_settings).last.success?).to be(false)
      expect(startup_check.last.success?).to be(true)
      expect(startup_check("TRAN" => "mmc").last.success?).to be(false)
      File.chmod(0o644, "#{@root}/defaults")
      expect(startup_check.last.success?).to be(false)
      File.chmod(0o640, "#{@root}/defaults")
      File.rename("#{@root}/unit", "#{@root}/original")
      File.symlink("#{@root}/original", "#{@root}/unit")
      expect(startup_check.last.success?).to be(false)
      File.rename("#{@root}/original", "#{@root}/unit")
      expect(startup_check.last.success?).to be(true)
      File.open("#{@root}/unit", "a") { |file| file.puts "# drift" }
      expect(startup_check.last.success?).to be(false)
      File.write("#{@root}/unit", rustfs_run("unit", rustfs_settings).first)
      expect(startup_check.last.success?).to be(true)
      File.open("#{@root}/defaults", "a") { |file| file.puts "SWAY_RUSTFS_PORT=9010" }
      expect(startup_check.last.success?).to be(false)
    end
  end

  def startup_check(overrides = {})
    env = {"PATH" => "#{@root}:#{ENV.fetch("PATH")}", "TRACE" => "#{@root}/trace"}
    Open3.capture2e(env.merge(overrides), "setpriv", "--reuid=65534", "--regid=#{@rustfs_account.gid}", "--clear-groups",
      "bash", "-c", 'umask 077; exec "$1" check startup', "bash", "#{@root}/installed", chdir: "#{@root}/objects")
  end
end
