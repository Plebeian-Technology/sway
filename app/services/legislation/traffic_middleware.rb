# frozen_string_literal: true

module Legislation
  # @lat: [[pipeline-request-traffic#Counting network attempts]]
  class TrafficMiddleware < Faraday::Middleware
    def initialize(app, gate_requests: false)
      super(app)
      @gate_requests = gate_requests
    end

    def call(env)
      provider = Traffic.provider(env.url.host.to_s)
      if provider == "legistar" && !Sway::Settings.legislation.legistar_enabled
        raise ProviderGate::Deferred, "Legistar is disabled"
      end

      traffic = Traffic.current
      before_dispatch = env.request.context&.fetch(:legislation_before_dispatch, nil)
      unless traffic || @gate_requests || provider == "legistar"
        before_dispatch&.call
        return @app.call(env)
      end

      gateway = provider == "legistar" && env.url.path.to_s == Legistar::DetailUrlResolver::GATEWAY_PATH
      begin
        ProviderGate.call(provider, gateway: gateway) do
          before_dispatch&.call
          begin
            @app.call(env)
          ensure
            traffic&.record(provider, :requests)
          end
        end
      rescue ProviderGate::Deferred
        download = env.request.on_data || env.url.path.to_s.match?(/\.(pdf|zip|xml)\z/i)
        traffic&.record(provider, download ? :deferred_downloads : :blocked_requests)
        raise
      end
    end
  end
end
