# frozen_string_literal: true

# == Schema Information
#
# Table name: pipeline_request_counts
# Database name: primary
#
#  id                          :integer          not null, primary key
#  cache_hits                  :integer          default(0), not null
#  deferred_downloads          :integer          default(0), not null
#  provider                    :string           not null
#  requests                    :integer          default(0), not null
#  stage                       :string           not null
#  created_at                  :datetime         not null
#  legislation_pipeline_run_id :integer          not null
#
# Indexes
#
#  index_pipeline_request_counts_by_source  (legislation_pipeline_run_id,stage,provider) UNIQUE
#
# Foreign Keys
#
#  legislation_pipeline_run_id  (legislation_pipeline_run_id => legislation_pipeline_runs.id) ON DELETE => cascade
#
class PipelineRequestCount < ApplicationRecord
  belongs_to :legislation_pipeline_run
end
