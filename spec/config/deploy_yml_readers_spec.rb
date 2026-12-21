# frozen_string_literal: true

require "rails_helper"

# @lat: [[deploy-yml-erb-then-yaml-reading#Why it needs checking]]
RSpec.describe "readers of config/deploy.yml" do
  around { |example| with_env("SWAY_LITESTREAM_BACKEND" => "gs") { example.run } }

  # Runs the real script rather than repeating its parsing here — a copy of the
  # logic would have passed happily while the script itself was broken.
  it "resolves the Litestream credential's destination to a real machine" do
    stdout, stderr, status = Sway::Subprocess.capture3(
      Rails.root.join("scripts", "provision-litestream-key.sh").to_s,
      "--print-target",
      timeout_seconds: 30
    )

    expect(status.exitstatus).to eq(0), "script failed: #{stderr}"
    # An account, a machine, and an absolute path. Deliberately not an IPv4
    # pattern: the machine is named in deploy/config/sway.env now, and may
    # legitimately be a name rather than an address.
    expect(stdout.strip).to match(%r{\A[\w.-]+@[\w.-]+:/\S+\z}),
      "Expected an address the credential can actually be sent to, got " \
      "#{stdout.strip.inspect}. A value still carrying <%= %> means the script " \
      "read config/deploy.yml as plain YAML instead of rendering it first."
    expect(stdout.strip).not_to include("<%"),
      "the value still carries an unrendered ERB tag: #{stdout.strip.inspect}"
  end

  # @lat: [[litestream-credential#Why the destination is read out of the deploy configuration]]
  it "sends the credential to whichever machine SWAY_HOST names" do
    # A machine nobody owns. The point is that the variable WINS over whatever
    # deploy/config/sway.env says, so the value here must be one no file could
    # supply. ".invalid" can never resolve, so a mistake cannot reach anything.
    override_host = "override-target.invalid"
    keyfile_path = SwayDeployConfig.fetch("SWAY_KEYFILE_PATH")

    stdout, stderr, status = Sway::Subprocess.capture3(
      "/usr/bin/env",
      "SWAY_HOST=#{override_host}",
      Rails.root.join("scripts", "provision-litestream-key.sh").to_s,
      "--print-target",
      timeout_seconds: 30
    )

    expect(status.exitstatus).to eq(0), "script failed: #{stderr}"
    expect(stdout.strip).to end_with("@#{override_host}:#{keyfile_path}")
  end

  it "grants only the writer UID read access and preserves the old key when the grant fails" do
    Dir.mktmpdir("litestream-key", Rails.root.join("tmp").tap(&:mkpath)) do |dir|
      key = File.join(dir, "gcs-key.json")
      grant = File.join(dir, "grant")
      File.write(File.join(dir, "ssh"), <<~SH)
        #!/bin/bash
        exec sh -c "${!#}"
      SH
      File.write(File.join(dir, "setfacl"), <<~SH)
        #!/bin/sh
        echo "$1 $2" > "$GRANT"
        test -s "$3" && test "$DENY" != 1
      SH
      File.chmod(0o700, File.join(dir, "ssh"), File.join(dir, "setfacl"))
      credential = {type: "service_account", project_id: "test", private_key: "sample", client_email: "test@example.invalid"}.to_json
      command = [
        "/usr/bin/env", "PATH=#{dir}:#{ENV.fetch("PATH")}", "SWAY_SECRETS_ADAPTER=env", "GRANT=#{grant}",
        "SWAY_HOST=test.invalid", "SWAY_KEYFILE_PATH=#{key}",
        "LITESTREAM_GCS_SERVICE_ACCOUNT_JSON=#{credential}", "LITESTREAM_GCS_READER_JSON=#{credential}"
      ]
      script = Rails.root.join("scripts", "provision-litestream-key.sh").to_s
      File.write(key, "previous")
      expect(Sway::Subprocess.capture3(*command, "DENY=1", script).last.exitstatus).not_to eq(0)
      expect(File.read(key)).to eq("previous")
      _, error, status = Sway::Subprocess.capture3(*command, script)
      expect(status.exitstatus).to eq(0), error
      expect(File.read(grant).strip).to eq("-m u:100:r--")
      expect(File.read(key)).to eq(credential)
      File.delete(grant)
      expect(Sway::Subprocess.capture3(*command, script, "--reader", "standby.invalid").last.exitstatus).to eq(0)
      expect(File.exist?(grant)).to be(false)
      expect(File.stat(key).mode & 0o777).to eq(0o600)
    end
  end

  # The examples above pin the ONE reader that exists today. This one notices a
  # second one being added, because the next person to read this file will copy
  # the shape that is already there — and the broken shape is the shorter one.
  it "has no reader anywhere that skips the ERB step" do
    readers = Dir.chdir(Rails.root) do
      Dir.glob("{scripts,lib,bin,app,config}/**/*").select do |path|
        next false unless File.file?(path)
        next false if path == "config/deploy.yml"

        body = File.read(path)
        body.include?("deploy.yml") && body.match?(/YAML\.(load|safe_load|parse)/)
      end
    end

    offenders = readers.reject { |path| Rails.root.join(path).read.include?("ERB") }

    expect(offenders).to eq([]), <<~MESSAGE
      These read config/deploy.yml as plain YAML:

      #{offenders.join("\n")}

      Read it the way Kamal does — ERB first, then YAML:

          YAML.load(ERB.new(File.read("config/deploy.yml")).result, aliases: true)

      Reading it raw returns the unrendered text of anything not in quotes, which
      means an address like "<%= sway_host %>" comes back looking like an answer.
    MESSAGE
  end
end
