# frozen_string_literal: true

require "shellwords"

module Sway
  module Deploy
    # @lat: [[deploy-flags]]
    class Arguments
      HELP_EXIT_CODE = 10

      USAGE = <<~USAGE
        Deploy Sway.

            ./scripts/deploy.sh [--target <name>] [--skip-file-upload] [--no-build] [--initial-deploy]
                                [--preflight-only] [--skip-preflight]

            --target <name>      Deploy to a practice machine instead of production.
                                 Reads config/deploy.<name>.yml layered on top of
                                 config/deploy.yml. There are no practice machines
                                 today, so this has nothing to read until you add one.
            --skip-file-upload   Do not re-upload the map and seed files to cloud
                                 storage. They rarely change and the upload is slow.
            --no-build           Do not build anything. Start the image that was
                                 already built and uploaded for this commit, instead
                                 of making a new one. Fails if there is no such image.
            --initial-deploy     Run a first-time production deploy (`kamal deploy`
                                 instead of `kamal redeploy`), boot accessories instead
                                 of rebooting them, and run `db:seed:bills` and
                                 `sway:scores:recompute_all` inside the web container
                                 (`db:seed` runs on container startup). Defaults to
                                 false.
            --preflight-only     Run the checks that come before the build, then stop.
                                 They take seconds: whether this machine's Docker and
                                 the serving machine's Docker reach the image store,
                                 and the serving machine's readiness check.
            --skip-preflight     Do not run those checks. For when one of them is wrong
                                 and you have confirmed the deploy will work anyway.
            -h, --help           Show this and stop.

        With no --target this deploys production, which is the normal case.

        A --target also SKIPS three steps that act on production, because doing them
        from a practice run would cause real damage. Each one says why at the point it
        is skipped: the release tag, the accessory restarts, and the Litestream keyfile
        push.

        --no-build is for when the build already happened: `kamal build push` earlier,
        or a deploy that got as far as uploading and then failed. It keeps the slow
        part out of a maintenance window, and it guarantees the thing being started is
        the thing that was tested, rather than a rebuild that might differ.

        It does NOT tag a release, because the release number is decided when the image
        is built and baked into it — a tag written now could name a different number
        than the one the running app reports. Tag by hand if you want one.
      USAGE

      class ParseError < StandardError
        attr_reader :include_usage

        def initialize(message, include_usage: false)
          super(message)
          @include_usage = include_usage
        end

        def include_usage?
          @include_usage
        end
      end

      class Result
        attr_reader :target, :skip_file_uploads, :no_build, :initial_deploy, :preflight_only, :skip_preflight, :help

        def initialize(
          target: "",
          skip_file_uploads: false,
          no_build: false,
          initial_deploy: false,
          preflight_only: false,
          skip_preflight: false,
          help: false
        )
          @target = target
          @skip_file_uploads = skip_file_uploads
          @no_build = no_build
          @initial_deploy = initial_deploy
          @preflight_only = preflight_only
          @skip_preflight = skip_preflight
          @help = help
        end

        def skip_file_uploads?
          @skip_file_uploads
        end

        def no_build?
          @no_build
        end

        def initial_deploy?
          @initial_deploy
        end

        def preflight_only?
          @preflight_only
        end

        def skip_preflight?
          @skip_preflight
        end

        def help?
          @help
        end

        def to_shell_assignments
          <<~SHELL
            TARGET=#{Shellwords.escape(@target)}
            SKIP_FILE_UPLOADS=#{@skip_file_uploads ? 1 : 0}
            NO_BUILD=#{@no_build ? 1 : 0}
            INITIAL_DEPLOY=#{@initial_deploy ? 1 : 0}
            PREFLIGHT_ONLY=#{@preflight_only ? 1 : 0}
            SKIP_PREFLIGHT=#{@skip_preflight ? 1 : 0}
          SHELL
        end
      end

      def self.parse(argv)
        new(argv).parse
      end

      def initialize(argv)
        @argv = argv.map(&:to_s)
      end

      def parse
        target = ""
        skip_file_uploads = false
        no_build = false
        initial_deploy = false
        preflight_only = false
        skip_preflight = false

        index = 0
        while index < @argv.length
          arg = @argv.fetch(index)

          case arg
          when "--target"
            target = require_target_value(@argv[index + 1], "--target spare")
            index += 2
          when /\A--target=/
            target = require_target_value(arg.delete_prefix("--target="), "--target=spare")
            index += 1
          when "--skip-file-upload", "--skip-file-uploads"
            skip_file_uploads = true
            index += 1
          when "--no-build"
            no_build = true
            index += 1
          when "--preflight-only"
            preflight_only = true
            index += 1
          when "--skip-preflight"
            skip_preflight = true
            index += 1
          when "--initial-deploy"
            initial_deploy = true
            index += 1
          when /\A--initial-deploy=/
            initial_deploy = parse_initial_deploy_value(arg.delete_prefix("--initial-deploy="))
            index += 1
          when "-h", "--help"
            return Result.new(help: true)
          else
            raise ParseError.new("deploy.sh: unknown argument '#{arg}'", include_usage: true)
          end
        end

        Result.new(
          target: target,
          skip_file_uploads: skip_file_uploads,
          no_build: no_build,
          initial_deploy: initial_deploy,
          preflight_only: preflight_only,
          skip_preflight: skip_preflight
        )
      end

      private_class_method :new

      private

      def require_target_value(value, example)
        if value
          return value unless value.empty?
        end

        raise ParseError, "deploy.sh: --target needs a name, e.g. #{example}"
      end

      def parse_initial_deploy_value(value)
        case value
        when "1", "true"
          true
        when "0", "false"
          false
        else
          raise ParseError, "deploy.sh: --initial-deploy expects true or false (got '#{value}')"
        end
      end
    end
  end
end
