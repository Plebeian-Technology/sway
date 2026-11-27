# frozen_string_literal: true

module Sway
  module Deploy
    class RunTimeReport
      BORDER = "#" * 77

      def self.run(started_at:, started_epoch:, exit_code:, out: $stdout, now: Time.now.utc)
        new(
          started_at: started_at,
          started_epoch: started_epoch,
          exit_code: exit_code,
          out: out,
          now: now
        ).run
      end

      def initialize(started_at:, started_epoch:, exit_code:, out: $stdout, now: Time.now.utc)
        @started_at = started_at
        @started_epoch = started_epoch.to_i
        @exit_code = exit_code.to_i
        @out = out
        @now = now.utc
      end

      def run
        ended_at = @now.strftime("%Y-%m-%dT%H:%M:%SZ")
        ended_epoch = @now.to_i
        elapsed = [ended_epoch - @started_epoch, 0].max

        @out.write(
          "\n" \
          "#{BORDER}\n" \
          "deploy.sh -> started #{@started_at}\n" \
          "deploy.sh -> ended   #{ended_at}\n" \
          "deploy.sh -> took    #{elapsed / 60}m #{elapsed % 60}s (exit #{@exit_code})\n" \
          "#{BORDER}\n" \
          "\n"
        )
        0
      end
    end
  end
end
