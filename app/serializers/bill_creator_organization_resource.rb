# frozen_string_literal: true

# @lat: [[organizations-controller#Editing a shared organization]]
class BillCreatorOrganizationResource < ApplicationResource
  attributes :id, :name, :sway_locale_id

  attribute :icon_url do |organization|
    organization.mirrored_icon_url
  end

  attribute :positions do |organization|
    organization.organization_bill_positions.select { |position|
      position.active? && position.bill.present? && position.bill.archived_at.nil?
    }.map(&:to_sway_json)
  end

  attribute :bill_count do |organization|
    position_bill_ids = organization.organization_bill_positions.map(&:bill_id)
    other_ids = params[:other_links].fetch(organization.id, []).map(&:last)
    (position_bill_ids | other_ids).size
  end

  attribute :membership_count do |organization|
    params[:memberships].fetch(organization.id, 0)
  end

  attribute :follower_count do |organization|
    params[:followers].fetch(organization.id, 0)
  end

  def self.for_candidates(organizations)
    ids = organizations.map(&:id)
    campaigns = Campaign.where(organization_id: ids).pluck(:organization_id, :bill_id)
    articles = ArticleBill.where(organization_id: ids).pluck(:organization_id, :bill_id)
    new(organizations, params: {
      other_links: (campaigns + articles).group_by(&:first),
      memberships: UserOrganizationMembership.where(organization_id: ids).group(:organization_id).count,
      followers: OrganizationFollow.where(organization_id: ids).group(:organization_id).count
    }).serializable_hash
  end
end
