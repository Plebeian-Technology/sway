# frozen_string_literal: true

require_relative "command"

module Sway
  module Deploy
    # @lat: [[deploy-preflight#What the preflight checks]]
    class ReleaseStateNotes
      DEFAULT_TIMEOUT = 10

      def self.run(out: $stdout, timeout: DEFAULT_TIMEOUT, chdir: nil)
        new(out: out, timeout: timeout, chdir: chdir).run
      end

      def initialize(out: $stdout, timeout: DEFAULT_TIMEOUT, chdir: nil)
        @out = out
        @timeout = timeout
        @chdir = chdir
        @short_sha = nil #: String?
      end

      def run
        if uncommitted_changes?
          @out.write("  note  uncommitted changes will ship under release #{short_sha}, which does not contain them\n")
        end
        unless on_upstream_branch?
          @out.write("  note  #{short_sha} is not on its upstream branch yet\n")
        end
        0
      end

      private

      def uncommitted_changes?
        result = run_git(["status", "--porcelain", "--untracked-files=no"])
        result.success? && !result.output.strip.empty?
      end

      def on_upstream_branch?
        run_git(["merge-base", "--is-ancestor", "HEAD", "@{upstream}"]).success?
      end

      def short_sha
        @short_sha ||= fetch_short_sha
      end

      def fetch_short_sha
        result = run_git(["rev-parse", "--short", "HEAD"])
        result.success? ? result.output.strip : ""
      end

      def run_git(args)
        Command.run(["git", *args], timeout: @timeout, chdir: @chdir)
      end
    end
  end
end
