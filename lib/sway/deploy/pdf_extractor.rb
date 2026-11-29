# frozen_string_literal: true

require "tempfile"
require_relative "command"
require_relative "../../sway_deploy_config"

module Sway
  module Deploy
    # @lat: [[deploy-configuration#What the deploy file decides#Why PDF_EXTRACTOR_URL points at the host extractor port]]
    class PdfExtractor
      BUILD_TIMEOUT = 300
      PREREQ_TIMEOUT = 30
      PROVISION_COPY_TIMEOUT = 30
      PROVISION_RUN_TIMEOUT = 600
      UPLOAD_TIMEOUT = 120
      HEALTH_POLL_TIMEOUT = 10
      STATUS_TIMEOUT = 30
      DEFAULT_HEALTH_POLLS = 10
      DEFAULT_HEALTH_POLL_INTERVAL = 1.0

      DEFAULT_REPO_ROOT = File.expand_path("../../..", __dir__.to_s)
      DEFAULT_DEPLOY_USER = "kamal"
      SSH_CONNECT_TIMEOUT = 10
      BANNER = "\n" \
        "#############################################################################\n" \
        "deploy.sh -> Provision and deploy host sway-pdf-extractor\n" \
        "#############################################################################\n\n"
      PROVISION_COPY_COMMAND = "cat > /tmp/sway-provision-pi.sh && chmod 0700 /tmp/sway-provision-pi.sh"
      UPLOAD_COMMAND = 'cat > "$HOME/bin/sway-pdf-extractor.tmp" && chmod 0755 "$HOME/bin/sway-pdf-extractor.tmp" && mv -f "$HOME/bin/sway-pdf-extractor.tmp" "$HOME/bin/sway-pdf-extractor"'
      HEALTH_CHECK_COMMAND = "curl -fsS --max-time 2 http://127.0.0.1:8085/up >/dev/null 2>&1"
      STATUS_COMMAND = "systemctl status sway-pdf-extractor.path sway-pdf-extractor-restart.service sway-pdf-extractor.service --no-pager -l 2>&1 || true"

      def self.run(
        target: nil,
        poll_count: DEFAULT_HEALTH_POLLS,
        poll_interval: DEFAULT_HEALTH_POLL_INTERVAL,
        out: $stdout,
        err: $stderr,
        repo_root: DEFAULT_REPO_ROOT
      )
        new(
          target: target,
          poll_count: poll_count,
          poll_interval: poll_interval,
          out: out,
          err: err,
          repo_root: repo_root
        ).run
      end

      def initialize(
        target: nil,
        poll_count: DEFAULT_HEALTH_POLLS,
        poll_interval: DEFAULT_HEALTH_POLL_INTERVAL,
        out: $stdout,
        err: $stderr,
        repo_root: DEFAULT_REPO_ROOT
      )
        raise ArgumentError, "poll_count must be a positive Integer" unless poll_count.is_a?(Integer) && poll_count > 0
        raise ArgumentError, "poll_interval must be a non-negative Numeric" unless valid_non_negative_numeric?(poll_interval)

        @target = target
        @poll_count = poll_count
        @poll_interval = poll_interval
        @out = out
        @err = err
        @repo_root = repo_root
      end

      def run
        @out.write(BANNER)

        if skip?
          @out.write("  skipped: practice run does not deploy host sway-pdf-extractor.\n")
          return 0
        end

        SwayDeployConfig.require_values!("SWAY_HOST", "SWAY_STORAGE_DIR")
        host = SwayDeployConfig.fetch("SWAY_HOST")
        storage_dir = SwayDeployConfig.fetch("SWAY_STORAGE_DIR")
        deploy_user = resolve_deploy_user
        ssh_opts = build_deploy_ssh_opts
        deploy_target = "#{deploy_user}@#{host}"
        admin_ssh_opts = build_admin_ssh_opts
        admin_host = resolve_admin_host(host)

        deployed = deploy_binary(
          host: host,
          storage_dir: storage_dir,
          deploy_user: deploy_user,
          ssh_opts: ssh_opts,
          deploy_target: deploy_target,
          admin_ssh_opts: admin_ssh_opts,
          admin_host: admin_host
        )
        return 1 unless deployed

        verify_health(
          host: host,
          storage_dir: storage_dir,
          deploy_user: deploy_user,
          ssh_opts: ssh_opts,
          deploy_target: deploy_target,
          admin_ssh_opts: admin_ssh_opts,
          admin_host: admin_host
        )
      end

      private

      def skip?
        target = @target
        !target.nil? && !target.strip.empty?
      end

      def valid_non_negative_numeric?(value)
        return false unless value.is_a?(Numeric) && !value.is_a?(Complex) && value >= 0

        seconds = Float(value)
        !seconds.nil? && seconds.finite?
      end

      def resolve_deploy_user
        raw_user = SwayDeployConfig["SWAY_DEPLOY_USER"]
        return DEFAULT_DEPLOY_USER if raw_user.nil? || raw_user.strip.empty?

        raw_user
      end

      def resolve_admin_host(host)
        raw_user = SwayDeployConfig["SWAY_ADMIN_USER"]
        return host if raw_user.nil? || raw_user.strip.empty?

        "#{raw_user}@#{host}"
      end

      def build_deploy_ssh_opts
        opts = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=#{SSH_CONNECT_TIMEOUT}"]
        ssh_key = SwayDeployConfig["SWAY_SSH_KEY"]
        return opts if ssh_key.nil? || ssh_key.strip.empty?

        opts.push("-i", File.expand_path(ssh_key), "-o", "IdentitiesOnly=yes")
      end

      def build_admin_ssh_opts
        opts = ["-o", "ConnectTimeout=#{SSH_CONNECT_TIMEOUT}"]
        expanded_key = File.expand_path(resolve_admin_ssh_key)
        opts.push("-i", expanded_key, "-o", "IdentitiesOnly=yes") if File.file?(expanded_key)
        opts
      end

      def resolve_admin_ssh_key
        raw_key = SwayDeployConfig["SWAY_ADMIN_SSH_KEY"]
        return "#{ENV.fetch("HOME", "")}/.ssh/sway_deploy" if raw_key.nil? || raw_key.strip.empty?

        raw_key
      end

      def deploy_binary(host:, storage_dir:, deploy_user:, ssh_opts:, deploy_target:, admin_ssh_opts:, admin_host:)
        tmp_binary = create_temp_binary
        return false unless build_binary(tmp_binary)

        unless check_prereqs(ssh_opts: ssh_opts, deploy_target: deploy_target, storage_dir: storage_dir)
          @out.write("  host prerequisites missing on #{host}; provisioning pdf-extractor via sudoers SSH key...\n")
          provisioned = provision_host(
            admin_ssh_opts: admin_ssh_opts,
            admin_host: admin_host,
            deploy_user: deploy_user,
            storage_dir: storage_dir
          )
          return false unless provisioned

          unless check_prereqs(ssh_opts: ssh_opts, deploy_target: deploy_target, storage_dir: storage_dir)
            @err.write("deploy.sh: sway-pdf-extractor host prerequisites still missing on #{host} after provisioning\n")
            return false
          end
        end

        upload_binary(ssh_opts: ssh_opts, deploy_target: deploy_target, tmp_binary: tmp_binary)
      ensure
        remove_temp_file(tmp_binary)
      end

      def create_temp_binary
        tmp_file = Tempfile.create(["sway-pdf-extractor.", ""])
        path = tmp_file.path
        tmp_file.close
        path
      end

      def remove_temp_file(path)
        return if path.nil? || !File.exist?(path)

        File.delete(path)
      rescue Errno::ENOENT
        nil
      end

      def build_binary(tmp_binary)
        Command.run(
          ["go", "build", "-ldflags=-s -w", "-o", tmp_binary, "."],
          timeout: BUILD_TIMEOUT,
          env: {"CGO_ENABLED" => "0", "GOOS" => "linux", "GOARCH" => "arm64"},
          chdir: File.join(@repo_root, "ops", "pdf-extractor"),
          echo_to: @out
        ).success?
      rescue Errno::ENOENT => e
        @err.write("#{e.message}\n")
        false
      end

      def check_prereqs(ssh_opts:, deploy_target:, storage_dir:)
        Command.run(
          ["ssh", *ssh_opts, deploy_target, prereq_check_command(storage_dir)],
          timeout: PREREQ_TIMEOUT
        ).success?
      rescue Errno::ENOENT => e
        @err.write("#{e.message}\n")
        false
      end

      def provision_host(admin_ssh_opts:, admin_host:, deploy_user:, storage_dir:)
        provision_pi_path = File.join(@repo_root, "scripts", "provision-pi.sh")
        copy_result = Command.run(
          ["ssh", *admin_ssh_opts, admin_host, PROVISION_COPY_COMMAND],
          timeout: PROVISION_COPY_TIMEOUT,
          stdin: File.binread(provision_pi_path)
        )
        unless copy_result.success?
          @err.write(copy_result.output) unless copy_result.output.empty?
          return false
        end

        run_command = "sudo SWAY_PI_DEPLOY_USER='#{deploy_user}' SWAY_PI_STORAGE_DIR='#{storage_dir}' " \
          "bash /tmp/sway-provision-pi.sh pdf-extractor; rc=$?; rm -f /tmp/sway-provision-pi.sh; exit $rc"
        Command.run(
          ["ssh", "-t", *admin_ssh_opts, admin_host, run_command],
          timeout: PROVISION_RUN_TIMEOUT,
          terminal: true
        ).success?
      rescue Errno::ENOENT => e
        @err.write("#{e.message}\n")
        false
      end

      def upload_binary(ssh_opts:, deploy_target:, tmp_binary:)
        result = Command.run(
          ["ssh", *ssh_opts, deploy_target, UPLOAD_COMMAND],
          timeout: UPLOAD_TIMEOUT,
          stdin: File.binread(tmp_binary)
        )
        return true if result.success?

        @err.write(result.output) unless result.output.empty?
        false
      rescue Errno::ENOENT => e
        @err.write("#{e.message}\n")
        false
      end

      def verify_health(host:, storage_dir:, deploy_user:, ssh_opts:, deploy_target:, admin_ssh_opts:, admin_host:)
        healthy = wait_for_health(ssh_opts: ssh_opts, deploy_target: deploy_target)
        unless healthy
          @out.write("  sway-pdf-extractor did not respond on 127.0.0.1:8085; re-provisioning and restarting via sudoers SSH key...\n")
          if provision_host(
            admin_ssh_opts: admin_ssh_opts,
            admin_host: admin_host,
            deploy_user: deploy_user,
            storage_dir: storage_dir
          )
            healthy = wait_for_health(ssh_opts: ssh_opts, deploy_target: deploy_target)
          end
        end

        return 0 if healthy

        status_result = Command.run(
          ["ssh", *ssh_opts, deploy_target, STATUS_COMMAND],
          timeout: STATUS_TIMEOUT
        )
        @err.write(status_result.output) unless status_result.output.empty?
        @err.write("deploy.sh: sway-pdf-extractor failed health check at http://127.0.0.1:8085/up on #{host}\n")
        1
      end

      def wait_for_health(ssh_opts:, deploy_target:)
        @poll_count.times do |attempt|
          result = Command.run(
            ["ssh", *ssh_opts, deploy_target, HEALTH_CHECK_COMMAND],
            timeout: HEALTH_POLL_TIMEOUT
          )
          return true if result.success?

          sleep(@poll_interval) if @poll_interval.positive? && attempt < @poll_count - 1
        end
        false
      rescue Errno::ENOENT => e
        @err.write("#{e.message}\n")
        false
      end

      def prereq_check_command(storage_dir)
        "command -v tesseract >/dev/null 2>&1 && " \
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
          "grep -F -q 'Environment=\"PDF_EXTRACTOR_ALLOWED_ROOT=#{storage_dir}\"' /etc/systemd/system/sway-pdf-extractor.service && " \
          "systemctl is-active --quiet sway-pdf-extractor.path && " \
          'test -d "$HOME/bin"'
      end
    end
  end
end
