# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db", "migrate", "20261214000001_allow_global_organizations")
require Rails.root.join("db", "migrate", "20261214000003_add_organization_name_key")

class OrganizationNameKeyMigrationRecord < ApplicationRecord
  self.abstract_class = true
end

RSpec.describe "AddOrganizationNameKey migration", type: :model do
  around do |example|
    OrganizationNameKeyMigrationRecord.establish_connection(adapter: "sqlite3", database: ":memory:")
    OrganizationNameKeyMigrationRecord.connection_pool.with_connection do |connection|
      @connection = connection
      connection.create_table(:organizations) do |table|
        table.string :name, null: false
        table.integer :sway_locale_id, null: false
        table.index [:name, :sway_locale_id], unique: true
      end
      migrate(AllowGlobalOrganizations.new, :up)
      connection.create_table(:positions) do |table|
        table.references :organization, foreign_key: true, null: false
      end
      example.run
    end
  ensure
    OrganizationNameKeyMigrationRecord.remove_connection
  end

  def migrate(migration, direction)
    ActiveRecord::Migration.suppress_messages do
      @connection.transaction { migration.exec_migration(@connection, direction) }
    end
  end

  def insert_organization(id:, name:, sway_locale_id: nil)
    @connection.execute(<<~SQL)
      INSERT INTO organizations (id, name, sway_locale_id)
      VALUES (#{@connection.quote(id)}, #{@connection.quote(name)}, #{@connection.quote(sway_locale_id)})
    SQL
  end

  it "backfills case-insensitive keys without changing display names, IDs, or linked rows" do
    insert_organization(id: 5, name: "ÉCOLE Civic")
    insert_organization(id: 7, name: "école Civic", sway_locale_id: 1)
    @connection.execute("INSERT INTO positions (organization_id) VALUES (5)")

    migrate(AddOrganizationNameKey.new, :up)

    expect(@connection.select_rows("SELECT id, name, name_key FROM organizations ORDER BY id"))
      .to eq([[5, "ÉCOLE Civic", "école civic"], [7, "école Civic", "école civic"]])
    expect(@connection.select_values("SELECT organization_id FROM positions")).to eq([5])
    expect(@connection.columns(:organizations).find { |column| column.name == "name_key" }.null).to be(false)

    migrate(AddOrganizationNameKey.new, :down)

    expect(@connection.select_rows("SELECT id, name FROM organizations ORDER BY id"))
      .to eq([[5, "ÉCOLE Civic"], [7, "école Civic"]])
    expect(@connection.select_values("SELECT organization_id FROM positions")).to eq([5])
    expect(@connection.column_exists?(:organizations, :name_key)).to be(false)
  end

  it "reports all conflicting IDs and leaves the original table intact" do
    insert_organization(id: 5, name: "ÉCOLE Civic")
    insert_organization(id: 7, name: "école Civic")
    insert_organization(id: 9, name: "ÉCOLE Civic", sway_locale_id: 1)
    insert_organization(id: 11, name: "école Civic", sway_locale_id: 1)

    expect { migrate(AddOrganizationNameKey.new, :up) }
      .to raise_error(ActiveRecord::MigrationError, /5, 7 \/ 9, 11/)

    expect(@connection.column_exists?(:organizations, :name_key)).to be(false)
    expect(@connection.select_values("SELECT id FROM organizations ORDER BY id")).to eq([5, 7, 9, 11])
  end
end
