# frozen_string_literal: true

require "fileutils"
require "open3"
require "rbconfig"
require "spec_helper"
require "stringio"
require "tmpdir"
require_relative "../../../support/deploy_entry_point_helper"

RSpec.describe "Sway::Deploy::Runner" do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  sway_test_env_path = File.expand_path("../../../../deploy/config/sway.test.env", __dir__.to_s)
  base_settings = File.readlines(sway_test_env_path, chomp: true).each_with_object({}) do |line, values|
    stripped = line.strip
    next if stripped.empty? || stripped.start_with?("#")

    name, separator, raw = stripped.partition("=")
    next if separator.empty?

    values[name.strip] = raw.strip
  end #: Hash[String, String]
  base_settings["SWAY_LITESTREAM_BACKEND"] = "gs"
  base_settings["SWAY_REGISTRY"] = "127.0.0.1:5000"
  base_settings["SWAY_HOST"] = "pi.example.internal"
  base_settings.delete("SWAY_TAILSCALE_IP")

  prepare_workspace = lambda do |dir, spare_target: false, kamal_env: "SWAY_SECRETS_ADAPTER=bitwarden\nSWAY_KAMAL_ENV_TEST=from-kamal-env\nSWAY_OVERWRITTEN=new-value\n"|
    repo_root = File.expand_path("../../../..", __dir__.to_s)
    event_log = File.join(dir, "events.log")

    FileUtils.ln_s(File.join(repo_root, "lib"), File.join(dir, "lib"))
    FileUtils.mkdir_p(File.join(dir, "config"))
    FileUtils.ln_s(File.join(repo_root, "config", "deploy.yml"), File.join(dir, "config", "deploy.yml"))
    File.write(File.join(dir, "config", "credentials.yml.enc"), "dummy-encrypted-credentials")
    File.write(File.join(dir, "config", "deploy.spare.yml"), "servers:\n  web:\n    hosts:\n      - spare.example.internal\n") if spare_target
    FileUtils.mkdir_p(File.join(dir, "ops", "pdf-extractor"))
    FileUtils.mkdir_p(File.join(dir, "scripts", "lib"))
    FileUtils.ln_s(File.join(repo_root, "scripts", "lib", "secrets.sh"), File.join(dir, "scripts", "lib", "secrets.sh"))
    File.write(File.join(dir, ".env.kamal"), kamal_env) unless kamal_env.nil?

    digest_path = File.join(dir, "scripts", "uncommitted_digest.sh")
    File.write(digest_path, <<~SH)
      #!/usr/bin/env bash
      printf 'step:digest\\n' >> "$SWAY_TEST_EVENT_LOG"
      printf 'deadbeef\\n'
    SH
    File.chmod(0o755, digest_path)

    litestream_path = File.join(dir, "scripts", "provision-litestream-key.sh")
    File.write(litestream_path, <<~SH)
      #!/usr/bin/env bash
      printf 'step:litestream bw_session=%s kamal_env=%s\\n' "${BW_SESSION:-}" "${SWAY_KAMAL_ENV_TEST:-}" >> "$SWAY_TEST_EVENT_LOG"
      exit 0
    SH
    File.chmod(0o755, litestream_path)

    event_log
  end

  install_default_fakes = lambda do |helper, bundle_exit: 0, kamal_redeploy_exit: 0, tailscale_status_exit: 0|
    # @type var helper: DeployEntryPointSpecContext
    helper.write_fake("tailscale", <<~SH)
      printf 'cmd:tailscale %s\\n' "$*" >> "$SWAY_TEST_EVENT_LOG"
      case "$1" in
        status)
          exit #{tailscale_status_exit}
          ;;
        ip)
          printf '100.64.0.11\\n'
          exit 0
          ;;
        *)
          exit 0
          ;;
      esac
    SH

    helper.write_fake("bw", <<~SH)
      printf 'cmd:bw %s kamal_env=%s overwritten=%s\\n' "$*" "${SWAY_KAMAL_ENV_TEST:-}" "${SWAY_OVERWRITTEN:-}" >> "$SWAY_TEST_EVENT_LOG"
      case "$1" in
        unlock)
          printf 'fake-bw-session\\n'
          ;;
        sync)
          printf 'Syncing complete.\\n'
          ;;
        *)
          exit 99
          ;;
      esac
    SH

    helper.write_fake("docker", <<~SH)
      printf 'cmd:docker %s\\n' "$*" >> "$SWAY_TEST_EVENT_LOG"
      if [ "$1" = "pull" ]; then
        printf 'manifest unknown\\n' >&2
        exit 1
      fi
      exit 0
    SH

    helper.write_fake("ssh", <<~SH)
      last="${@: -1}"
      case "$last" in
        "bash -se")
          printf 'cmd:ssh:pipelines\\n' >> "$SWAY_TEST_EVENT_LOG"
          printf 'SWAY_PIPELINES=%s\\n' "${SWAY_TEST_PIPELINES:-[]}"
          exit 0
          ;;
        *"bash -s"*)
          printf 'cmd:ssh:verify-pi\\n' >> "$SWAY_TEST_EVENT_LOG"
          exit 0
          ;;
        *"command -v tesseract"*)
          printf 'cmd:ssh:pdf-prereq\\n' >> "$SWAY_TEST_EVENT_LOG"
          exit 0
          ;;
        *"sway-pdf-extractor.tmp"*)
          printf 'cmd:ssh:pdf-upload\\n' >> "$SWAY_TEST_EVENT_LOG"
          exit 0
          ;;
        *"http://127.0.0.1:8085/up"*)
          printf 'cmd:ssh:pdf-health\\n' >> "$SWAY_TEST_EVENT_LOG"
          exit 0
          ;;
        *"tailscale ip -4"*)
          printf 'cmd:ssh:mesh-ip\\n' >> "$SWAY_TEST_EVENT_LOG"
          printf '100.64.0.22\\n'
          exit 0
          ;;
        *)
          printf 'cmd:ssh:unknown %s\\n' "$last" >> "$SWAY_TEST_EVENT_LOG"
          exit 1
          ;;
      esac
    SH

    helper.write_fake("git", <<~SH)
      printf 'cmd:git %s\\n' "$*" >> "$SWAY_TEST_EVENT_LOG"
      case "$1" in
        status)
          exit 0
          ;;
        rev-parse)
          if [ "${2:-}" = "--abbrev-ref" ]; then
            printf 'origin/main\\n'
            exit 0
          elif [ "${2:-}" = "--short" ]; then
            printf 'bbb2222\\n'
            exit 0
          elif [ "${2:-}" = "HEAD" ]; then
            printf 'bbb2222222222222222222222222222222222222\\n'
            exit 0
          fi
          exit 0
          ;;
        merge-base)
          exit 0
          ;;
        fetch|tag|push)
          exit 0
          ;;
        rev-list)
          printf 'aaa1111111111111111111111111111111111111\\n'
          exit 0
          ;;
        *)
          exit 0
          ;;
      esac
    SH

    helper.write_fake("bundle", <<~SH)
      printf 'cmd:bundle %s rails_env=%s\\n' "$*" "${RAILS_ENV:-}" >> "$SWAY_TEST_EVENT_LOG"
      exit #{bundle_exit}
    SH

    helper.write_fake("gcloud", <<~SH)
      printf 'cmd:gcloud %s\\n' "$*" >> "$SWAY_TEST_EVENT_LOG"
      exit 0
    SH

    helper.write_fake("go", <<~SH)
      printf 'cmd:go %s\\n' "$1" >> "$SWAY_TEST_EVENT_LOG"
      out_path=""
      prev=""
      for arg in "$@"; do
        if [ "$prev" = "-o" ]; then
          out_path="$arg"
        fi
        prev="$arg"
      done
      printf 'fake-pdf-extractor' > "$out_path"
      exit 0
    SH

    helper.write_fake("kamal", <<~SH)
      if [ "$1" = "config" ] && [ "${2:-}" = "-d" ] && [ "${3:-}" = "spare" ]; then
        printf 'cmd:kamal:config-spare\\n' >> "$SWAY_TEST_EVENT_LOG"
        cat <<'YAML'
      ---
      :hosts:
      - spare.example.internal
      :volume_args:
      - /mnt/spare/sway/storage:/rails/storage
      YAML
        exit 0
      elif [ "$1" = "config" ] && [ "$#" -eq 1 ]; then
        printf 'cmd:kamal:config-live\\n' >> "$SWAY_TEST_EVENT_LOG"
        cat <<'YAML'
      ---
      :hosts:
      - pi.example.internal
      :volume_args:
      - /mnt/ssd/sway/storage:/rails/storage
      YAML
        exit 0
      fi

      printf 'cmd:kamal %s|bw=%s|ver=%s|sha=%s|prev=%s|at=%s|digest=%s|ts=%s|k_test=%s|k_over=%s\\n' \
        "$*" \
        "${BW_SESSION:-}" \
        "${SWAY_RELEASE_VERSION:-}" \
        "${SWAY_RELEASE_SHA:-}" \
        "${SWAY_PREVIOUS_SHA:-}" \
        "${SWAY_DEPLOYED_AT:-}" \
        "${SWAY_UNCOMMITTED_DIGEST:-}" \
        "${SWAY_TAILSCALE_IP:-}" \
        "${SWAY_KAMAL_ENV_TEST:-}" \
        "${SWAY_OVERWRITTEN:-}" >> "$SWAY_TEST_EVENT_LOG"

      if [ "$1" = "redeploy" ]; then
        exit #{kamal_redeploy_exit}
      fi
      exit 0
    SH
  end

  it "runs a production redeploy in exact order, propagates env exports, and prints run-time report with exit 0" do
    Dir.mktmpdir("sway-runner-prod", deploy_tmp_dir) do |dir|
      event_log = prepare_workspace.call(dir)
      install_default_fakes.call(self)
      write_fake("git", <<~SH)
        printf 'cmd:git %s\\n' "$*" >> "$SWAY_TEST_EVENT_LOG"
        case "$1" in
          status) exit 0 ;;
          rev-parse)
            if [ "${2:-}" = "--abbrev-ref" ]; then
              printf 'origin/main\\n'
            elif [ "${2:-}" = "--short" ]; then
              printf 'bbb2222\\n'
            else
              printf 'bbb2222222222222222222222222222222222222\\n'
            fi
            ;;
          tag)
            if [ "${2:-}" = "--list" ]; then
              printf 'release-41\\n'
            fi
            ;;
          rev-list)
            printf 'aaa1111111111111111111111111111111111111\\n'
            ;;
        esac
        exit 0
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/deploy.rb",
        settings: base_settings,
        env: {
          "SWAY_TEST_EVENT_LOG" => event_log,
          "SWAY_OVERWRITTEN" => "old-value",
          "BW_SESSION" => nil
        },
        chdir: dir
      )

      expect(result.exit_status).to eq(0), "stdout:\n#{result.stdout}\nstderr:\n#{result.stderr}"

      events = File.readlines(event_log, chomp: true)
      expect(events).not_to include(a_string_starting_with("cmd:docker buildx imagetools"))
      expected_sequence = [
        "cmd:bw unlock --raw kamal_env=from-kamal-env overwritten=new-value",
        "cmd:bw sync kamal_env=from-kamal-env overwritten=new-value",
        "cmd:ssh:pipelines",
        "cmd:bundle install rails_env=production",
        "cmd:gcloud storage cp --recursive #{File.realpath(dir)}/storage/geojson gs://sway-test-assets/",
        "cmd:gcloud storage cp --recursive #{File.realpath(dir)}/db/seeds/data gs://sway-test-assets/seeds/",
        "step:digest",
        "step:litestream bw_session=fake-bw-session kamal_env=from-kamal-env",
        "cmd:go build",
        "cmd:ssh:pdf-prereq",
        "cmd:ssh:pdf-upload",
        "cmd:ssh:pdf-health",
        "cmd:ssh:mesh-ip",
        "cmd:docker buildx inspect kamal-local-docker-container"
      ]

      last_index = -1
      expected_sequence.each do |expected_event|
        found_index = events.index(expected_event)
        expect(found_index).not_to be_nil, "missing event #{expected_event.inspect} in:\n#{events.join("\n")}"
        expect(found_index).to be > last_index, "out-of-order event #{expected_event.inspect} in:\n#{events.join("\n")}"
        last_index = found_index || last_index
      end

      expect(events).to include("cmd:docker pull --quiet 127.0.0.1:5000/sway:preflight-probe-absent")
      expect(events).to include("cmd:ssh:verify-pi")
      expect(events.index("cmd:docker pull --quiet 127.0.0.1:5000/sway:preflight-probe-absent")).to be < events.index("cmd:bundle install rails_env=production")
      expect(events.index("cmd:ssh:verify-pi")).to be < events.index("cmd:bundle install rails_env=production")

      kamal_redeploy_index = events.index { |line| line.start_with?("cmd:kamal redeploy --verbose|") }
      expect(kamal_redeploy_index).not_to be_nil
      expect(kamal_redeploy_index).to be > last_index

      kamal_redeploy_line = events.fetch(kamal_redeploy_index || 0)
      expect(kamal_redeploy_line).to include("|bw=fake-bw-session|")
      expect(kamal_redeploy_line).to include("|ver=42|")
      expect(kamal_redeploy_line).to include("|sha=bbb2222222222222222222222222222222222222|")
      expect(kamal_redeploy_line).to include("|prev=aaa1111111111111111111111111111111111111|")
      expect(kamal_redeploy_line).to match(/\|at=\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\|/)
      expect(kamal_redeploy_line).to include("|digest=deadbeef|")
      expect(kamal_redeploy_line).to include("|ts=100.64.0.22|")
      expect(kamal_redeploy_line).to include("|k_test=from-kamal-env|")
      expect(kamal_redeploy_line).to include("|k_over=new-value")

      tag_index = events.index("cmd:git tag -a release-42 bbb2222222222222222222222222222222222222 -m Release 42 — #{kamal_redeploy_line[/\|at=([^|]+)\|/, 1]} — bbb2222222222222222222222222222222222222")
      push_index = events.index("cmd:git push origin release-42")
      expect(tag_index).to be > (kamal_redeploy_index || 0)
      expect(push_index).to be > (tag_index || 0)

      accessory_lines = events.drop((push_index || 0) + 1)
      expect(accessory_lines.map { |line| line.split("|", 2).first }).to eq([
        "cmd:kamal accessory reboot cloudflare_tunnel --verbose",
        "cmd:kamal accessory reboot litestream --verbose",
        "cmd:kamal accessory reboot rails_pulse --verbose",
        "cmd:kamal accessory reboot beszel --verbose",
        "cmd:kamal accessory reboot beszel_agent --verbose",
        "cmd:kamal accessory reboot auditd --verbose"
      ])

      expect(result.stdout).to include("deploy.sh -> Kamal Deploy.")
      expect(result.stdout).not_to include("RAILS_ENV=test install + rspec")
      expect(result.stdout).not_to include("Clobber rails assets")
      expect(result.stdout).to match(/deploy\.sh -> started \d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\ndeploy\.sh -> ended   \d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\ndeploy\.sh -> took    \d+m \d+s \(exit 0\)/)
    end
  end

  it "runs kamal deploy, boots accessories, and runs web-container seeding when --initial-deploy is passed" do
    Dir.mktmpdir("sway-runner-initial", deploy_tmp_dir) do |dir|
      event_log = prepare_workspace.call(dir)
      install_default_fakes.call(self)

      result = run_deploy_entry_point(
        "scripts/deploy/deploy.rb",
        "--initial-deploy",
        settings: base_settings,
        env: {"SWAY_TEST_EVENT_LOG" => event_log, "BW_SESSION" => nil},
        chdir: dir
      )

      expect(result.exit_status).to eq(0), "stdout:\n#{result.stdout}\nstderr:\n#{result.stderr}"

      events = File.readlines(event_log, chomp: true)
      expect(events).not_to include("cmd:ssh:pipelines")
      expect(events).not_to include("cmd:ssh:verify-pi")
      expect(result.stdout).to include("  skip  scripts/verify-pi.sh: it runs only for a production redeploy\n")

      kamal_commands = events
        .select { |line| line.start_with?("cmd:kamal ") }
        .map { |line| line.split("|", 2).first }

      expect(kamal_commands).to eq([
        "cmd:kamal deploy --verbose",
        "cmd:kamal accessory boot cloudflare_tunnel --verbose",
        "cmd:kamal accessory boot litestream --verbose",
        "cmd:kamal accessory boot rails_pulse --verbose",
        "cmd:kamal accessory boot beszel --verbose",
        "cmd:kamal accessory boot beszel_agent --verbose",
        "cmd:kamal accessory boot auditd --verbose",
        "cmd:kamal app exec --reuse --roles web bin/rails db:seed:bills",
        "cmd:kamal app exec --reuse --roles web bin/rails sway:scores:recompute_all"
      ])
      expect(result.stdout).to include("took    0m ")
      expect(result.stdout).to include("(exit 0)")
    end
  end

  it "refuses unattended production rollout before uploads even with --skip-preflight" do
    Dir.mktmpdir("sway-active-run", deploy_tmp_dir) do |dir|
      event_log = prepare_workspace.call(dir)
      install_default_fakes.call(self)
      result = run_deploy_entry_point(
        "scripts/deploy/deploy.rb", "--skip-preflight",
        settings: base_settings,
        env: {"SWAY_TEST_EVENT_LOG" => event_log, "SWAY_TEST_PIPELINES" => '[[88,"fetching_bills"]]'},
        chdir: dir
      )
      expect(result.exit_status).to eq(1)
      expect(result.stderr).to include("#88 (fetching_bills)", "terminal")
      expect(File.read(event_log)).not_to include("cmd:bundle", "cmd:gcloud", "cmd:kamal")
    end
  end

  it "stops after preflight with exit 0 and prints run-time report when --preflight-only is passed" do
    Dir.mktmpdir("sway-runner-preflight-only", deploy_tmp_dir) do |dir|
      event_log = prepare_workspace.call(dir)
      install_default_fakes.call(self)

      result = run_deploy_entry_point(
        "scripts/deploy/deploy.rb",
        "--preflight-only",
        settings: base_settings,
        env: {"SWAY_TEST_EVENT_LOG" => event_log, "BW_SESSION" => nil},
        chdir: dir
      )

      expect(result.exit_status).to eq(0), "stdout:\n#{result.stdout}\nstderr:\n#{result.stderr}"

      events = File.readlines(event_log, chomp: true)
      expect(events).to include("cmd:docker pull --quiet 127.0.0.1:5000/sway:preflight-probe-absent")
      expect(events).to include("cmd:ssh:verify-pi")
      expect(events.any? { |line| line.start_with?("cmd:bundle", "cmd:gcloud", "cmd:go", "cmd:kamal", "step:digest", "step:litestream") }).to be(false)

      expect(result.stdout).to include("deploy.sh -> Preflight passed in")
      expect(result.stdout).not_to include("deploy.sh -> Kamal Deploy.")
      expect(result.stdout).to match(/deploy\.sh -> took    \d+m \d+s \(exit 0\)/)
    end
  end

  it "prints the skip line and skips preflight checks when --skip-preflight is passed" do
    Dir.mktmpdir("sway-runner-skip-preflight", deploy_tmp_dir) do |dir|
      event_log = prepare_workspace.call(dir)
      install_default_fakes.call(self)

      result = run_deploy_entry_point(
        "scripts/deploy/deploy.rb",
        "--skip-preflight",
        settings: base_settings,
        env: {"SWAY_TEST_EVENT_LOG" => event_log, "BW_SESSION" => nil},
        chdir: dir
      )

      expect(result.exit_status).to eq(0), "stdout:\n#{result.stdout}\nstderr:\n#{result.stderr}"
      expect(result.stdout).to include("deploy.sh -> --skip-preflight: not checking connections before the build.\n")
      expect(result.stdout).not_to include("deploy.sh -> Preflight: connections and readiness")

      events = File.readlines(event_log, chomp: true)
      expect(events).not_to include("cmd:docker pull --quiet 127.0.0.1:5000/sway:preflight-probe-absent")
      expect(events).not_to include("cmd:ssh:verify-pi")
    end
  end

  [
    ["missing", false, 0, true],
    ["published", false, 0, false],
    ["unreachable", false, 1, false],
    ["build-failed", false, 7, true],
    ["missing", true, 1, false]
  ].each do |scenario, no_build, expected_status, should_build|
    it "handles a #{scenario} legislation proxy before rolling out the app (no-build=#{no_build})" do
      Dir.mktmpdir("sway-proxy", deploy_tmp_dir) do |dir|
        event_log = prepare_workspace.call(dir)
        install_default_fakes.call(self)
        write_fake("docker", <<~SH)
          printf 'cmd:docker %s\\n' "$*" >> "$SWAY_TEST_EVENT_LOG"
          case "$1 $2" in
            "buildx inspect") exit 0 ;;
            "buildx imagetools")
              case "#{scenario}" in
                published) exit 0 ;;
                unreachable) echo "connection refused" >&2 ;;
                *) echo "ERROR: $6: not found" >&2 ;;
              esac
              exit 1 ;;
            "buildx build")
              if [ "#{scenario}" = "build-failed" ]; then exit 7; fi
              exit 0 ;;
            *) exit 99 ;;
          esac
        SH
        flags = ["--skip-preflight", "--skip-file-upload"]
        flags << "--no-build" if no_build
        result = run_deploy_entry_point(
          "scripts/deploy/deploy.rb", *flags,
          settings: base_settings.merge("SWAY_MULLVAD_EXIT_NODE" => "auto:any"),
          env: {"SWAY_TEST_EVENT_LOG" => event_log, "BW_SESSION" => nil},
          chdir: dir
        )
        expect(result.exit_status).to eq(expected_status), "#{result.stdout}\n#{result.stderr}"
        events = File.readlines(event_log, chomp: true)
        probe = events.find { |line| line.start_with?("cmd:docker buildx imagetools inspect ") }.to_s
        reference = probe.split.last.to_s
        expect(reference).to match(%r{\A127\.0\.0\.1:5000/sway-egress:[a-f0-9]{64}\z})
        builds = events.grep(/cmd:docker buildx build /)
        expect(builds.length).to eq(should_build ? 1 : 0)
        expect(builds.first).to include("--platform linux/arm64 --push --tag #{reference} ") if should_build
        rollout = events.index { |line| line.start_with?("cmd:kamal redeploy") }
        if expected_status == 0
          expect(rollout).to be > events.index(builds.first || probe)
        else
          expect(rollout).to be_nil
        end
      end
    end
  end

  it "stops after kamal deploy -d spare on a practice run without tag, litestream, pdf extractor, or accessories" do
    Dir.mktmpdir("sway-runner-practice", deploy_tmp_dir) do |dir|
      event_log = prepare_workspace.call(dir, spare_target: true)
      install_default_fakes.call(self)

      result = run_deploy_entry_point(
        "scripts/deploy/deploy.rb",
        "--target",
        "spare",
        settings: base_settings.merge("SWAY_MULLVAD_EXIT_NODE" => "auto:any"),
        env: {"SWAY_TEST_EVENT_LOG" => event_log, "BW_SESSION" => nil},
        chdir: dir
      )

      expect(result.exit_status).to eq(0), "stdout:\n#{result.stdout}\nstderr:\n#{result.stderr}"

      events = File.readlines(event_log, chomp: true)
      expect(events).not_to include(a_string_starting_with("cmd:docker buildx imagetools"))
      expect(events).to include("cmd:kamal:config-live")
      expect(events).to include("cmd:kamal:config-spare")
      expect(events.any? { |line| line.start_with?("cmd:kamal deploy -d spare --verbose|") }).to be(true)

      expect(events).not_to include(a_string_starting_with("step:litestream"))
      expect(events).not_to include(a_string_starting_with("cmd:go"))
      expect(events).not_to include("cmd:ssh:pdf-prereq")
      expect(events).not_to include("cmd:ssh:pdf-upload")
      expect(events).not_to include("cmd:ssh:pdf-health")
      expect(events).not_to include("cmd:ssh:mesh-ip")
      expect(events).not_to include(a_string_starting_with("cmd:git tag -a"))
      expect(events).not_to include(a_string_starting_with("cmd:git push"))
      expect(events).not_to include(a_string_starting_with("cmd:kamal accessory"))
      expect(events).not_to include(a_string_starting_with("cmd:kamal app exec"))

      expect(result.stdout).to include(<<~BANNER)

        #############################################################################
        deploy.sh -> Practice run finished. No tag, no accessory restarts.
        #############################################################################

      BANNER
      expect(result.stdout).to match(/deploy\.sh -> took    \d+m \d+s \(exit 0\)/)
    end
  end

  it "stops later steps, exits non-zero, and prints run-time report when bundle install fails" do
    Dir.mktmpdir("sway-runner-bundle-fail", deploy_tmp_dir) do |dir|
      event_log = prepare_workspace.call(dir)
      install_default_fakes.call(self, bundle_exit: 7)

      result = run_deploy_entry_point(
        "scripts/deploy/deploy.rb",
        "--skip-preflight",
        settings: base_settings,
        env: {"SWAY_TEST_EVENT_LOG" => event_log, "BW_SESSION" => nil},
        chdir: dir
      )

      expect(result.exit_status).to eq(7)

      events = File.readlines(event_log, chomp: true)
      expect(events).to include("cmd:bundle install rails_env=production")
      expect(events.any? { |line| line.start_with?("cmd:gcloud", "step:digest", "step:litestream", "cmd:go", "cmd:kamal") }).to be(false)

      expect(result.stdout).to match(/deploy\.sh -> started \d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\ndeploy\.sh -> ended   \d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\ndeploy\.sh -> took    \d+m \d+s \(exit 7\)/)
    end
  end

  it "stops later steps, exits 1, and prints run-time report when kamal redeploy fails" do
    Dir.mktmpdir("sway-runner-kamal-fail", deploy_tmp_dir) do |dir|
      event_log = prepare_workspace.call(dir)
      install_default_fakes.call(self, kamal_redeploy_exit: 2)

      result = run_deploy_entry_point(
        "scripts/deploy/deploy.rb",
        "--skip-preflight",
        "--skip-file-upload",
        settings: base_settings,
        env: {"SWAY_TEST_EVENT_LOG" => event_log, "BW_SESSION" => nil},
        chdir: dir
      )

      expect(result.exit_status).to eq(1)

      events = File.readlines(event_log, chomp: true)
      expect(events.any? { |line| line.start_with?("cmd:kamal redeploy --verbose|") }).to be(true)
      expect(events).not_to include(a_string_starting_with("cmd:git tag -a"))
      expect(events).not_to include(a_string_starting_with("cmd:git push"))
      expect(events).not_to include(a_string_starting_with("cmd:kamal accessory"))

      expect(result.stdout).to match(/deploy\.sh -> took    \d+m \d+s \(exit 1\)/)
    end
  end

  it "exits 0 with usage and no run-time report on --help, and exits 1 with error, usage, and no run-time report on bad arguments" do
    require_relative "../../../../lib/sway/deploy/arguments"

    Dir.mktmpdir("sway-runner-args") do |dir|
      help_result = run_deploy_entry_point("scripts/deploy/deploy.rb", "--help", settings: {}, chdir: dir)
      expect(help_result.exit_status).to eq(0)
      expect(help_result.stdout).to eq(Sway::Deploy::Arguments::USAGE)
      expect(help_result.stderr).to eq("")
      expect(help_result.stdout).not_to include("deploy.sh -> started")

      bad_result = run_deploy_entry_point("scripts/deploy/deploy.rb", "--unknown-flag", settings: {}, chdir: dir)
      expect(bad_result.exit_status).to eq(1)
      expect(bad_result.stdout).to eq("")
      expect(bad_result.stderr).to eq("deploy.sh: unknown argument '--unknown-flag'\n\n#{Sway::Deploy::Arguments::USAGE}")
      expect(bad_result.stderr).not_to include("deploy.sh -> started")
    end
  end

  it "exits non-zero with no run-time report when pre-report checks (required values, target check, practice guard) fail" do
    Dir.mktmpdir("sway-runner-pre-report-fail", deploy_tmp_dir) do |dir|
      prepare_workspace.call(dir)
      install_default_fakes.call(self)

      missing_creds = run_deploy_entry_point("scripts/deploy/deploy.rb", settings: {}, chdir: dir)
      expect(missing_creds.exit_status).to eq(1)
      expect(missing_creds.stdout).not_to include("deploy.sh -> started")
      expect(missing_creds.stderr).to include("SWAY_REGISTRY")

      missing_target = run_deploy_entry_point("scripts/deploy/deploy.rb", "--target", "missing", settings: base_settings, chdir: dir)
      expect(missing_target.exit_status).to eq(1)
      expect(missing_target.stdout).not_to include("deploy.sh -> started")
      expect(missing_target.stderr).to include("no config/deploy.missing.yml")

      File.write(File.join(dir, "config", "deploy.clash.yml"), "servers:\n  web:\n    hosts:\n      - pi.example.internal\n")
      write_fake("kamal", <<~SH)
        cat <<'YAML'
        ---
        :hosts:
        - pi.example.internal
        :volume_args:
        - /mnt/ssd/sway/storage:/rails/storage
        YAML
      SH
      clash_result = run_deploy_entry_point("scripts/deploy/deploy.rb", "--target", "clash", settings: base_settings, chdir: dir)
      expect(clash_result.exit_status).to eq(1)
      expect(clash_result.stdout).not_to include("deploy.sh -> started")
      expect(clash_result.stderr).to include("deploy.sh -> STOPPED. 'clash' is not a separate machine.")
    end
  end

  it "warns and continues when Tailscale is inactive on a Tailscale-configured host" do
    Dir.mktmpdir("sway-runner-tailscale-warn", deploy_tmp_dir) do |dir|
      event_log = prepare_workspace.call(dir)
      install_default_fakes.call(self, tailscale_status_exit: 1)

      tailscale_settings = base_settings.merge("SWAY_HOST" => "100.64.0.10")
      result = run_deploy_entry_point(
        "scripts/deploy/deploy.rb",
        "--preflight-only",
        settings: tailscale_settings,
        env: {"SWAY_TEST_EVENT_LOG" => event_log, "BW_SESSION" => nil},
        chdir: dir
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to include("WARNING: Tailscale is not active on this machine.")
      expect(result.stdout).to include("deploy.sh -> Preflight passed in")
    end
  end

  it "keeps scripts/deploy.sh as a thin wrapper without deploy/config/load.sh that delegates to scripts/deploy/deploy.rb" do
    repo_root = File.expand_path("../../../..", __dir__.to_s)
    wrapper_path = File.join(repo_root, "scripts", "deploy.sh")
    wrapper_source = File.read(wrapper_path)

    expect(wrapper_source).not_to include("load.sh")
    expect(wrapper_source).to include("deploy/deploy.rb")
    expect(File.executable?(wrapper_path)).to be(true)

    zsh_path, zsh_status = Open3.capture2("sh", "-c", "command -v zsh")
    skip "zsh is not installed in this environment" unless zsh_status.success? && !zsh_path.strip.empty?

    require_relative "../../../../lib/sway/deploy/arguments"
    stdout, stderr, status = Open3.capture3(zsh_path.strip, wrapper_path, "--help")
    expect(status.exitstatus).to eq(0), stderr
    expect(stdout).to eq(Sway::Deploy::Arguments::USAGE)
    expect(stderr).to eq("")
  end

  it "loads and runs Sway::Deploy::Runner.run under bare ruby without Rails" do
    runner_rb = File.expand_path("../../../../lib/sway/deploy/runner.rb", __dir__.to_s)

    bare_script = <<~RUBY
      require "stringio"
      require_relative #{runner_rb.inspect}
      abort "Rails unexpectedly defined" if defined?(Rails)
      out = StringIO.new
      err = StringIO.new
      status = Sway::Deploy::Runner.run(["--help"], out: out, err: err)
      abort "unexpected status: \#{status}" unless status == 0
      abort "missing usage" unless out.string == Sway::Deploy::Arguments::USAGE
      abort "unexpected err: \#{err.string.inspect}" unless err.string.empty?
    RUBY

    _stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-e", bare_script)
    expect(status.exitstatus).to eq(0), "bare ruby failed: #{stderr}"
  end
end
