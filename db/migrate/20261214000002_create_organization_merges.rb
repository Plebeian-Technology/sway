# frozen_string_literal: true

class CreateOrganizationMerges < ActiveRecord::Migration[8.1]
  def change
    create_table :organization_merges do |t|
      t.integer :former_organization_id, null: false, index: {unique: true}
      t.references :organization, null: false, foreign_key: true
      t.json :membership_ids, null: false, default: {}
      t.timestamps
    end
  end
end
