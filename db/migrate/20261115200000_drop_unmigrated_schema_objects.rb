# frozen_string_literal: true

# @lat: [[migrate-from-empty-spec-design#Comparing a migrated table with db/schema.rb]]
class DropUnmigratedSchemaObjects < ActiveRecord::Migration[8.1]
  def up
    remove_index :bills, name: "index_bills_on_vote_import_state", if_exists: true
    remove_column :bills, :vote_import_state if column_exists?(:bills, :vote_import_state)
    drop_table :legislator_update_outcomes, if_exists: true
    drop_table :legislative_vote_coverages, if_exists: true
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
