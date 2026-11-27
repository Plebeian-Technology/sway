# frozen_string_literal: true

require "fileutils"
require "open3"
require "spec_helper"
require "tmpdir"

RSpec.describe "scripts/deploy.sh --initial-deploy seeding" do
  it "runs db:seed:bills and sway:scores:recompute_all in the web container via kamal app exec instead of on the host" do
    repo_root = Pathname.new(File.expand_path("../..", __dir__.to_s))
    deploy_script = repo_root.join("scripts", "deploy.sh").read
    branch_match = deploy_script.match(/^if \[\[ "\$INITIAL_DEPLOY" == 1 \]\]; then\n.*?\nfi$/m)
    expect(branch_match).not_to be_nil

    Dir.mktmpdir("sway-initial-deploy-branch", repo_root.join("tmp").tap(&:mkpath)) do |dir|
      bin_dir = File.join(dir, "fake_bin")
      FileUtils.mkdir_p(bin_dir)
      log_file = File.join(dir, "calls.log")

      write_fake = lambda do |name, body|
        path = File.join(bin_dir, name)
        File.write(path, "#!/usr/bin/env bash\n#{body}")
        File.chmod(0o755, path)
      end

      %w[kamal bundle rails].each do |cmd|
        write_fake.call(cmd, <<~SH)
          printf '#{cmd} %s\\n' "$*" >> "#{log_file}"
        SH
      end

      env = {
        "PATH" => "#{bin_dir}:/usr/bin:/bin",
        "INITIAL_DEPLOY" => "1"
      }

      _stdout, stderr, status = Open3.capture3(
        env,
        "bash", "-euo", "pipefail", "-c", branch_match[0],
        chdir: dir
      )

      expect(status.exitstatus).to eq(0), "branch failed: #{stderr}"

      calls = File.exist?(log_file) ? File.readlines(log_file, chomp: true) : []

      expect(calls).not_to include(a_string_matching(/\A(bundle|rails)\b/))
      expect(calls).not_to include(a_string_matching(/\bsway:backfill:legislator_locale_scores\b/))
      expect(calls).not_to include(a_string_matching(/\bdb:seed(?:\s|\z)/))

      expected_boots = [
        "kamal accessory boot cloudflare_tunnel --verbose",
        "kamal accessory boot litestream --verbose",
        "kamal accessory boot beszel --verbose",
        "kamal accessory boot beszel_agent --verbose",
        "kamal accessory boot auditd --verbose"
      ]
      expect(calls.first(expected_boots.length)).to eq(expected_boots)

      post_boot_calls = calls.drop(expected_boots.length)
      expect(post_boot_calls).to eq([
        "kamal app exec --reuse --roles web bin/rails db:seed:bills",
        "kamal app exec --reuse --roles web bin/rails sway:scores:recompute_all"
      ])
    end
  end

  it "describes the web-container seeding commands and startup db:seed in --initial-deploy usage text" do
    repo_root = Pathname.new(File.expand_path("../..", __dir__.to_s))
    deploy_script = repo_root.join("scripts", "deploy.sh").read
    usage_match = deploy_script.match(/^usage\(\) \{\n.*?\n^\}$/m)
    expect(usage_match).not_to be_nil

    stdout, stderr, status = Open3.capture3("bash", "-euo", "pipefail", "-c", "#{usage_match[0]}\nusage")
    expect(status.exitstatus).to eq(0), "usage failed: #{stderr}"

    initial_section = stdout[/^\s+--initial-deploy\b.*?(?=^\s+--preflight-only)/m]
    expect(initial_section).not_to be_nil
    expect(initial_section).to include("db:seed:bills")
    expect(initial_section).to include("sway:scores:recompute_all")
    expect(initial_section).to include("web container")
    expect(initial_section).to include("db:seed")
    expect(initial_section).not_to include("sway:backfill:legislator_locale_scores")
  end

  it "executes scripts/deploy.sh --initial-deploy against a temporary workspace without host seeding when zsh is present" do
    zsh_path, zsh_status = Open3.capture2("sh", "-c", "command -v zsh")
    skip "zsh is not installed in this environment" unless zsh_status.success? && !zsh_path.strip.empty?

    repo_root = Pathname.new(File.expand_path("../..", __dir__.to_s))
    Dir.mktmpdir("sway-initial-deploy-e2e", repo_root.join("tmp").tap(&:mkpath)) do |dir|
      FileUtils.ln_s(repo_root.join("scripts").to_s, File.join(dir, "scripts"))
      FileUtils.ln_s(repo_root.join("deploy").to_s, File.join(dir, "deploy"))
      FileUtils.mkdir_p(File.join(dir, "config"))
      FileUtils.ln_s(repo_root.join("config", "deploy.yml").to_s, File.join(dir, "config", "deploy.yml"))
      File.write(File.join(dir, "config", "credentials.yml.enc"), "dummy-encrypted-credentials")
      FileUtils.mkdir_p(File.join(dir, "lib"))
      FileUtils.ln_s(repo_root.join("lib", "sway_deploy_config.rb").to_s, File.join(dir, "lib", "sway_deploy_config.rb"))
      FileUtils.mkdir_p(File.join(dir, "ops", "pdf-extractor"))
      File.write(File.join(dir, ".env.kamal"), "SWAY_SECRETS_ADAPTER=env\n")

      bin_dir = File.join(dir, "fake_bin")
      FileUtils.mkdir_p(bin_dir)
      log_file = File.join(dir, "calls.log")

      write_fake = lambda do |name, body|
        path = File.join(bin_dir, name)
        File.write(path, "#!/usr/bin/env bash\n#{body}")
        File.chmod(0o755, path)
      end

      write_fake.call("kamal", <<~SH)
        printf 'kamal %s\\n' "$*" >> "#{log_file}"
      SH
      write_fake.call("bundle", <<~SH)
        printf 'bundle %s\\n' "$*" >> "#{log_file}"
      SH
      write_fake.call("rails", <<~SH)
        printf 'rails %s\\n' "$*" >> "#{log_file}"
      SH
      write_fake.call("git", <<~SH)
        case "$1" in
          rev-parse)
            if [ "${2:-}" = "--show-toplevel" ]; then
              printf '%s\\n' "#{dir}"
            else
              printf 'deadbeef\\n'
            fi
            ;;
          *) exit 0 ;;
        esac
      SH
      write_fake.call("go", <<~SH)
        while [ $# -gt 0 ]; do
          if [ "$1" = "-o" ]; then
            printf 'fake-pdf-extractor' > "$2"
            exit 0
          fi
          shift
        done
      SH
      write_fake.call("ssh", <<~SH)
        if [[ "$*" == *"stat -c"* ]]; then
          printf '     verified: mode=600 owner=deploy:deploy bytes=80\\n'
        fi
        exit 0
      SH
      %w[docker tailscale gcloud bw curl].each do |cmd|
        write_fake.call(cmd, "exit 0\n")
      end

      env = {
        "PATH" => "#{bin_dir}:#{ENV.fetch("PATH")}",
        "RAILS_ENV" => "test",
        "SWAY_DEPLOY_CONFIG_FILE" => repo_root.join("deploy", "config", "sway.test.env").to_s,
        "LITESTREAM_GCS_SERVICE_ACCOUNT_JSON" => '{"type":"service_account","project_id":"test","private_key":"k","client_email":"t@example.invalid"}'
      }

      stdout, stderr, status = Open3.capture3(
        env,
        zsh_path.strip,
        File.join(dir, "scripts", "deploy.sh"),
        "--initial-deploy",
        "--skip-preflight",
        "--skip-file-upload",
        "--no-build",
        chdir: dir
      )

      expect(status.exitstatus).to eq(0), "deploy.sh failed:\nstdout:\n#{stdout}\nstderr:\n#{stderr}"

      calls = File.exist?(log_file) ? File.readlines(log_file, chomp: true) : []

      expect(calls).to include("bundle install")
      expect(calls).not_to include(a_string_matching(/\Abundle exec\b/))
      expect(calls).not_to include(a_string_matching(/\Arails\b/))
      expect(calls).not_to include(a_string_matching(/\bsway:backfill:legislator_locale_scores\b/))
      expect(calls).not_to include(a_string_matching(/kamal app exec.*\bdb:seed(?:\s|\z)/))

      expect(calls.select { |line| line.start_with?("kamal ") }).to eq([
        "kamal deploy -P --verbose",
        "kamal accessory boot cloudflare_tunnel --verbose",
        "kamal accessory boot litestream --verbose",
        "kamal accessory boot beszel --verbose",
        "kamal accessory boot beszel_agent --verbose",
        "kamal accessory boot auditd --verbose",
        "kamal app exec --reuse --roles web bin/rails db:seed:bills",
        "kamal app exec --reuse --roles web bin/rails sway:scores:recompute_all"
      ])
    end
  end
end
