# frozen_string_literal: true

require "rails_helper"
require "open3"
require "tmpdir"

# @lat: [[local-store-uploads#Why the iOS upload reads altool's output rather than its exit code]]
RSpec.describe "mobile/scripts/upload-ios.sh" do
  let(:script) { Rails.root.join("mobile", "scripts", "upload-ios.sh").to_s }

  def run_upload(altool_output:, altool_exit: 0)
    Dir.mktmpdir("upload-ios-spec", Rails.root.join("tmp").to_s) do |dir|
      bin = File.join(dir, "bin")
      keys = File.join(dir, "keys")
      ipa = File.join(dir, "app.ipa")
      FileUtils.mkdir_p([bin, keys])
      File.write(File.join(keys, "AuthKey_TESTKEY123.p8"), "stub-key\n")
      File.write(ipa, "stub-ipa\n")

      write_executable(File.join(bin, "unzip"), <<~SH)
        #!/bin/sh
        while [ "$#" -gt 0 ]; do
          if [ "$1" = "-d" ]; then
            dest="$2"
            break
          fi
          shift
        done
        mkdir -p "$dest/Payload/App.app"
        printf 'plist\n' > "$dest/Payload/App.app/Info.plist"
      SH

      write_executable(File.join(bin, "plutil"), <<~SH)
        #!/bin/sh
        case "$2" in
          CFBundleIdentifier) printf 'vote.sway.app' ;;
          CFBundleVersion) printf '21' ;;
          CFBundleShortVersionString) printf '1.0.0' ;;
        esac
      SH

      write_executable(File.join(bin, "ruby"), <<~SH)
        #!/bin/sh
        printf '1667044338\n'
      SH

      altool_log = File.join(dir, "altool_fixture.txt")
      File.write(altool_log, altool_output)
      write_executable(File.join(bin, "xcrun"), <<~SH)
        #!/bin/sh
        cat "#{altool_log}"
        exit #{altool_exit}
      SH

      env = {
        "PATH" => "#{bin}:#{ENV.fetch("PATH")}",
        "SWAY_SECRETS_ADAPTER" => "env",
        "SWAY_APP_STORE_CONNECT_API_KEY_ID" => "TESTKEY123",
        "SWAY_APP_STORE_CONNECT_ISSUER_ID" => "00000000-0000-0000-0000-000000000000",
        "API_PRIVATE_KEYS_DIR" => keys
      }

      Open3.capture3(env, "bash", script, ipa, chdir: Rails.root.to_s)
    end
  end

  def write_executable(path, content)
    File.write(path, content)
    File.chmod(0o755, path)
  end

  it "fails when altool emits timestamped ERROR lines even if it exits 0" do
    output = <<~LOG
      Running altool at path '/Applications/Xcode.app/Contents/SharedFrameworks/ContentDelivery.framework/Resources/altool'...
      2026-12-02 19:27:19.957 ERROR: [ContentDelivery.Uploader.7BE52B8940] Download task 15 failed with error: The Internet connection appears to be offline. (-1009)
    LOG

    _stdout, stderr, status = run_upload(altool_output: output, altool_exit: 0)

    expect(status).not_to be_success
    expect(stderr).to include("altool reported an error above")
  end

  it "fails when altool exits non-zero even without an ERROR line" do
    _stdout, stderr, status = run_upload(altool_output: "transport interrupted\n", altool_exit: 31)

    expect(status).not_to be_success
    expect(stderr).to include("altool exited with status 31")
  end

  it "fails when altool prints UPLOAD FAILED or Failed to upload package." do
    output = <<~LOG
      UPLOAD FAILED with 2 errors, 2 warnings
      Failed to upload package.
    LOG

    _stdout, stderr, status = run_upload(altool_output: output, altool_exit: 0)

    expect(status).not_to be_success
    expect(stderr).to include("altool reported an error above")
  end

  it "fails when altool outputs product-errors JSON" do
    output = %({"product-errors":[{"message":"Unable to upload"}]}\n)

    _stdout, stderr, status = run_upload(altool_output: output, altool_exit: 0)

    expect(status).not_to be_success
    expect(stderr).to include("altool reported an error above")
  end

  it "succeeds when altool exits 0 with no errors" do
    output = <<~LOG
      Running altool at path '/Applications/Xcode.app/Contents/SharedFrameworks/ContentDelivery.framework/Resources/altool'...
      UPLOAD SUCCEEDED with no errors
      No errors uploading 'app.ipa'.
    LOG

    stdout, stderr, status = run_upload(altool_output: output, altool_exit: 0)

    expect(status).to be_success, stderr
    expect(stdout).to include("UPLOAD SUCCEEDED with no errors")
  end
end
