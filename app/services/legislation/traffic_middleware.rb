# frozen_string_literal: true

module Legislation
  # @lat: [[pipeline-request-traffic#Counting network attempts]]
  class TrafficMiddleware < Faraday::Middleware
    def call(env)
      traffic = Traffic.current
      return @app.call(env) unless traffic

      provider = Traffic.provider(env.url.host.to_s)
      begin
        ProviderGate.call(provider) do
          @app.call(env)
        ensure
          traffic.record(provider, :requests)
        end
      rescue ProviderGate::Deferred
        download = env.request.on_data || env.url.path.to_s.match?(/\.(pdf|zip|xml)\z/i)
        traffic.record(provider, download ? :deferred_downloads : :blocked_requests)
        raise
      end
    end
  end
end
