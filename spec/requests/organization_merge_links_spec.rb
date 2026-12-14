# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Former house organization links", type: :request do
  # @type self: OrganizationMergeLinksSpecContext
  include_context "SessionDouble"
  include_context "Setup"

  let(:canonical) { create(:organization) }
  let(:former_id) { 99_999 }

  it "serves the owner's surviving membership and rejects cross-member access" do
    _, user = setup
    membership = create(:user_organization_membership, user:, organization: canonical)
    other = create(:user_organization_membership, organization: canonical)
    OrganizationMerge.create!(former_organization_id: former_id, organization: canonical,
      membership_ids: {"81" => membership.id, "82" => other.id})

    get organization_membership_path(former_id, 81), as: :json
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig("membership", "id")).to eq(membership.id)
    get organization_membership_path(former_id, 82), as: :json
    expect(response).to have_http_status(:forbidden)
  end

  it "keeps signed invitations valid at the former URL" do
    _, user = setup
    user.update!(email: "invitee@example.org")
    invite = create(:user_organization_membership_invite, organization: canonical, invitee_email: user.email)
    token = invite.signed_id(purpose: :accept_invite)
    OrganizationMerge.create!(former_organization_id: former_id, organization: canonical)
    get confirm_accept_organization_membership_invite_path(former_id, token)
    expect(response).to have_http_status(:ok)
    post accept_organization_membership_invite_path(former_id, token)
    expect(invite.reload.accepted_at).to be_present
  end

  it "accepts pending memberships and follows from a client holding the former ID" do
    _, user = setup
    pending = create(:user_organization_membership, :pending, user:, organization: canonical)
    OrganizationMerge.create!(former_organization_id: former_id, organization: canonical,
      membership_ids: {"81" => pending.id})
    post accept_organization_membership_invite_path(former_id, 81)
    expect(pending.reload.active?).to be(true)
    post organization_follows_path, params: {organization_id: former_id}
    expect(user.organization_follows.sole.organization_id).to eq(canonical.id)
  end
end
