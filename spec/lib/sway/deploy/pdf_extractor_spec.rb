# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"
require "stringio"
require "tmpdir"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/pdf_extractor"

# @lat: [[deploy-configuration#What the deploy file decides#Why PDF_EXTRACTOR_URL points at the host extractor port]]
RSpec.describe Sway::Deploy::PdfExtractor do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  describe "scripts/deploy/pdf_extractor.rb" do
    it "cross-compiles, uploads atomically, and passes health check when prereqs are present" do
      Dir.mktmpdir("sway-pdf-extractor-ok") do |dir|
        tmp_dir = File.join(dir, "tmp")
        Dir.mkdir(tmp_dir)
        meta_file = File.join(dir, "go.meta")

        write_fake("go", <<~SH)
          out_path=""
          prev=""
          for arg in "$@"; do
            if [ "$prev" = "-o" ]; then
              out_path="$arg"
            fi
            prev="$arg"
          done
          printf '%s|%s|%s|%s' "$PWD" "${CGO_ENABLED:-}" "${GOOS:-}" "${GOARCH:-}" > "$TEST_GO_META"
          printf 'FAKE-ARM64-BINARY' > "$out_path"
        SH

        write_fake("ssh", <<~SH)
          last="${@: -1}"
          case "$last" in
            *"command -v tesseract"*) exit 0 ;;
            *"sway-pdf-extractor.tmp"*) exit 0 ;;
            *"http://127.0.0.1:8085/up"*) exit 0 ;;
            *) exit 1 ;;
          esac
        SH

        result = run_deploy_entry_point(
          "scripts/deploy/pdf_extractor.rb",
          env: {"TMPDIR" => tmp_dir, "TEST_GO_META" => meta_file},
          settings: {
            "SWAY_HOST" => "pi.example.internal",
            "SWAY_STORAGE_DIR" => "/mnt/ssd/sway/storage",
            "SWAY_DEPLOY_USER" => "deploy-user"
          }
        )

        expected_banner = "\n" \
          "#############################################################################\n" \
          "deploy.sh -> Provision and deploy host sway-pdf-extractor\n" \
          "#############################################################################\n\n"

        expect(result.exit_status).to eq(0)
        expect(result.stderr).to eq("")
        expect(result.stdout).to eq(expected_banner)
        expect(Dir.children(tmp_dir)).to eq([])

        go_calls = calls_to("go")
        expect(go_calls.length).to eq(1)
        go_call = go_calls.first || raise("expected a go call")
        expect(go_call.args[0..2]).to eq(["build", "-ldflags=-s -w", "-o"])
        expect(File.realpath(File.dirname(go_call.args[3]))).to eq(File.realpath(tmp_dir))
        expect(File.basename(go_call.args[3])).to start_with("sway-pdf-extractor.")
        expect(go_call.args[4]).to eq(".")

        repo_root = File.expand_path("../../../..", __dir__.to_s)
        expected_chdir = File.realpath(File.join(repo_root, "ops", "pdf-extractor"))
        expect(File.read(meta_file)).to eq("#{expected_chdir}|0|linux|arm64")

        expected_prereq_cmd = "command -v tesseract >/dev/null 2>&1 && " \
          "command -v mutool >/dev/null 2>&1 && " \
          "test -f /usr/share/tesseract-ocr/5/tessdata/eng.traineddata && " \
          "test -f /etc/systemd/system/sway-pdf-extractor.service && " \
          "test -f /etc/systemd/system/sway-pdf-extractor.path && " \
          "test -f /etc/systemd/system/sway-pdf-extractor-restart.service && " \
          'grep -F -q "PathChanged=$HOME/bin/sway-pdf-extractor" /etc/systemd/system/sway-pdf-extractor.path && ' \
          'grep -F -q "ExecStart=$HOME/bin/sway-pdf-extractor" /etc/systemd/system/sway-pdf-extractor.service && ' \
          'grep -q "^User=100$" /etc/systemd/system/sway-pdf-extractor.service && ' \
          'grep -q "^Group=101$" /etc/systemd/system/sway-pdf-extractor.service && ' \
          'grep -q "^StartLimitIntervalSec=0$" /etc/systemd/system/sway-pdf-extractor.service && ' \
          'grep -q "^StartLimitIntervalSec=0$" /etc/systemd/system/sway-pdf-extractor.path && ' \
          'grep -q "^StartLimitIntervalSec=0$" /etc/systemd/system/sway-pdf-extractor-restart.service && ' \
          'grep -F -q \'Environment="PDF_EXTRACTOR_ALLOWED_ROOT=/mnt/ssd/sway/storage"\' /etc/systemd/system/sway-pdf-extractor.service && ' \
          "systemctl is-active --quiet sway-pdf-extractor.path && " \
          'test -d "$HOME/bin"'

        ssh_calls = calls_to("ssh")
        expect(ssh_calls.length).to eq(3)
        expect(ssh_calls[0].args).to eq([
          "-o",
          "BatchMode=yes",
          "-o",
          "ConnectTimeout=10",
          "deploy-user@pi.example.internal",
          expected_prereq_cmd
        ])
        expect(ssh_calls[1].args).to eq([
          "-o",
          "BatchMode=yes",
          "-o",
          "ConnectTimeout=10",
          "deploy-user@pi.example.internal",
          'cat > "$HOME/bin/sway-pdf-extractor.tmp" && chmod 0755 "$HOME/bin/sway-pdf-extractor.tmp" && mv -f "$HOME/bin/sway-pdf-extractor.tmp" "$HOME/bin/sway-pdf-extractor"'
        ])
        expect(ssh_calls[1].stdin).to eq("FAKE-ARM64-BINARY")
        expect(ssh_calls[2].args).to eq([
          "-o",
          "BatchMode=yes",
          "-o",
          "ConnectTimeout=10",
          "deploy-user@pi.example.internal",
          "curl -fsS --max-time 2 http://127.0.0.1:8085/up >/dev/null 2>&1"
        ])
      end
    end

    it "provisions once via admin ssh when prereqs are missing, re-checks, uploads, and passes health check" do
      Dir.mktmpdir("sway-pdf-extractor-provision") do |dir|
        tmp_dir = File.join(dir, "tmp")
        fake_home = File.join(dir, "home")
        ssh_dir = File.join(fake_home, ".ssh")
        Dir.mkdir(tmp_dir)
        Dir.mkdir(fake_home)
        Dir.mkdir(ssh_dir)

        admin_key = File.join(ssh_dir, "sway_deploy")
        File.write(admin_key, "fake-admin-key")
        provisioned_flag = File.join(dir, "provisioned")

        write_fake("go", <<~SH)
          out_path=""
          prev=""
          for arg in "$@"; do
            if [ "$prev" = "-o" ]; then
              out_path="$arg"
            fi
            prev="$arg"
          done
          printf 'ARM64-BIN' > "$out_path"
        SH

        write_fake("ssh", <<~SH)
          last="${@: -1}"
          case "$last" in
            *"command -v tesseract"*)
              [ -f "$TEST_PROVISIONED_FLAG" ] && exit 0
              exit 1
              ;;
            "cat > /tmp/sway-provision-pi.sh && chmod 0700 /tmp/sway-provision-pi.sh")
              exit 0
              ;;
            *"bash /tmp/sway-provision-pi.sh pdf-extractor"*)
              : > "$TEST_PROVISIONED_FLAG"
              exit 0
              ;;
            *"sway-pdf-extractor.tmp"*)
              exit 0
              ;;
            *"http://127.0.0.1:8085/up"*)
              exit 0
              ;;
            *)
              exit 1
              ;;
          esac
        SH

        result = run_deploy_entry_point(
          "scripts/deploy/pdf_extractor.rb",
          env: {
            "HOME" => fake_home,
            "TMPDIR" => tmp_dir,
            "TEST_PROVISIONED_FLAG" => provisioned_flag
          },
          settings: {
            "SWAY_HOST" => "pi.example.internal",
            "SWAY_STORAGE_DIR" => "/mnt/ssd/sway/storage",
            "SWAY_SSH_KEY" => "~/.ssh/deploy_key",
            "SWAY_ADMIN_USER" => "pi"
          }
        )

        expect(result.exit_status).to eq(0)
        expect(result.stderr).to eq("")
        expect(result.stdout).to include(
          "  host prerequisites missing on pi.example.internal; provisioning pdf-extractor via sudoers SSH key...\n"
        )
        expect(Dir.children(tmp_dir)).to eq([])

        ssh_calls = calls_to("ssh")
        expect(ssh_calls.length).to eq(6)

        deploy_key = File.join(fake_home, ".ssh", "deploy_key")
        expect(ssh_calls[0].args[0..8]).to eq([
          "-o",
          "BatchMode=yes",
          "-o",
          "ConnectTimeout=10",
          "-i",
          deploy_key,
          "-o",
          "IdentitiesOnly=yes",
          "kamal@pi.example.internal"
        ])

        provision_pi_path = File.expand_path("../../../../scripts/provision-pi.sh", __dir__.to_s)
        expect(ssh_calls[1].args).to eq([
          "-o",
          "ConnectTimeout=10",
          "-i",
          admin_key,
          "-o",
          "IdentitiesOnly=yes",
          "pi@pi.example.internal",
          "cat > /tmp/sway-provision-pi.sh && chmod 0700 /tmp/sway-provision-pi.sh"
        ])
        expect(ssh_calls[1].stdin.b).to eq(File.binread(provision_pi_path))

        expect(ssh_calls[2].args).to eq([
          "-t",
          "-o",
          "ConnectTimeout=10",
          "-i",
          admin_key,
          "-o",
          "IdentitiesOnly=yes",
          "pi@pi.example.internal",
          "sudo SWAY_PI_DEPLOY_USER='kamal' SWAY_PI_STORAGE_DIR='/mnt/ssd/sway/storage' bash /tmp/sway-provision-pi.sh pdf-extractor; rc=$?; rm -f /tmp/sway-provision-pi.sh; exit $rc"
        ])
        expect(ssh_calls[2].stdin).to eq("")

        expect(ssh_calls[3].args).to include("kamal@pi.example.internal")
        expect(ssh_calls[4].stdin).to eq("ARM64-BIN")
        expect(ssh_calls[5].args.last).to eq("curl -fsS --max-time 2 http://127.0.0.1:8085/up >/dev/null 2>&1")
      end
    end

    it "omits admin -i and user prefix when SWAY_ADMIN_USER is unset and admin key file is missing" do
      Dir.mktmpdir("sway-pdf-extractor-admin-defaults") do |dir|
        fake_home = File.join(dir, "home")
        Dir.mkdir(fake_home)
        provisioned_flag = File.join(dir, "provisioned")

        write_fake("go", <<~SH)
          out_path=""
          prev=""
          for arg in "$@"; do
            [ "$prev" = "-o" ] && out_path="$arg"
            prev="$arg"
          done
          printf 'BIN' > "$out_path"
        SH

        write_fake("ssh", <<~SH)
          last="${@: -1}"
          case "$last" in
            *"command -v tesseract"*)
              [ -f "$TEST_PROVISIONED_FLAG" ] && exit 0
              exit 1
              ;;
            "cat > /tmp/sway-provision-pi.sh && chmod 0700 /tmp/sway-provision-pi.sh")
              exit 0
              ;;
            *"bash /tmp/sway-provision-pi.sh pdf-extractor"*)
              : > "$TEST_PROVISIONED_FLAG"
              exit 0
              ;;
            *"sway-pdf-extractor.tmp"*|*"http://127.0.0.1:8085/up"*)
              exit 0
              ;;
            *)
              exit 1
              ;;
          esac
        SH

        result = run_deploy_entry_point(
          "scripts/deploy/pdf_extractor.rb",
          env: {"HOME" => fake_home, "TEST_PROVISIONED_FLAG" => provisioned_flag},
          settings: {
            "SWAY_HOST" => "pi.example.internal",
            "SWAY_STORAGE_DIR" => "/mnt/ssd/sway/storage"
          }
        )

        expect(result.exit_status).to eq(0)
        ssh_calls = calls_to("ssh")
        expect(ssh_calls[1].args).to eq([
          "-o",
          "ConnectTimeout=10",
          "pi.example.internal",
          "cat > /tmp/sway-provision-pi.sh && chmod 0700 /tmp/sway-provision-pi.sh"
        ])
        expect(ssh_calls[2].args).to eq([
          "-t",
          "-o",
          "ConnectTimeout=10",
          "pi.example.internal",
          "sudo SWAY_PI_DEPLOY_USER='kamal' SWAY_PI_STORAGE_DIR='/mnt/ssd/sway/storage' bash /tmp/sway-provision-pi.sh pdf-extractor; rc=$?; rm -f /tmp/sway-provision-pi.sh; exit $rc"
        ])
      end
    end

    it "exits 1 with still-missing message on stderr and cleans temp file when prereqs stay missing after provisioning" do
      Dir.mktmpdir("sway-pdf-extractor-still-missing") do |dir|
        tmp_dir = File.join(dir, "tmp")
        Dir.mkdir(tmp_dir)

        write_fake("go", <<~SH)
          out_path=""
          prev=""
          for arg in "$@"; do
            [ "$prev" = "-o" ] && out_path="$arg"
            prev="$arg"
          done
          printf 'BIN' > "$out_path"
        SH

        write_fake("ssh", <<~SH)
          last="${@: -1}"
          case "$last" in
            *"command -v tesseract"*) exit 1 ;;
            "cat > /tmp/sway-provision-pi.sh && chmod 0700 /tmp/sway-provision-pi.sh") exit 0 ;;
            *"bash /tmp/sway-provision-pi.sh pdf-extractor"*) exit 0 ;;
            *) exit 1 ;;
          esac
        SH

        result = run_deploy_entry_point(
          "scripts/deploy/pdf_extractor.rb",
          env: {"TMPDIR" => tmp_dir},
          settings: {
            "SWAY_HOST" => "pi.example.internal",
            "SWAY_STORAGE_DIR" => "/mnt/ssd/sway/storage"
          }
        )

        expect(result.exit_status).to eq(1)
        expect(result.stdout).to include(
          "  host prerequisites missing on pi.example.internal; provisioning pdf-extractor via sudoers SSH key...\n"
        )
        expect(result.stderr).to eq(
          "deploy.sh: sway-pdf-extractor host prerequisites still missing on pi.example.internal after provisioning\n"
        )
        expect(calls_to("ssh").length).to eq(4)
        expect(Dir.children(tmp_dir)).to eq([])
      end
    end

    it "re-provisions once when unhealthy, then prints systemctl status and error on stderr and exits 1 if still unhealthy" do
      Dir.mktmpdir("sway-pdf-extractor-unhealthy") do |dir|
        tmp_dir = File.join(dir, "tmp")
        Dir.mkdir(tmp_dir)

        write_fake("go", <<~SH)
          out_path=""
          prev=""
          for arg in "$@"; do
            [ "$prev" = "-o" ] && out_path="$arg"
            prev="$arg"
          done
          printf 'BIN' > "$out_path"
        SH

        write_fake("ssh", <<~SH)
          last="${@: -1}"
          case "$last" in
            *"command -v tesseract"*) exit 0 ;;
            *"sway-pdf-extractor.tmp"*) exit 0 ;;
            *"http://127.0.0.1:8085/up"*) exit 1 ;;
            "cat > /tmp/sway-provision-pi.sh && chmod 0700 /tmp/sway-provision-pi.sh") exit 0 ;;
            *"bash /tmp/sway-provision-pi.sh pdf-extractor"*) exit 0 ;;
            *"systemctl status sway-pdf-extractor.path"*)
              echo "● sway-pdf-extractor.service - Sway PDF Extractor"
              echo "   Active: failed (Result: exit-code)"
              exit 0
              ;;
            *) exit 1 ;;
          esac
        SH

        result = run_deploy_entry_point(
          "scripts/deploy/pdf_extractor.rb",
          "--poll-count",
          "2",
          "--poll-interval",
          "0",
          env: {"TMPDIR" => tmp_dir},
          settings: {
            "SWAY_HOST" => "pi.example.internal",
            "SWAY_STORAGE_DIR" => "/mnt/ssd/sway/storage"
          }
        )

        expect(result.exit_status).to eq(1)
        expect(result.stdout).to include(
          "  sway-pdf-extractor did not respond on 127.0.0.1:8085; re-provisioning and restarting via sudoers SSH key...\n"
        )
        expect(result.stderr).to eq(
          "● sway-pdf-extractor.service - Sway PDF Extractor\n" \
          "   Active: failed (Result: exit-code)\n" \
          "deploy.sh: sway-pdf-extractor failed health check at http://127.0.0.1:8085/up on pi.example.internal\n"
        )
        expect(Dir.children(tmp_dir)).to eq([])

        ssh_calls = calls_to("ssh")
        expect(ssh_calls.length).to eq(9)
        expect(ssh_calls[2].args.last).to eq("curl -fsS --max-time 2 http://127.0.0.1:8085/up >/dev/null 2>&1")
        expect(ssh_calls[3].args.last).to eq("curl -fsS --max-time 2 http://127.0.0.1:8085/up >/dev/null 2>&1")
        expect(ssh_calls[4].args.last).to eq("cat > /tmp/sway-provision-pi.sh && chmod 0700 /tmp/sway-provision-pi.sh")
        expect(ssh_calls[5].args.last).to include("bash /tmp/sway-provision-pi.sh pdf-extractor")
        expect(ssh_calls[6].args.last).to eq("curl -fsS --max-time 2 http://127.0.0.1:8085/up >/dev/null 2>&1")
        expect(ssh_calls[7].args.last).to eq("curl -fsS --max-time 2 http://127.0.0.1:8085/up >/dev/null 2>&1")
        expect(ssh_calls[8].args.last).to eq(
          "systemctl status sway-pdf-extractor.path sway-pdf-extractor-restart.service sway-pdf-extractor.service --no-pager -l 2>&1 || true"
        )
      end
    end

    it "recovers and exits 0 when re-provisioning restarts the extractor into health" do
      Dir.mktmpdir("sway-pdf-extractor-recover") do |dir|
        restarted_flag = File.join(dir, "restarted")

        write_fake("go", <<~SH)
          out_path=""
          prev=""
          for arg in "$@"; do
            [ "$prev" = "-o" ] && out_path="$arg"
            prev="$arg"
          done
          printf 'BIN' > "$out_path"
        SH

        write_fake("ssh", <<~SH)
          last="${@: -1}"
          case "$last" in
            *"command -v tesseract"*) exit 0 ;;
            *"sway-pdf-extractor.tmp"*) exit 0 ;;
            *"http://127.0.0.1:8085/up"*)
              [ -f "$TEST_RESTARTED_FLAG" ] && exit 0
              exit 1
              ;;
            "cat > /tmp/sway-provision-pi.sh && chmod 0700 /tmp/sway-provision-pi.sh") exit 0 ;;
            *"bash /tmp/sway-provision-pi.sh pdf-extractor"*)
              : > "$TEST_RESTARTED_FLAG"
              exit 0
              ;;
            *) exit 1 ;;
          esac
        SH

        result = run_deploy_entry_point(
          "scripts/deploy/pdf_extractor.rb",
          "--poll-count",
          "2",
          "--poll-interval",
          "0",
          env: {"TEST_RESTARTED_FLAG" => restarted_flag},
          settings: {
            "SWAY_HOST" => "pi.example.internal",
            "SWAY_STORAGE_DIR" => "/mnt/ssd/sway/storage"
          }
        )

        expect(result.exit_status).to eq(0)
        expect(result.stderr).to eq("")
        expect(result.stdout).to include(
          "  sway-pdf-extractor did not respond on 127.0.0.1:8085; re-provisioning and restarting via sudoers SSH key...\n"
        )
        expect(calls_to("ssh").length).to eq(7)
      end
    end

    it "exits 1, runs no ssh commands, and removes temp file when go build fails" do
      Dir.mktmpdir("sway-pdf-extractor-build-fail") do |dir|
        tmp_dir = File.join(dir, "tmp")
        Dir.mkdir(tmp_dir)

        write_fake("go", <<~SH)
          echo "go: build failed"
          exit 1
        SH
        write_fake("ssh", "exit 0")

        result = run_deploy_entry_point(
          "scripts/deploy/pdf_extractor.rb",
          env: {"TMPDIR" => tmp_dir},
          settings: {
            "SWAY_HOST" => "pi.example.internal",
            "SWAY_STORAGE_DIR" => "/mnt/ssd/sway/storage"
          }
        )

        expect(result.exit_status).to eq(1)
        expect(result.stdout).to include("go: build failed\n")
        expect(calls_to("ssh")).to be_empty
        expect(Dir.children(tmp_dir)).to eq([])
      end
    end

    it "exits 1, removes temp file, and does not poll health when binary upload fails" do
      Dir.mktmpdir("sway-pdf-extractor-upload-fail") do |dir|
        tmp_dir = File.join(dir, "tmp")
        Dir.mkdir(tmp_dir)

        write_fake("go", <<~SH)
          out_path=""
          prev=""
          for arg in "$@"; do
            [ "$prev" = "-o" ] && out_path="$arg"
            prev="$arg"
          done
          printf 'BIN' > "$out_path"
        SH

        write_fake("ssh", <<~SH)
          last="${@: -1}"
          case "$last" in
            *"command -v tesseract"*) exit 0 ;;
            *"sway-pdf-extractor.tmp"*) exit 1 ;;
            *) exit 1 ;;
          esac
        SH

        result = run_deploy_entry_point(
          "scripts/deploy/pdf_extractor.rb",
          env: {"TMPDIR" => tmp_dir},
          settings: {
            "SWAY_HOST" => "pi.example.internal",
            "SWAY_STORAGE_DIR" => "/mnt/ssd/sway/storage"
          }
        )

        expect(result.exit_status).to eq(1)
        expect(calls_to("ssh").length).to eq(2)
        expect(Dir.children(tmp_dir)).to eq([])
      end
    end

    it "prints skip line and never runs go or ssh when --target is passed" do
      write_fake("go", "exit 1")
      write_fake("ssh", "exit 1")

      result = run_deploy_entry_point(
        "scripts/deploy/pdf_extractor.rb",
        "--target",
        "spare",
        settings: {}
      )

      expected_banner = "\n" \
        "#############################################################################\n" \
        "deploy.sh -> Provision and deploy host sway-pdf-extractor\n" \
        "#############################################################################\n\n"

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq("#{expected_banner}  skipped: practice run does not deploy host sway-pdf-extractor.\n")
      expect(calls_to("go")).to be_empty
      expect(calls_to("ssh")).to be_empty
    end

    it "exits 1 with missing settings on stderr without invoking go or ssh" do
      write_fake("go", "exit 0")
      write_fake("ssh", "exit 0")

      result = run_deploy_entry_point(
        "scripts/deploy/pdf_extractor.rb",
        settings: {}
      )

      expect(result.exit_status).to eq(1)
      expect(result.stderr).to include("SWAY_HOST")
      expect(result.stderr).to include("SWAY_STORAGE_DIR")
      expect(calls_to("go")).to be_empty
      expect(calls_to("ssh")).to be_empty
    end
  end

  describe ".run" do
    it "defines the documented timeout and health polling constants" do
      expect(described_class::BUILD_TIMEOUT).to eq(300)
      expect(described_class::PREREQ_TIMEOUT).to eq(30)
      expect(described_class::PROVISION_COPY_TIMEOUT).to eq(30)
      expect(described_class::PROVISION_RUN_TIMEOUT).to eq(600)
      expect(described_class::UPLOAD_TIMEOUT).to eq(120)
      expect(described_class::HEALTH_POLL_TIMEOUT).to eq(10)
      expect(described_class::STATUS_TIMEOUT).to eq(30)
      expect(described_class::DEFAULT_HEALTH_POLLS).to eq(10)
      expect(described_class::DEFAULT_HEALTH_POLL_INTERVAL).to eq(1.0)
    end

    it "passes explicit timeouts and terminal: true on sudo provisioning to Sway::Deploy::Command" do
      allow(SwayDeployConfig).to receive(:require_values!).with("SWAY_HOST", "SWAY_STORAGE_DIR").and_return(true)
      allow(SwayDeployConfig).to receive(:fetch).with("SWAY_HOST").and_return("pi.example.internal")
      allow(SwayDeployConfig).to receive(:fetch).with("SWAY_STORAGE_DIR").and_return("/mnt/ssd/sway/storage")
      allow(SwayDeployConfig).to receive(:[]).with("SWAY_DEPLOY_USER").and_return(nil)
      allow(SwayDeployConfig).to receive(:[]).with("SWAY_SSH_KEY").and_return(nil)
      allow(SwayDeployConfig).to receive(:[]).with("SWAY_ADMIN_SSH_KEY").and_return(nil)
      allow(SwayDeployConfig).to receive(:[]).with("SWAY_ADMIN_USER").and_return("pi")

      ok = Sway::Deploy::Command::Result.new(exit_status: 0, timed_out: false, output: "")
      fail_result = Sway::Deploy::Command::Result.new(exit_status: 1, timed_out: false, output: "")
      recorded_timeouts = [] #: Array[Integer]
      recorded_terminals = [] #: Array[bool]
      recorded_echo_targets = [] #: Array[bool]
      call_index = 0

      allow(Sway::Deploy::Command).to receive(:run) do |argv, timeout: 0, terminal: false, echo_to: nil, **_rest|
        recorded_timeouts << timeout.to_i
        recorded_terminals << (terminal == true)
        recorded_echo_targets << !echo_to.nil?
        call_index += 1
        case call_index
        when 1
          out_index = argv.index("-o") || raise("expected -o in go build argv")
          File.binwrite(argv.fetch(out_index + 1).to_s, "ELF")
          ok
        when 2, 7, 8, 11, 12
          fail_result
        else
          ok
        end
      end

      out = StringIO.new
      err = StringIO.new
      status = described_class.run(poll_count: 2, poll_interval: 0, out: out, err: err)

      expect(status).to eq(1)
      expect(recorded_timeouts).to eq([300, 30, 30, 600, 30, 120, 10, 10, 30, 600, 10, 10, 30])
      expect(recorded_terminals).to eq([false, false, false, true, false, false, false, false, false, true, false, false, false])
      expect(recorded_echo_targets).to eq([true, false, false, false, false, false, false, false, false, false, false, false, false])
    end

    it "loads and runs under bare ruby without Rails" do
      extractor_rb = File.expand_path("../../../../lib/sway/deploy/pdf_extractor.rb", __dir__.to_s)
      bare_script = <<~RUBY
        require "stringio"
        require_relative #{extractor_rb.inspect}
        abort "Rails unexpectedly defined" if defined?(Rails)
        out = StringIO.new
        err = StringIO.new
        status = Sway::Deploy::PdfExtractor.run(target: "spare", out: out, err: err)
        abort "unexpected status: \#{status}" unless status == 0 && out.string.include?("skipped: practice run")
      RUBY

      _stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-e", bare_script)
      expect(status.exitstatus).to eq(0), "bare ruby failed: #{stderr}"
    end
  end
end
