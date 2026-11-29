# frozen_string_literal: true

require "shellwords"
require_relative "command"

module Sway
  module Deploy
    # @lat: [[release-metadata-values#Where the values come from]]
    class ReleaseMetadata
      FETCH_TIMEOUT = 60
      GIT_TIMEOUT = 15
      DIGEST_TIMEOUT = 30
      DEFAULT_DIGEST_SCRIPT = File.expand_path("../../../scripts/uncommitted_digest.sh", __dir__.to_s)
      BANNER = <<~BANNER

        #############################################################################
        deploy.sh -> Compute release metadata (SWAY release tracking)
        #############################################################################

      BANNER

      class Result
        attr_reader :exit_status, :release_version, :release_sha, :previous_sha, :deployed_at, :uncommitted_digest

        def initialize(
          exit_status:,
          release_version: nil,
          release_sha: nil,
          previous_sha: nil,
          deployed_at: nil,
          uncommitted_digest: nil
        )
          @exit_status = exit_status
          @release_version = release_version
          @release_sha = release_sha
          @previous_sha = previous_sha
          @deployed_at = deployed_at
          @uncommitted_digest = uncommitted_digest
        end

        def success?
          @exit_status == 0
        end

        def skipped?
          @release_version.nil?
        end

        def env_exports
          version = @release_version
          sha = @release_sha
          prev_sha = @previous_sha
          deployed = @deployed_at
          digest = @uncommitted_digest
          return {} if version.nil? || sha.nil? || prev_sha.nil? || deployed.nil? || digest.nil?

          {
            "SWAY_RELEASE_VERSION" => version,
            "SWAY_RELEASE_SHA" => sha,
            "SWAY_PREVIOUS_SHA" => prev_sha,
            "SWAY_DEPLOYED_AT" => deployed,
            "SWAY_UNCOMMITTED_DIGEST" => digest
          }
        end

        def to_shell_assignments
          env_exports.map { |key, value| "#{key}=#{Shellwords.escape(value)}\n" }.join
        end
      end

      def self.run(
        no_build: false,
        digest_script: DEFAULT_DIGEST_SCRIPT,
        now: Time.now.utc,
        fetch_timeout: FETCH_TIMEOUT,
        git_timeout: GIT_TIMEOUT,
        digest_timeout: DIGEST_TIMEOUT,
        err: $stderr
      )
        new(
          no_build: no_build,
          digest_script: digest_script,
          now: now,
          fetch_timeout: fetch_timeout,
          git_timeout: git_timeout,
          digest_timeout: digest_timeout,
          err: err
        ).run
      end

      def initialize(
        no_build: false,
        digest_script: DEFAULT_DIGEST_SCRIPT,
        now: Time.now.utc,
        fetch_timeout: FETCH_TIMEOUT,
        git_timeout: GIT_TIMEOUT,
        digest_timeout: DIGEST_TIMEOUT,
        err: $stderr
      )
        raise ArgumentError, "fetch_timeout must be a non-negative Numeric" unless valid_timeout?(fetch_timeout)
        raise ArgumentError, "git_timeout must be a non-negative Numeric" unless valid_timeout?(git_timeout)
        raise ArgumentError, "digest_timeout must be a non-negative Numeric" unless valid_timeout?(digest_timeout)

        @no_build = no_build
        @digest_script = digest_script
        @now = now
        @fetch_timeout = fetch_timeout
        @git_timeout = git_timeout
        @digest_timeout = digest_timeout
        @err = err
      end

      def run
        @err.write(BANNER)

        if @no_build
          @err.write("  skipped: --no-build starts an image that already exists, and its\n")
          @err.write("           release numbers were decided when it was built.\n")
          return Result.new(exit_status: 0)
        end

        fetch_tags

        tag_result = run_command(["git", "tag", "--list", "release-*", "--sort=-v:refname"], timeout: @git_timeout)
        return failure_result("git tag --list failed", tag_result) unless tag_result&.success?

        prev_tag = tag_result.output.scrub.lines(chomp: true).map(&:strip).find { |line| !line.empty? }
        if prev_tag
          prev_version = prev_tag.delete_prefix("release-").to_i
          rev_list_result = run_command(["git", "rev-list", "-n", "1", prev_tag], timeout: @git_timeout)
          return failure_result("git rev-list failed", rev_list_result) unless rev_list_result&.success?

          prev_sha = rev_list_result.output.scrub.strip
        else
          prev_version = 0
          prev_sha = ""
        end

        release_version = (prev_version + 1).to_s

        head_result = run_command(["git", "rev-parse", "HEAD"], timeout: @git_timeout)
        return failure_result("git rev-parse HEAD failed", head_result) unless head_result&.success?

        release_sha = head_result.output.scrub.strip
        deployed_at = @now.utc.strftime("%Y-%m-%dT%H:%M:%SZ")

        # @lat: [[system-shape#Deployment#The release fingerprint never runs a diff converter]]
        digest_result = run_command([@digest_script], timeout: @digest_timeout)
        return failure_result("#{@digest_script} failed", digest_result) unless digest_result&.success?

        uncommitted_digest = digest_result.output.scrub.strip

        write_summary(
          release_version: release_version,
          prev_tag: prev_tag,
          release_sha: release_sha,
          prev_sha: prev_sha,
          deployed_at: deployed_at,
          uncommitted_digest: uncommitted_digest
        )

        Result.new(
          exit_status: 0,
          release_version: release_version,
          release_sha: release_sha,
          previous_sha: prev_sha,
          deployed_at: deployed_at,
          uncommitted_digest: uncommitted_digest
        )
      end

      private

      def valid_timeout?(value)
        return false unless value.is_a?(Numeric) && !value.is_a?(Complex) && value >= 0

        seconds = Float(value)
        !seconds.nil? && seconds.finite?
      end

      def fetch_tags
        Command.run(["git", "fetch", "--tags", "--quiet"], timeout: @fetch_timeout)
      rescue Errno::ENOENT, Errno::EACCES
        nil
      end

      def run_command(argv, timeout:)
        Command.run(argv, timeout: timeout)
      rescue Errno::ENOENT, Errno::EACCES => e
        @err.write("  error: #{e.message}\n")
        nil
      end

      def failure_result(context, command_result)
        if command_result
          detail = command_result.timed_out? ? "timed out" : "exit #{command_result.exit_status}"
          output = command_result.output.scrub.strip
          message = output.empty? ? "#{context} (#{detail})" : "#{context} (#{detail}): #{output}"
          @err.write("  error: #{message}\n")
        end

        Result.new(exit_status: 1)
      end

      def write_summary(release_version:, prev_tag:, release_sha:, prev_sha:, deployed_at:, uncommitted_digest:)
        @err.write("  release version : #{release_version} (previous tag: #{prev_tag || "<none>"})\n")
        @err.write("  current sha     : #{release_sha}\n")
        @err.write("  previous sha    : #{prev_sha.empty? ? "<none>" : prev_sha}\n")
        @err.write("  deployed at     : #{deployed_at}\n")
        if uncommitted_digest.empty?
          @err.write("  working tree    : clean\n")
        else
          @err.write("  working tree    : DIRTY (uncommitted digest #{uncommitted_digest})\n")
          @err.write("                    this image cannot be rebuilt from the commit above\n")
        end
      end
    end
  end
end
