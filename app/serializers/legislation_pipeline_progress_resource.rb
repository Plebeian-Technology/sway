# frozen_string_literal: true

class LegislationPipelineProgressResource < ApplicationResource
  attributes :percent, :stages_completed, :stages_total, :current_stage_processed, :current_stage_total
end
