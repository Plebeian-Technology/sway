# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "rails_helper"
require "tmpdir"

module MobileReleaseSpecHelpers
  def stub_script(path, body)
    file = File.join(@repo, path)
    FileUtils.mkdir_p(File.dirname(file))
    File.write(file, "#!/bin/sh\nset -e\n#{body}\n")
    File.chmod(0o755, file)
  end

  def git(*args)
    output, error, status = Open3.capture3("git", *args, chdir: @repo)
    raise error unless status.success?
    output
  end

  def release(platform, *args, upload_status: "0")
    env = {
      "PATH" => "#{@repo}/bin:#{ENV.fetch("PATH")}",
      "EXPO_PUBLIC_API_URL" => "https://example.invalid",
      "UPLOAD_STATUS" => upload_status
    }
    Open3.capture2e(
      env,
      "bash", "scripts/release.sh", platform, *args, chdir: File.join(@repo, "mobile")
    )
  end
end

# @lat: [[local-store-uploads#Why one script runs the whole release]]
RSpec.describe "mobile/scripts/release.sh" do
  # @type self: MobileReleaseSpecContext
  include MobileReleaseSpecHelpers

  around do |example|
    Dir.mktmpdir("mobile-release-spec", Rails.root.join("tmp").to_s) do |repo|
      @repo = repo
      example.run
    end
  end

  before do
    FileUtils.mkdir_p(File.join(@repo, "mobile/scripts"))
    FileUtils.cp(Rails.root.join("mobile", "scripts", "release.sh").to_s, File.join(@repo, "mobile/scripts"))
    %w[
      ios/dist-cert.p12 ios/profile.mobileprovision android/keystore.jks play-service-account.json
    ].each do |file|
      path = File.join(@repo, "mobile/credentials", file)
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, "fixture")
    end

    stub_script("bin/security", "printf 'Zml4dHVyZQ=='")
    stub_script("bin/plutil", "cat")
    stub_script("bin/openssl", 'cat >/dev/null; printf "SHA1 Fingerprint=AA:BB\n"')
    stub_script("mobile/scripts/check-assets.sh", "exit 0")
    stub_script("mobile/scripts/write-credentials-json.sh", "exit 0")
    stub_script("mobile/scripts/with-vault-env.sh", <<~SH)
      while [ "$1" != "--" ]; do shift; done
      shift
      exec "$@"
    SH
    stub_script("bin/eas", <<~SH)
      ruby -rjson -e '
        file = "app.json"
        config = JSON.parse(File.read(file))
        if ARGV.last == "ios"
          config["expo"]["ios"]["buildNumber"] = "28"
        else
          config["expo"]["android"]["versionCode"] = 3
        end
        File.write(file, JSON.pretty_generate(config) + "\n")
      ' "$@"
    SH
    stub_script("bin/pnpm", <<~SH)
      [ "$3" = "exec" ] && [ "$4" = "oxfmt" ] || exit 90
      ruby -rjson -e '
        file = ARGV.fetch(0)
        config = JSON.parse(File.read(file))
        File.write(file, JSON.pretty_generate(config, indent: "    ") + "\n")
      ' "$5"
    SH
    %w[upload-ios.sh upload-android.rb].each do |script|
      stub_script("mobile/scripts/#{script}", 'exit "${UPLOAD_STATUS:-0}"')
    end

    config = {"expo" => {"ios" => {"buildNumber" => "27"}, "android" => {"versionCode" => 2}}}
    File.write(File.join(@repo, "mobile/app.json"), JSON.pretty_generate(config, indent: "    ") + "\n")
    File.write(File.join(@repo, "other.txt"), "original\n")
    git("init", "--quiet")
    git("config", "user.name", "Release spec")
    git("config", "user.email", "release@example.invalid")
    git("config", "core.hooksPath", ".git/hooks")
    git("add", "mobile/app.json", "other.txt")
    git("commit", "--quiet", "-m", "Initial configuration")
    stub_script(".git/hooks/pre-commit", <<~SH)
      pnpm --dir . exec oxfmt mobile/app.json
      git update-index --again
    SH
    File.write(File.join(@repo, "other.txt"), "staged\n")
    git("add", "other.txt")
  end

  it "stops before signing when local artwork is missing" do
    FileUtils.cp(Rails.root.join("mobile", "scripts", "check-assets.sh"), File.join(@repo, "mobile/scripts"))
    output, status = release("ios")
    expect(status).not_to be_success
    expect(output).to include("Restore local artwork", "splash-icon.png")
    expect(output).not_to include("Writing credentials")
  end

  it "commits the formatted iOS build number and preserves other staged paths" do
    output, status = release("ios")

    expect(status).to be_success, output
    expect(JSON.parse(git("show", "HEAD:mobile/app.json")).dig("expo", "ios", "buildNumber")).to eq("28")
    expect(git("diff-tree", "--no-commit-id", "--name-only", "-r", "HEAD")).to eq("mobile/app.json\n")
    expect(git("status", "--short", "-uno")).to eq("M  other.txt\n")
    expect(git("show", "HEAD:mobile/app.json")).to include('    "expo":')
  end

  it "records an Android bump on a successful upload retry without rebuilding" do
    _output, status = release("android", upload_status: "1")

    expect(status).not_to be_success
    expect(git("rev-list", "--count", "HEAD").strip).to eq("1")
    expect(git("status", "--short", "-uno")).to include(" M mobile/app.json")

    output, status = release("android", "--skip-build")

    expect(status).to be_success, output
    expect(output).to include("Skipping the build")
    expect(JSON.parse(git("show", "HEAD:mobile/app.json")).dig("expo", "android", "versionCode")).to eq(3)
    expect(git("status", "--short", "-uno")).to eq("M  other.txt\n")
  end

  it "creates no commit when an upload leaves app.json unchanged" do
    output, status = release("ios", "--skip-build")

    expect(status).to be_success, output
    expect(git("rev-list", "--count", "HEAD").strip).to eq("1")
    expect(git("status", "--short", "-uno")).to eq("M  other.txt\n")
  end
end
