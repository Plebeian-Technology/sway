# frozen_string_literal: true

class LegislationPipelineStatusResource < ApplicationResource
  attributes :checked_at, :active_runs, :queue
end
