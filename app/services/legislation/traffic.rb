# frozen_string_literal: true

module Legislation
  # @lat: [[pipeline-request-traffic#Pipeline request traffic]]
  class Traffic
    MAX_CACHE_BYTES = 16 * 1024 * 1024

    attr_accessor :stage

    def self.track(run = nil)
      previous = current
      traffic = new(run)
      Pipeline::Current.traffic = traffic
      yield traffic
    ensure
      Pipeline::Current.traffic = previous
    end

    def self.current
      Pipeline::Current.traffic
    end

    def self.provider(host)
      hostname = host.downcase.chomp(".")
      case hostname
      when /(?:\A|\.)legistar1?\.com\z/ then "legistar"
      when /(?:\A|\.)docketcity\.com\z/ then "docket_city"
      else hostname
      end
    end

    def self.cache_hit(provider)
      current&.record(provider, :cache_hits)
    end

    def self.defer_download(provider)
      current&.record(provider, :deferred_downloads)
    end

    def self.rows(run)
      PipelineRequestCount.where(legislation_pipeline_run_id: run.id).order(:stage, :provider).map do |row|
        {
          stage: row.stage, provider: row.provider, requests: row.requests,
          cache_hits: row.cache_hits, deferred_downloads: row.deferred_downloads,
          **ProviderGate.status(row.provider)
        }
      end
    end

    def initialize(run)
      @run_id = run&.id
      @stage = "fetch-bills"
      @cache = {}
      @bytes = 0
    end

    def record(provider, counter)
      run_id = @run_id
      return unless run_id

      provider = Traffic.provider(provider)
      identity = {legislation_pipeline_run_id: run_id, stage: stage, provider: provider}
      if counter == :blocked_requests
        PipelineRequestCount.insert(identity)
        return
      end

      increment = case counter
      when :requests then Arel.sql("requests = requests + 1")
      when :cache_hits then Arel.sql("cache_hits = cache_hits + 1")
      when :deferred_downloads then Arel.sql("deferred_downloads = deferred_downloads + 1")
      else raise ArgumentError, "unknown traffic counter"
      end
      PipelineRequestCount.upsert(
        identity.merge(counter => 1),
        unique_by: :index_pipeline_request_counts_by_source,
        on_duplicate: increment
      )
    rescue ActiveRecord::ActiveRecordError => e
      SwayLogging.warn("pipeline.traffic_write_failed", error: e.class.name)
    end

    def legistar_read(key, expected:, on_hit: nil)
      cached = @cache[key]
      if cached
        record("legistar", :cache_hits)
        encoded, checked_at = cached
        on_hit&.call(checked_at)
        return JSON.parse(encoded)
      end

      checked_at = nil #: Integer?
      rows = yield ->(timestamp) { checked_at = timestamp }
      if rows.is_a?(expected)
        encoded = JSON.generate(rows)
        if @bytes + encoded.bytesize <= MAX_CACHE_BYTES
          @cache[key] = [encoded, checked_at || Time.current.to_i]
          @bytes += encoded.bytesize
        end
      end
      rows
    end
  end
end
