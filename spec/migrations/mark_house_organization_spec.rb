# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db", "migrate", "20261214000002_create_organization_merges")
require Rails.root.join("db", "migrate", "20261214000004_mark_house_organization")

class HouseOrganizationMigrationRecord < ApplicationRecord
  self.abstract_class = true
end

RSpec.describe MarkHouseOrganization, type: :model do
  # @type self: MarkHouseOrganizationSpecContext
  self.use_transactional_tests = false

  around do |example|
    HouseOrganizationMigrationRecord.establish_connection(adapter: "sqlite3", database: ":memory:")
    HouseOrganizationMigrationRecord.connection_pool.with_connection do |connection|
      @connection = connection
      connection.create_table(:organizations) do |table|
        table.string :name, null: false
        table.integer :sway_locale_id
      end
      run_house_migration(CreateOrganizationMerges.new)
      example.run
    end
  ensure
    HouseOrganizationMigrationRecord.remove_connection
  end

  def run_house_migration(migration = described_class.new, direction = :up)
    ActiveRecord::Migration.suppress_messages do
      @connection.transaction { migration.exec_migration(@connection, direction) }
    end
  end

  def insert_legacy_organization(id, name, sway_locale_id: nil)
    @connection.execute(<<~SQL)
      INSERT INTO organizations (id, name, sway_locale_id)
      VALUES (#{@connection.quote(id)}, #{@connection.quote(name)}, #{@connection.quote(sway_locale_id)})
    SQL
  end

  def insert_organization_alias(former_id, canonical_id)
    @connection.execute(<<~SQL)
      INSERT INTO organization_merges (former_organization_id, organization_id, created_at, updated_at)
      VALUES (#{@connection.quote(former_id)}, #{@connection.quote(canonical_id)}, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
    SQL
  end

  it "marks the global survivor of reviewed aliases even after its display name changed" do
    insert_legacy_organization(1, "New Name")
    insert_legacy_organization(2, "Sway")
    insert_legacy_organization(3, "Sway", sway_locale_id: 6)
    insert_organization_alias(4, 1)
    insert_organization_alias(5, 1)

    run_house_migration

    expect(@connection.select_rows("SELECT id, name, house FROM organizations ORDER BY id"))
      .to eq([[1, "New Name", 1], [2, "Sway", 0], [3, "Sway", 0]])
    expect(@connection.select_values("SELECT organization_id FROM organization_merges")).to eq([1, 1])

    run_house_migration(described_class.new, :down)

    expect(@connection.column_exists?(:organizations, :house)).to be(false)
    expect(@connection.select_values("SELECT organization_id FROM organization_merges")).to eq([1, 1])
  end

  it "leaves an existing organization unmarked without aliases and enforces the global singleton" do
    insert_legacy_organization(1, "Sway")
    insert_legacy_organization(2, "Another Global Group")
    insert_legacy_organization(3, "Local Group", sway_locale_id: 6)

    run_house_migration

    expect(@connection.select_values("SELECT house FROM organizations")).to eq([0, 0, 0])
    @connection.execute("UPDATE organizations SET house = 1 WHERE id = 1")
    expect { @connection.execute("UPDATE organizations SET house = 1 WHERE id = 2") }
      .to raise_error(ActiveRecord::RecordNotUnique)
    expect { @connection.execute("UPDATE organizations SET house = 1 WHERE id = 3") }
      .to raise_error(ActiveRecord::StatementInvalid, /organizations_house_is_global/)
    expect { @connection.execute("UPDATE organizations SET sway_locale_id = 6 WHERE id = 1") }
      .to raise_error(ActiveRecord::StatementInvalid, /organizations_house_is_global/)
  end

  it "rejects competing reviewed survivors without modifying the schema or records" do
    insert_legacy_organization(1, "First Global Group")
    insert_legacy_organization(2, "Second Global Group")
    insert_organization_alias(3, 1)
    insert_organization_alias(4, 2)

    expect { run_house_migration }.to raise_error(ActiveRecord::MigrationError, /competing house organization aliases.*1, 2/)
    expect(@connection.column_exists?(:organizations, :house)).to be(false)
    expect(@connection.select_values("SELECT organization_id FROM organization_merges ORDER BY organization_id")).to eq([1, 2])
  end

  it "reports a reviewed survivor whose scope changed to local" do
    insert_legacy_organization(1, "Local Group", sway_locale_id: 6)
    insert_organization_alias(2, 1)

    expect { run_house_migration }.to raise_error(ActiveRecord::MigrationError, /1 is local/)
    expect(@connection.column_exists?(:organizations, :house)).to be(false)
  end
end
