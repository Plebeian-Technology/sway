# frozen_string_literal: true

class LegislationPipelineRequestTrafficResource < ApplicationResource
  attributes :provider, :stage, :requests, :cache_hits, :deferred_downloads, :health, :retry_at
end
