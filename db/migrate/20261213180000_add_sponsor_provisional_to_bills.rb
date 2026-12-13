# frozen_string_literal: true

class AddSponsorProvisionalToBills < ActiveRecord::Migration[8.1]
  def change
    add_column :bills, :sponsor_provisional, :boolean, default: false, null: false
  end
end
