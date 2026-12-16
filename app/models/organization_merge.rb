# frozen_string_literal: true

# == Schema Information
#
# Table name: organization_merges
# Database name: primary
#
#  id                     :integer          not null, primary key
#  membership_ids         :json             not null
#  created_at             :datetime         not null
#  updated_at             :datetime         not null
#  former_organization_id :integer          not null
#  organization_id        :integer          not null
#
# Indexes
#
#  index_organization_merges_on_former_organization_id  (former_organization_id) UNIQUE
#  index_organization_merges_on_organization_id         (organization_id)
#
# Foreign Keys
#
#  organization_id  (organization_id => organizations.id)
#
class OrganizationMerge < ApplicationRecord
  belongs_to :organization

  def self.resolve(id)
    find_by(former_organization_id: id)&.organization_id || id
  end
end
