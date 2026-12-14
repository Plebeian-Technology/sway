# frozen_string_literal: true

# @lat: [[consolidate-house-organization#Consolidate reviewed house organizations]]
class HouseOrganizationConsolidation
  FOLLOW_PREFERENCES = %w[notification_cadence notify_on_new_position notify_on_support_change notify_on_summary_change].freeze

  def initialize(canonical_id:, source_ids:)
    @canonical_id = canonical_id
    @source_ids = source_ids
    ids = [canonical_id, *source_ids]
    unless source_ids.any? && ids.uniq == ids && ids.all? { |id| id.is_a?(Integer) && id.positive? }
      raise ArgumentError, "Provide distinct positive canonical and source IDs"
    end
  end

  def inventory
    canonical = Organization.find_by(id: @canonical_id) || raise(ArgumentError, "Unknown canonical organization")

    merged = OrganizationMerge.where(organization_id: @canonical_id, former_organization_id: @source_ids)
      .pluck(:former_organization_id)
    sources = Organization.where(id: @source_ids - merged).order(:id).to_a
    if sources.size + merged.size != @source_ids.size || OrganizationMerge.exists?(organization_id: @source_ids)
      raise ArgumentError, "Unknown or previously reassigned source organization"
    end

    organizations = [canonical, *sources]
    {
      canonical_id: @canonical_id,
      source_ids: @source_ids,
      merged_source_ids: merged,
      organizations: organizations.map { |organization| counts(organization) },
      conflicts: conflicts(canonical, organizations.map(&:id))
    }
  end

  def apply!
    Organization.transaction(requires_new: true) do
      report = inventory
      raise ArgumentError, report[:conflicts].join(", ") if report[:conflicts].any?

      sources = @source_ids - report[:merged_source_ids]
      next if sources.empty?

      Organization.find(@canonical_id).update!(sway_locale: nil)
      sources.each { |id| move_source(id) }
    end
  end

  private

  def counts(organization)
    id = organization.id
    positions = OrganizationBillPosition.where(organization_id: id)
    memberships = UserOrganizationMembership.where(organization_id: id)
    {
      id:, name: organization.name, sway_locale_id: organization.sway_locale_id, icon_url: organization.icon_url,
      attachment_ids: attachments(id).ids,
      position_count: positions.count,
      change_count: OrganizationBillPositionChange.where(organization_bill_position_id: positions.select(:id)).count,
      delivery_count: OrganizationNotificationDelivery.where(organization_bill_position_id: positions.select(:id)).count,
      membership_count: memberships.count,
      active_admin_ids: memberships.where(status: "active", role: :admin).pluck(:user_id),
      follow_count: OrganizationFollow.where(organization_id: id).count,
      invite_count: UserOrganizationMembershipInvite.where(organization_id: id).count,
      campaign_count: Campaign.where(organization_id: id).count,
      article_count: ArticleBill.where(organization_id: id).count,
      digest_count: PendingOrganizationDigestEntry.where(org_id: id).count
    }
  end

  def conflicts(canonical, ids)
    errors = [] #: Array[String]
    if Organization.with_name(canonical.name).where(sway_locale_id: nil).where.not(id: canonical.id).exists?
      errors << "another global organization has the canonical name"
    end
    errors << "multiple icon attachments" if attachments(ids).count > 1

    positions = OrganizationBillPosition.where(organization_id: ids)
    positions.group(:bill_id).having("count(*) > 1").pluck(:bill_id).each do |bill_id|
      errors << "duplicate position for bill #{bill_id}"
    end
    invites = UserOrganizationMembershipInvite.where(organization_id: ids, accepted_at: nil, revoked_at: nil)
      .where("expires_at IS NULL OR expires_at > ?", Time.current)
    invites.group_by(&:invitee_email).each_value do |rows|
      errors << "duplicate pending invites #{rows.map(&:id).join(", ")}" if rows.size > 1
    end
    UserOrganizationMembership.where(organization_id: ids).group_by(&:user_id).each do |user_id, rows|
      errors << "membership conflict for user #{user_id}" if rows.map { |row| [row.role, row.status] }.uniq.size > 1
    end
    OrganizationFollow.where(organization_id: ids).group_by(&:user_id).each do |user_id, rows|
      errors << "follow conflict for user #{user_id}" if rows.map { |row| row.slice(*FOLLOW_PREFERENCES) }.uniq.size > 1
    end
    errors
  end

  def attachments(ids)
    ActiveStorage::Attachment.where(record_type: "Organization", record_id: ids)
  end

  def move_source(id)
    membership_ids = {} #: Hash[String, Integer]
    UserOrganizationMembership.where(organization_id: id).each do |membership|
      existing = UserOrganizationMembership.find_by(organization_id: @canonical_id, user_id: membership.user_id)
      next unless existing

      membership_ids[membership.id.to_s] = existing.id
      membership.delete
    end
    existing_followers = OrganizationFollow.where(organization_id: @canonical_id).select(:user_id)
    OrganizationFollow.where(organization_id: id, user_id: existing_followers).delete_all

    [UserOrganizationMembership, OrganizationFollow, OrganizationBillPosition,
      UserOrganizationMembershipInvite, ArticleBill, Campaign].each do |model|
      model.where(organization_id: id).update_all(organization_id: @canonical_id)
    end
    PendingOrganizationDigestEntry.where(org_id: id).update_all(org_id: @canonical_id)
    attachments(id).update_all(record_id: @canonical_id)
    OrganizationMerge.create!(former_organization_id: id, organization_id: @canonical_id, membership_ids:)
    Organization.delete(id)
  end
end
