# frozen_string_literal: true

class AllowGlobalOrganizations < ActiveRecord::Migration[8.1]
  LOCAL_INDEX = "index_organizations_on_normalized_local_name"
  GLOBAL_INDEX = "index_organizations_on_normalized_global_name"
  NAME_CHECK = "organizations_name_has_normalized_spacing"

  def up
    rows = select_all("SELECT id, name, sway_locale_id FROM organizations")
    grouped = rows.group_by { |row| [row["sway_locale_id"], row.fetch("name").squish.tr("A-Z", "a-z")] }
    conflicts = grouped.values.select { |records| records.size > 1 }
    if conflicts.any?
      ids = conflicts.map { |records| records.map { |row| row.fetch("id") }.join(", ") }
      raise ActiveRecord::MigrationError, "Resolve equivalent organization names before migrating: #{ids.join(" / ")}"
    end

    rows.each do |row|
      name = row.fetch("name")
      normalized = name.squish
      next if name == normalized

      execute("UPDATE organizations SET name = #{connection.quote(normalized)} WHERE id = #{connection.quote(row.fetch("id"))}")
    end

    change_column_null :organizations, :sway_locale_id, true
    add_index :organizations, "LOWER(name), sway_locale_id",
      unique: true, where: "sway_locale_id IS NOT NULL", name: LOCAL_INDEX
    add_index :organizations, "LOWER(name)",
      unique: true, where: "sway_locale_id IS NULL", name: GLOBAL_INDEX
    remove_index :organizations, name: "index_organizations_on_name_and_sway_locale_id"

    add_check_constraint :organizations,
      "name = trim(name) AND instr(name, '  ') = 0 AND " \
      "instr(name, char(9)) = 0 AND instr(name, char(10)) = 0 AND " \
      "instr(name, char(11)) = 0 AND instr(name, char(12)) = 0 AND instr(name, char(13)) = 0",
      name: NAME_CHECK
  end

  def down
    if select_value("SELECT 1 FROM organizations WHERE sway_locale_id IS NULL LIMIT 1")
      raise ActiveRecord::IrreversibleMigration, "Assign a locale to every global organization before rolling back"
    end

    remove_check_constraint :organizations, name: NAME_CHECK
    remove_index :organizations, name: GLOBAL_INDEX
    remove_index :organizations, name: LOCAL_INDEX
    add_index :organizations, [:name, :sway_locale_id], unique: true
    change_column_null :organizations, :sway_locale_id, false
  end
end
