# frozen_string_literal: true

require_relative "command"

module Sway
  module Deploy
    # @lat: [[deploy-rehearsal#Why a practice run and --no-build write no release tag]]
    class ReleaseTag
      TAG_TIMEOUT = 30
      PUSH_TIMEOUT = 120
      BANNER_RULE = "#############################################################################"
      SKIP_BANNER = "\n" \
        "#{BANNER_RULE}\n" \
        "deploy.sh -> No release tag: --no-build did not create this image.\n" \
        "#{BANNER_RULE}\n" \
        "  The release number is inside the image already. Tag by hand if you want\n" \
        "  one, using the number the app reports on /version.\n" \
        "\n"

      def self.run(
        no_build: false,
        release_version: nil,
        release_sha: nil,
        deployed_at: nil,
        out: $stdout,
        err: $stderr,
        tag_timeout: TAG_TIMEOUT,
        push_timeout: PUSH_TIMEOUT,
        chdir: nil
      )
        new(
          no_build: no_build,
          release_version: release_version,
          release_sha: release_sha,
          deployed_at: deployed_at,
          out: out,
          err: err,
          tag_timeout: tag_timeout,
          push_timeout: push_timeout,
          chdir: chdir
        ).run
      end

      def initialize(
        no_build: false,
        release_version: nil,
        release_sha: nil,
        deployed_at: nil,
        out: $stdout,
        err: $stderr,
        tag_timeout: TAG_TIMEOUT,
        push_timeout: PUSH_TIMEOUT,
        chdir: nil
      )
        @no_build = no_build
        @release_version = release_version
        @release_sha = release_sha
        @deployed_at = deployed_at
        @out = out
        @err = err
        @tag_timeout = tag_timeout
        @push_timeout = push_timeout
        @chdir = chdir
      end

      def run
        if @no_build
          @out.write(SKIP_BANNER)
          return 0
        end

        version = (@release_version || ENV["SWAY_RELEASE_VERSION"]).to_s
        sha = (@release_sha || ENV["SWAY_RELEASE_SHA"]).to_s
        at = (@deployed_at || ENV["SWAY_DEPLOYED_AT"]).to_s

        missing = missing_metadata(version: version, sha: sha, at: at)
        unless missing.empty?
          @err.write("deploy.sh -> Missing release metadata: #{missing.join(", ")}\n")
          return 1
        end

        tag_name = "release-#{version}"
        @out.write(tag_banner(tag_name))

        tag_result = run_git(
          ["git", "tag", "-a", tag_name, sha, "-m", "Release #{version} — #{at} — #{sha}"],
          timeout: @tag_timeout
        )
        return failure_exit_status(tag_result) unless tag_result.success?

        push_result = run_git(
          ["git", "push", "origin", tag_name],
          timeout: @push_timeout
        )
        return 0 if push_result.success?

        failure_exit_status(push_result)
      end

      private_class_method :new

      private

      def missing_metadata(version:, sha:, at:)
        missing = [] #: Array[String]
        missing << "SWAY_RELEASE_VERSION" if version.empty?
        missing << "SWAY_RELEASE_SHA" if sha.empty?
        missing << "SWAY_DEPLOYED_AT" if at.empty?
        missing
      end

      def tag_banner(tag_name)
        "\n" \
          "#{BANNER_RULE}\n" \
          "deploy.sh -> Tag #{tag_name} and push\n" \
          "#{BANNER_RULE}\n" \
          "\n"
      end

      def run_git(argv, timeout:)
        Command.run(argv, timeout: timeout, chdir: @chdir, echo_to: @out)
      rescue Errno::ENOENT, Errno::EACCES => e
        @err.write("#{e.message}\n")
        Command::Result.new(exit_status: 127, timed_out: false, output: e.message)
      end

      def failure_exit_status(result)
        status = result.exit_status
        return 1 if status.nil? || status == 0

        status
      end
    end
  end
end
