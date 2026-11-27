# frozen_string_literal: true

require "stringio"
require_relative "image_store_probe"
require_relative "name_lookup_note"
require_relative "release_state_notes"
require_relative "serving_machine_readiness"

module Sway
  module Deploy
    # @lat: [[deploy-preflight#Why the checks run before the build]]
    class Preflight
      BANNER = "\n" \
        "#############################################################################\n" \
        "deploy.sh -> Preflight: connections and readiness, before anything is built\n" \
        "#############################################################################\n" \
        "\n"

      def self.run(
        target: nil,
        initial_deploy: false,
        out: $stdout,
        err: $stderr,
        resolver_cmd: nil
      )
        new(
          target: target,
          initial_deploy: initial_deploy,
          out: out,
          err: err,
          resolver_cmd: resolver_cmd
        ).run
      end

      def initialize(
        target: nil,
        initial_deploy: false,
        out: $stdout,
        err: $stderr,
        resolver_cmd: nil
      )
        @target = target
        @initial_deploy = initial_deploy
        @out = out
        @err = err
        @resolver_cmd = resolver_cmd
      end

      def run
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        @out.write(BANNER)

        readiness_out = StringIO.new
        readiness_status = 1
        joined = false
        readiness_thread = Thread.new do
          Thread.current.report_on_exception = false
          readiness_status = ServingMachineReadiness.run(
            target: @target,
            initial_deploy: @initial_deploy,
            out: readiness_out
          )
        end

        NameLookupNote.run(out: @out, resolver_cmd: @resolver_cmd)
        local_status = ImageStoreProbe.run(out: @out)

        readiness_thread.join
        joined = true
        @out.write(readiness_out.string)

        ReleaseStateNotes.run(out: @out)

        @out.write("\n")
        elapsed = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to_i

        if local_status != 0 || readiness_status != 0
          @err.write("deploy.sh -> Preflight FAILED after #{elapsed}s. Nothing was built or changed.\n")
          @err.write("             Fix the FAIL lines above, or pass --skip-preflight.\n")
          return 1
        end

        @out.write("deploy.sh -> Preflight passed in #{elapsed}s.\n")
        0
      ensure
        if !joined && readiness_thread
          begin
            readiness_thread.join
          rescue
            nil
          end
        end
      end
    end
  end
end
