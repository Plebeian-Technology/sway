# frozen_string_literal: true

class CreateBillExchangeEntries < ActiveRecord::Migration[8.1]
  def change
    create_table :bill_exchange_entries do |t|
      t.string :external_id, null: false
      t.references :legislative_session, null: false, foreign_key: true, index: false
      t.text :payload, null: false
      t.timestamps
      t.datetime :verified_at, null: false
      t.index [:legislative_session_id, :external_id], unique: true, name: "idx_bill_exchange_session_number"
    end
  end
end
