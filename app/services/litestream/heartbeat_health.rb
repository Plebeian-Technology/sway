# frozen_string_literal: true

module Litestream
  # @lat: [[verify-operational-visibility#Litestream replication heartbeat and staleness detection]]
  class HeartbeatHealth
    def self.call(heartbeat, generation:, now:, minutes:)
      checked = heartbeat.checked_at
      return "stale" unless checked&.between?(now - minutes.clamp(0, 2).minutes, now)
      return "unhealthy" unless generation.present? && generation == heartbeat.replica_generation && heartbeat.last_replica_txid
      return "unhealthy" unless heartbeat.consecutive_stalls.zero? && heartbeat.consecutive_read_failures.zero? && heartbeat.consecutive_empty_listings.zero?

      "ok"
    end
  end
end
