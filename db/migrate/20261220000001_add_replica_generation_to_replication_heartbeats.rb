# frozen_string_literal: true

class AddReplicaGenerationToReplicationHeartbeats < ActiveRecord::Migration[8.1]
  def change
    add_column :replication_heartbeats, :replica_generation, :string
  end
end
