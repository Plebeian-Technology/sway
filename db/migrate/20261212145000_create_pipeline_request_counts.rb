# frozen_string_literal: true

class CreatePipelineRequestCounts < ActiveRecord::Migration[8.1]
  def change
    create_table :pipeline_request_counts do |t|
      t.references :legislation_pipeline_run, null: false, index: false, foreign_key: {on_delete: :cascade}
      t.string :stage, null: false
      t.string :provider, null: false
      t.integer :requests, null: false, default: 0
      t.integer :cache_hits, null: false, default: 0
      t.integer :deferred_downloads, null: false, default: 0
      t.datetime :created_at, null: false
      t.index [:legislation_pipeline_run_id, :stage, :provider], unique: true, name: :index_pipeline_request_counts_by_source
    end
  end
end
