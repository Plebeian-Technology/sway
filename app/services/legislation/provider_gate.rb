# frozen_string_literal: true

require "faraday"
require "json"
require "time"

module Legislation
  # @lat: [[legislation-provider-gate#Legislation provider gate]]
  class ProviderGate
    class Deferred < Faraday::Error; end

    REQUEST_INTERVAL = 1
    FAILURE_LIMIT = 3
    COOLDOWN = 15 * 60
    PAUSE_STATUSES = [401, 403, 429].freeze

    def self.call(provider, &block)
      return yield if Rails.env.test?

      new.call(provider, &block)
    end

    def self.status(provider)
      return {health: "healthy", retry_at: nil} if Rails.env.test?

      new.status(provider)
    end

    def initialize(directory: Rails.root.join("storage", "legislation-provider-gates"), clock: -> { Time.now.utc }, sleeper: ->(seconds) { sleep(seconds) })
      @directory = directory
      @clock = clock
      @sleeper = sleeper
    end

    def call(provider, &block)
      path = state_path(provider)
      @directory.mkpath
      File.open(path.sub_ext(".lock"), File::RDWR | File::CREAT, 0o600) do |lock|
        raise Deferred, "Could not lock #{provider}" unless lock.flock(File::LOCK_EX)

        state = read_state(path)
        now = @clock.call.to_f
        retry_at = state[:retry_at]
        if retry_at && retry_at > now
          raise Deferred, "#{provider} requests paused until #{format_time(retry_at)}"
        end

        delay = state[:next_request_at] - now
        @sleeper.call(delay) if delay.positive?
        perform_request(path, state, &block)
      end
    end

    def status(provider)
      retry_at = read_state(state_path(provider))[:retry_at]
      return {health: "healthy", retry_at: nil} unless retry_at

      health = (retry_at > @clock.call.to_f) ? "paused" : "probe_due"
      {health: health, retry_at: format_time(retry_at)}
    end

    private

    def perform_request(path, state)
      state[:next_request_at] = @clock.call.to_f + REQUEST_INTERVAL
      write_state(path, state)
      state[:next_request_at] = @clock.call.to_f + REQUEST_INTERVAL

      begin
        response = yield
        record_response(state, response)
        response
      rescue Faraday::ConnectionFailed, Faraday::TimeoutError, Faraday::SSLError
        record_failure(state, @clock.call.to_f)
        raise
      ensure
        write_state(path, state)
      end
    end

    def record_response(state, response)
      status = response.status
      now = @clock.call.to_f
      retry_at = retry_after(response.headers["Retry-After"], now) if status && status >= 400
      if retry_at || PAUSE_STATUSES.include?(status)
        state[:retry_at] = retry_at || now + COOLDOWN
      elsif status == 408 || (500..599).cover?(status)
        record_failure(state, now)
      else
        state[:failures] = 0
        state[:retry_at] = nil
      end
    end

    def record_failure(state, now)
      state[:failures] += 1
      state[:retry_at] = now + COOLDOWN if state[:retry_at] || state[:failures] >= FAILURE_LIMIT
    end

    def retry_after(header, now)
      return if header.nil?

      value = header.strip
      if value.match?(/\A[0-9]+\z/)
        deadline = now + value.to_f
        deadline if deadline.finite?
      else
        [Time.httpdate(value).to_f, now].max
      end
    rescue ArgumentError
      nil
    end

    def format_time(timestamp)
      Time.at(timestamp).utc.iso8601
    end

    def state_path(provider)
      name = provider.to_s
      raise ArgumentError, "Invalid legislation provider" unless name.match?(/\A[a-z0-9][a-z0-9._-]*\z/)

      @directory.join("#{name}.json")
    end

    def read_state(path)
      JSON.parse(path.read, symbolize_names: true)
    rescue Errno::ENOENT
      {next_request_at: 0.0, failures: 0, retry_at: nil}
    end

    def write_state(path, state)
      AtomicWrite.write(path) { |temporary_path| temporary_path.write(JSON.generate(state)) }
    end
  end
end
