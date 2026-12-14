# frozen_string_literal: true

require "rails_helper"

RSpec.describe "House organization consolidation" do
  # @type self: HouseOrganizationConsolidationSpecContext
  let(:canonical) { create(:organization, sway_locale: create(:sway_locale, :baltimore)) }
  let(:source) { create(:organization, sway_locale: create(:sway_locale, :maryland)) }
  let(:user) { create(:user) }
  let(:service) { HouseOrganizationConsolidation.new(canonical_id: canonical.id, source_ids: [source.id]) }

  let(:position) { create(:organization_bill_position, organization: source, bill:) }
  let(:bill) { create(:bill, sway_locale: source.sway_locale) }

  it "inventories only reviewed IDs without writing" do
    create(:user_organization_membership, user:, organization: source)
    create(:organization_follow, user:, organization: source)
    expect(service.inventory).to include(
      organizations: contain_exactly(
        include(id: canonical.id, membership_count: 0, follow_count: 0),
        include(id: source.id, membership_count: 1, follow_count: 1)
      ),
      conflicts: []
    )
    expect(source.reload.sway_locale_id).to be_present
    expect(canonical.reload.sway_locale_id).to be_present
    expect(OrganizationMerge.count).to eq(0)
  end

  it "moves all references once, preserving position history and the chosen identity" do
    chapter = create(:organization, name: canonical.name, sway_locale: create(:sway_locale, :congress))
    change = create(:organization_bill_position_change, organization_bill_position: position)
    delivery = OrganizationNotificationDelivery.create!(user:, organization_bill_position_id: position.id,
      change_type: "new_position", delivery_token: "old")
    digest = PendingOrganizationDigestEntry.create!(user:, org_id: source.id, bill_id: bill.id,
      change_types: "new_position", cadence: "daily")
    campaign = create(:campaign, organization: source, organization_link_decision: "linked", bill:)
    article = ArticleBill.create!(organization: source, bill:, article_title: "Story",
      article_url: "https://example.org/news", partner_slug: "news")
    invite = create(:user_organization_membership_invite, organization: source)
    source.icon.attach(io: StringIO.new("icon"), filename: "image.png", content_type: "image/png")
    attachment = source.icon.attachment || raise("Missing fixture icon")
    membership = create(:user_organization_membership, :admin, organization: canonical, user:)
    duplicate = create(:user_organization_membership, :admin, organization: source, user:)
    pending = create(:user_organization_membership, :pending, organization: source)
    follow = create(:organization_follow, :muted, organization: source, user:)
    create(:organization_follow, :muted, organization: canonical, user:)
    source_id = source.id

    service.apply!
    expect(Organization.exists?(source_id)).to be(false)
    expect(chapter.reload.sway_locale_id).to be_present
    expect(canonical.reload.sway_locale_id).to be_nil
    expect(canonical.house_organization?).to be(true)
    expect(chapter.house_organization?).to be(false)
    [position, campaign, article, invite, pending].each { |row| expect(row.reload.organization_id).to eq(canonical.id) }
    expect([change.reload.organization_bill_position_id, delivery.reload.organization_bill_position_id]).to eq([position.id] * 2)
    expect(digest.reload.org_id).to eq(canonical.id)
    expect(attachment.reload.record_id).to eq(canonical.id)
    expect(membership.reload.role).to eq("admin")
    expect(UserOrganizationMembership.exists?(duplicate.id)).to be(false)
    expect(OrganizationMerge.find_by!(former_organization_id: source_id).membership_ids).to include(duplicate.id.to_s => membership.id)
    expect(OrganizationFollow.exists?(follow.id)).to be(false)
    expect(canonical.organization_follows.sole.notify_on_new_position).to be(false)

    expect { service.apply! }.not_to change(OrganizationMerge, :count)
    expect(OrganizationMerge.resolve(source_id)).to eq(canonical.id)
  end

  it "blocks conflicting roles, status, preferences, pending invites and bill collisions without changing any records" do
    canonical.update!(sway_locale: nil)
    create(:user_organization_membership, :admin, organization: canonical, user:)
    create(:user_organization_membership, :pending, organization: source, user:)
    create(:organization_follow, :muted, organization: canonical, user:)
    create(:organization_follow, organization: source, user:)
    create(:user_organization_membership_invite, organization: source)
    create(:user_organization_membership_invite, organization: canonical)
    create(:organization_bill_position, organization: canonical, bill:)
    position

    expect(service.inventory[:conflicts]).to include(/membership/, /follow/, /invite/, /position/)
    expect { service.apply! }.to raise_error(ArgumentError, /membership/)
    expect(position.reload.organization_id).to eq(source.id)
    expect(source.reload.organization_follows.count).to eq(1)
    expect(OrganizationMerge.count).to eq(0)
  end

  it "compares all sources before moving the first, even with no canonical membership or follow" do
    another = create(:organization)
    merge = HouseOrganizationConsolidation.new(canonical_id: canonical.id, source_ids: [source.id, another.id])
    create(:user_organization_membership, organization: source, user:)
    create(:user_organization_membership, :admin, organization: another, user:)
    create(:organization_follow, organization: source, user:)
    create(:organization_follow, organization: another, user:, notification_cadence: :weekly)

    expect(merge.inventory[:conflicts]).to contain_exactly(/membership/, /follow/)
    expect { merge.apply! }.to raise_error(ArgumentError)
    expect(source.reload.user_organization_memberships.count).to eq(1)
    expect(another.reload.organization_follows.count).to eq(1)
    expect(canonical.reload.sway_locale_id).to be_present
  end

  it "blocks a follow from overriding another organization's active members' event or cadence defaults" do
    cadence_user = create(:user, org_position_cadence_default: :weekly)
    membership = create(:user_organization_membership, organization: source, user:)
    follow = create(:organization_follow, :muted, organization: canonical, user:)
    create(:user_organization_membership, organization: canonical, user: cadence_user)
    create(:organization_follow, organization: source, user: cadence_user)

    expect(service.inventory[:conflicts]).to contain_exactly(
      "follow conflicts with active membership defaults for user #{user.id}",
      "follow conflicts with active membership defaults for user #{cadence_user.id}"
    )
    expect { service.apply! }.to raise_error(ArgumentError, /active membership defaults/)
    expect(canonical.reload.sway_locale_id).to be_present
    expect(membership.reload.organization_id).to eq(source.id)
    expect(follow.reload.notify_on_new_position).to be(false)
    expect(source.reload.notifiable_follower_set_for([:new_position])).to include([user.id, "every_change"])
    expect(OrganizationMerge.count).to eq(0)
  end

  it "merges when explicit follows preserve active members' effective defaults" do
    muted_user = create(:user, org_position_cadence_default: :weekly, notify_on_new_position_default: false,
      notify_on_support_change_default: false, notify_on_summary_change_default: false)
    pending_user = create(:user, org_position_cadence_default: :weekly)
    create(:user_organization_membership, organization: source, user:)
    create(:organization_follow, organization: canonical, user:)
    create(:user_organization_membership, organization: source, user: muted_user)
    create(:organization_follow, :muted, organization: canonical, user: muted_user)
    create(:user_organization_membership, :pending, organization: source, user: pending_user)
    create(:organization_follow, organization: canonical, user: pending_user)

    expect(service.inventory[:conflicts]).to be_empty
    service.apply!
    expect(canonical.reload.notifiable_follower_set_for([:new_position, :support_change, :summary_change]))
      .to contain_exactly([user.id, "every_change"], [pending_user.id, "every_change"])
  end

  it "rejects competing icons and an existing same-name global identity" do
    [canonical, source].each do |organization|
      organization.icon.attach(io: StringIO.new("icon"), filename: "image.png", content_type: "image/png")
    end
    create(:organization, name: canonical.name, sway_locale: nil)
    expect(service.inventory[:conflicts]).to contain_exactly(/attachment/, /global/)
    expect { service.apply! }.to raise_error(ArgumentError)
    expect(source.reload.icon.attached?).to be(true)
    expect(canonical.reload.sway_locale_id).to be_present
  end

  it "reports a competing house identity before changing rows" do
    house = create(:organization, sway_locale: nil, house: true)

    expect(service.inventory[:conflicts]).to include(/house organization #{house.id}/)
    expect { service.apply! }.to raise_error(ArgumentError, /house organization #{house.id}/)
    expect(canonical.reload.sway_locale_id).to be_present
    expect(source.reload).to be_persisted
    expect(OrganizationMerge.count).to eq(0)
  end

  it "rolls back an unexpected failure during the merge" do
    position
    allow(OrganizationMerge).to receive(:create!).and_raise(ActiveRecord::StatementInvalid)
    expect { service.apply! }.to raise_error(ActiveRecord::StatementInvalid)
    expect(position.reload.organization_id).to eq(source.id)
    expect(canonical.reload.sway_locale_id).to be_present
    expect(canonical.house?).to be(false)
  end

  it "never accepts empty, repeated, missing or previously reassigned IDs" do
    [[], [canonical.id], [source.id, source.id], [99_999]].each do |ids|
      expect { HouseOrganizationConsolidation.new(canonical_id: canonical.id, source_ids: ids).apply! }
        .to raise_error(ArgumentError)
    end
    service.apply!
    expect { HouseOrganizationConsolidation.new(canonical_id: create(:organization).id, source_ids: [source.id]).apply! }
      .to raise_error(ArgumentError)
  end

  it "resolves already queued jobs with the original position and delivery token" do
    position
    service.apply!
    fanout = instance_double(NotifyOrganizationFollowersService, call: nil)
    expect(NotifyOrganizationFollowersService).to receive(:new)
      .with(position, change_types: [:new_position], delivery_token: "original").and_return(fanout)

    NotifyOrganizationFollowersJob.perform_now(source.id, bill.id, ["new_position"], "original")
  end
end
