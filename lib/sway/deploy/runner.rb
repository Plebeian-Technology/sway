# frozen_string_literal: true

require_relative "../../sway_deploy_config"
require_relative "accessories"
require_relative "arguments"
require_relative "bundle_install"
require_relative "file_upload"
require_relative "first_deploy_seed"
require_relative "image_builder"
require_relative "kamal_deploy"
require_relative "kamal_env"
require_relative "legislation_proxy_image"
require_relative "litestream_key"
require_relative "pdf_extractor"
require_relative "pipeline_guard"
require_relative "practice_guard"
require_relative "preflight"
require_relative "release_metadata"
require_relative "release_tag"
require_relative "required_values"
require_relative "run_time_report"
require_relative "secrets_unlock"
require_relative "tailscale"
require_relative "tailscale_mesh_ip"
require_relative "target_check"

module Sway
  module Deploy
    # @lat: [[system-shape#Deployment#Deploy step order]]
    class Runner
      BORDER = "#" * 77
      DEFAULT_REPO_ROOT = File.expand_path("../../..", __dir__.to_s)
      KAMAL_DEPLOY_BANNER = "\n#{BORDER}\ndeploy.sh -> Kamal Deploy.\n#{BORDER}\n\n"
      PRACTICE_FINISHED_BANNER = "\n#{BORDER}\ndeploy.sh -> Practice run finished. No tag, no accessory restarts.\n#{BORDER}\n\n"
      SKIP_PREFLIGHT_LINE = "deploy.sh -> --skip-preflight: not checking connections before the build.\n"

      def self.run(
        argv = ARGV,
        repo_root: DEFAULT_REPO_ROOT,
        out: $stdout,
        err: $stderr,
        resolver_cmd: nil,
        digest_script: nil,
        litestream_script: nil,
        poll_count: PdfExtractor::DEFAULT_HEALTH_POLLS,
        poll_interval: PdfExtractor::DEFAULT_HEALTH_POLL_INTERVAL,
        macos_app_path: Tailscale::DEFAULT_MACOS_APP_PATH,
        secrets_helper_path: nil,
        now: nil
      )
        new(
          argv,
          repo_root: repo_root,
          out: out,
          err: err,
          resolver_cmd: resolver_cmd,
          digest_script: digest_script,
          litestream_script: litestream_script,
          poll_count: poll_count,
          poll_interval: poll_interval,
          macos_app_path: macos_app_path,
          secrets_helper_path: secrets_helper_path,
          now: now
        ).run
      end

      def initialize(
        argv = ARGV,
        repo_root: DEFAULT_REPO_ROOT,
        out: $stdout,
        err: $stderr,
        resolver_cmd: nil,
        digest_script: nil,
        litestream_script: nil,
        poll_count: PdfExtractor::DEFAULT_HEALTH_POLLS,
        poll_interval: PdfExtractor::DEFAULT_HEALTH_POLL_INTERVAL,
        macos_app_path: Tailscale::DEFAULT_MACOS_APP_PATH,
        secrets_helper_path: nil,
        now: nil
      )
        @argv = argv
        @repo_root = repo_root
        @out = out
        @err = err
        @resolver_cmd = resolver_cmd
        @digest_script = digest_script
        @litestream_script = litestream_script
        @poll_count = poll_count
        @poll_interval = poll_interval
        @macos_app_path = macos_app_path
        @secrets_helper_path = secrets_helper_path
        @now = now
      end

      def run
        args = Arguments.parse(@argv)
        if args.help?
          @out.write(Arguments::USAGE)
          return 0
        end

        pre_rc = run_pre_report_checks(args)
        return pre_rc if pre_rc != 0

        run_with_time_report(args)
      rescue Arguments::ParseError => e
        @err.write("#{e.message}\n")
        @err.write("\n#{Arguments::USAGE}") if e.include_usage?
        1
      end

      private

      def run_pre_report_checks(args)
        required_rc = RequiredValues.run(root: @repo_root, err: @err)
        return required_rc if required_rc != 0

        target_rc = TargetCheck.run(args.target, config_dir: File.join(@repo_root, "config"), err: @err)
        return target_rc if target_rc != 0

        guard_rc = PracticeGuard.run(args.target, out: @out, err: @err)
        return guard_rc if guard_rc != 0

        0
      end

      def run_with_time_report(args)
        started_time = current_time
        started_at = started_time.strftime("%Y-%m-%dT%H:%M:%SZ")
        started_epoch = started_time.to_i
        exit_code = 1

        begin
          exit_code = execute_pipeline(args)
        rescue SwayDeployConfig::MissingValue => e
          message = e.message
          @err.write(message.end_with?("\n") ? message : "#{message}\n")
          exit_code = 1
        ensure
          RunTimeReport.run(
            started_at: started_at,
            started_epoch: started_epoch,
            exit_code: exit_code,
            out: @out,
            now: current_time
          )
        end

        exit_code
      end

      def execute_pipeline(args)
        warn_tailscale_if_inactive
        return 1 unless load_kamal_env

        unlock_rc = unlock_secrets
        return unlock_rc if unlock_rc != 0

        preflight_rc = run_preflight(args)
        return preflight_rc if preflight_rc != 0
        return 0 if args.preflight_only?

        approved = nil
        if args.target.empty? && !args.initial_deploy?
          approved = PipelineGuard.new(out: @err).confirm
          return 1 unless approved
        end

        bundle_rc = BundleInstall.run(out: @out)
        return bundle_rc if bundle_rc != 0

        upload_rc = FileUpload.run(skip: args.skip_file_uploads?, out: @out, repo_root: @repo_root)
        return upload_rc if upload_rc != 0

        meta_rc = export_release_metadata(args)
        return meta_rc if meta_rc != 0

        litestream_rc = LitestreamKey.run(target: args.target, out: @out, script_path: resolved_litestream_script)
        return litestream_rc if litestream_rc != 0

        extractor_rc = PdfExtractor.run(
          target: args.target,
          poll_count: @poll_count,
          poll_interval: @poll_interval,
          out: @out,
          err: @err,
          repo_root: @repo_root
        )
        return extractor_rc if extractor_rc != 0

        export_tailscale_mesh_ip(args)

        @out.write(KAMAL_DEPLOY_BANNER)

        builder_rc = ImageBuilder.run(out: @out)
        return builder_rc if builder_rc != 0

        if args.target.empty?
          proxy_rc = LegislationProxyImage.run(no_build: args.no_build?, out: @out)
          return proxy_rc if proxy_rc != 0
        end

        kamal_result = KamalDeploy.run(
          env: {"SWAY_APPROVED_PIPELINES" => approved},
          target: args.target,
          initial_deploy: args.initial_deploy?,
          no_build: args.no_build?,
          out: @out,
          err: @err
        )
        return 1 unless kamal_result.success?

        unless args.target.empty?
          @out.write(PRACTICE_FINISHED_BANNER)
          return 0
        end

        tag_rc = ReleaseTag.run(no_build: args.no_build?, out: @out, err: @err, chdir: @repo_root)
        return tag_rc if tag_rc != 0

        accessories_rc = Accessories.run(
          initial_deploy: args.initial_deploy?,
          out: @out,
          deploy_config_path: File.join(@repo_root, "config", "deploy.yml")
        )
        return accessories_rc if accessories_rc != 0

        if args.initial_deploy?
          seed_rc = FirstDeploySeed.run(out: @out)
          return seed_rc if seed_rc != 0
        end

        0
      end

      def warn_tailscale_if_inactive
        Tailscale.warn_if_inactive(err: @err, macos_app_path: @macos_app_path)
      rescue
        nil
      end

      def load_kamal_env
        KamalEnv.parse(File.join(@repo_root, ".env.kamal")).each do |key, value|
          raise ArgumentError, "Invalid environment variable name: #{key.inspect}" unless KamalEnv::VALID_KEY_PATTERN.match?(key)

          ENV[key] = value
        end
        true
      rescue SystemCallError, ArgumentError => e
        @err.write("kamal_env: #{e.message}\n")
        false
      end

      def unlock_secrets
        unlock = SecretsUnlock.run(secrets_helper_path: resolved_secrets_helper_path)
        unless unlock.success?
          status = unlock.exit_status
          return (status != 0) ? status : 1
        end

        session = unlock.session
        ENV["BW_SESSION"] = session if session
        0
      end

      def run_preflight(args)
        if args.skip_preflight? && !args.preflight_only?
          @out.write(SKIP_PREFLIGHT_LINE)
          0
        else
          Preflight.run(
            target: args.target,
            initial_deploy: args.initial_deploy?,
            out: @out,
            err: @err,
            resolver_cmd: @resolver_cmd
          )
        end
      end

      def export_release_metadata(args)
        meta = ReleaseMetadata.run(
          no_build: args.no_build?,
          digest_script: resolved_digest_script,
          now: current_time,
          err: @err
        )
        unless meta.success?
          status = meta.exit_status
          return (status != 0) ? status : 1
        end

        meta.env_exports.each { |key, value| ENV[key] = value }
        0
      end

      def export_tailscale_mesh_ip(args)
        mesh = TailscaleMeshIp.run(
          target: args.target,
          macos_app_path: @macos_app_path,
          err: @err
        )
        mesh_ip = mesh.tailscale_ip
        ENV["SWAY_TAILSCALE_IP"] = mesh_ip if mesh_ip
      end

      def resolved_digest_script
        @digest_script || File.join(@repo_root, "scripts", "uncommitted_digest.sh")
      end

      def resolved_litestream_script
        @litestream_script || File.join(@repo_root, "scripts", "provision-litestream-key.sh")
      end

      def resolved_secrets_helper_path
        @secrets_helper_path || File.join(@repo_root, "scripts", "lib", "secrets.sh")
      end

      def current_time
        now = @now
        now ? now.utc : Time.now.utc
      end
    end
  end
end
