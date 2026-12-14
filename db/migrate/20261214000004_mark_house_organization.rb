# frozen_string_literal: true

class MarkHouseOrganization < ActiveRecord::Migration[8.1]
  GLOBAL_CHECK = "organizations_house_is_global"
  HOUSE_INDEX = "index_organizations_on_house"

  def up
    canonical_id = reviewed_canonical_id

    add_column :organizations, :house, :boolean, default: false, null: false
    add_check_constraint :organizations, "house = 0 OR (house = 1 AND sway_locale_id IS NULL)", name: GLOBAL_CHECK
    add_index :organizations, :house, unique: true, where: "house = 1", name: HOUSE_INDEX
    if canonical_id
      execute("UPDATE organizations SET house = 1 WHERE id = #{connection.quote(canonical_id)}")
    end
  end

  def down
    remove_index :organizations, name: HOUSE_INDEX
    remove_check_constraint :organizations, name: GLOBAL_CHECK
    remove_column :organizations, :house
  end

  private

  # @lat: [[consolidate-house-organization#Consolidate reviewed house organizations]]
  def reviewed_canonical_id
    ids = select_values("SELECT DISTINCT organization_id FROM organization_merges ORDER BY organization_id")
    if ids.size > 1
      raise ActiveRecord::MigrationError, "Resolve competing house organization aliases before migrating: #{ids.join(", ")}"
    end

    id = ids.first
    if id && select_value("SELECT sway_locale_id FROM organizations WHERE id = #{connection.quote(id)}")
      raise ActiveRecord::MigrationError, "Review the house organization scope before migrating: #{id} is local"
    end
    id
  end
end
