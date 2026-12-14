# frozen_string_literal: true

class OrganizationMerge < ApplicationRecord
  belongs_to :organization

  def self.resolve(id)
    find_by(former_organization_id: id)&.organization_id || id
  end
end
