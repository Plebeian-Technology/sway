# frozen_string_literal: true

class AddOrganizationNameKey < ActiveRecord::Migration[8.1]
  LOCAL_INDEX = "index_organizations_on_normalized_local_name"
  GLOBAL_INDEX = "index_organizations_on_normalized_global_name"

  def up
    rows = select_all("SELECT id, name, sway_locale_id FROM organizations ORDER BY id").to_a
    rows.each { |row| row["name_key"] = row.fetch("name").squish.downcase }
    groups = rows.group_by { |row| row.values_at("sway_locale_id", "name_key") }
    conflicts = groups.values.select { |records| records.size > 1 }
    if conflicts.any?
      ids = conflicts.map { |records| records.pluck("id").join(", ") }
      raise ActiveRecord::MigrationError, "Resolve equivalent organization names before migrating: #{ids.join(" / ")}"
    end

    add_column :organizations, :name_key, :string
    rows.each do |row|
      execute("UPDATE organizations SET name_key = #{connection.quote(row.fetch("name_key"))} WHERE id = #{connection.quote(row.fetch("id"))}")
    end

    remove_index :organizations, name: GLOBAL_INDEX
    remove_index :organizations, name: LOCAL_INDEX
    change_column_null :organizations, :name_key, false
    add_index :organizations, :name_key, unique: true, where: "sway_locale_id IS NULL", name: GLOBAL_INDEX
    add_index :organizations, [:name_key, :sway_locale_id], unique: true, where: "sway_locale_id IS NOT NULL", name: LOCAL_INDEX
  end

  def down
    remove_index :organizations, name: GLOBAL_INDEX
    remove_index :organizations, name: LOCAL_INDEX
    remove_column :organizations, :name_key
    add_index :organizations, "LOWER(name)", unique: true, where: "sway_locale_id IS NULL", name: GLOBAL_INDEX
    add_index :organizations, "LOWER(name), sway_locale_id", unique: true, where: "sway_locale_id IS NOT NULL", name: LOCAL_INDEX
  end
end
