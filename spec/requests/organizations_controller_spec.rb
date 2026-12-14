require "rails_helper"

RSpec.describe "OrganizationsController admin gate", type: :request do
  include_examples "requires sway admin",
    verb: :post,
    path: "/organizations",
    params: {organizations: [{label: "Group", scope: "global"}]}

  # @lat: [[organization-position-removal#Renaming an organization changes it everywhere in its locale]]
  include_examples "requires sway admin",
    verb: :patch,
    path: "/organizations/1",
    params: {name: "Renamed", scope: "global", confirm_shared_change: true}
end

RSpec.describe "OrganizationsController", type: :request do
  # @type self: OrganizationsControllerRequestSpecContext
  include_context "SessionDouble"
  include_context "Setup"

  def get_params(sway_locale)
    bill =
      create(
        :bill,
        sway_locale:,
        summary:
          "Summary from spec - spec/requests/legislator_votes_controller_spec.rb"
      )

    {
      bill_id: bill.id,
      organizations: [
        {
          label: Faker::Alphanumeric.alphanumeric(number: 5),
          support: "FOR",
          summary: Faker::String.random(length: 20),
          icon_url: "https://www.example.com"
        },
        {
          label: Faker::Alphanumeric.alphanumeric(number: 5),
          support: "AGAINST",
          summary: Faker::String.random(length: 20),
          icon_url: "https://www.sway.vote"
        }
      ]
    }
  end

  describe "POST /organizations" do
    it "creates new Organizations for a bill" do
      sway_locale, = setup
      count_organizations = Organization.count
      organization_params = get_params(sway_locale)

      post organizations_path, params: organization_params

      expect(response).to have_http_status(302)
      expect(Organization.count).to eql(count_organizations + 2)

      organization_params[:organizations].each do |param|
        org = Organization.find_by!(name: param[:label])
        expect(org.icon_url).to eql(param[:icon_url])

        org.positions.each do |position|
          expect(position.support).to eql(param[:support])
          expect(position.summary).to eql(param[:summary])
        end
      end
    end

    # @lat: [[organization-position-removal#A saved position is a published one]]
    it "publishes what it saved, so the bill actually lists the organization" do
      sway_locale, = setup
      organization_params = get_params(sway_locale)
      bill = Bill.find(organization_params[:bill_id])

      post organizations_path, params: organization_params

      labels = organization_params[:organizations].pluck(:label)
      expect(bill.reload.organizations.pluck(:name)).to match_array(labels)
      expect(OrganizationBillPosition.where(bill_id: bill.id).pluck(:active)).to all(be(true))
    end

    it "records each saved position as a Sway admin entry with no URL" do
      sway_locale, = setup
      organization_params = get_params(sway_locale)

      post organizations_path, params: organization_params

      positions = OrganizationBillPosition.where(bill_id: organization_params[:bill_id])
      expect(positions.count).to eq(2)
      expect(positions.pluck(:source_kind)).to all(eq("sway_admin"))
      expect(positions.pluck(:source_url)).to all(be_nil)
    end

    # @lat: [[news-org-position-persistence#Position origin and affiliation#Values and write paths]]
    it "keeps the origin of positions a re-save leaves unchanged and marks a changed one as a Sway admin entry" do
      sway_locale, = setup
      bill = create(:bill, sway_locale:)
      news_org = create(:organization, name: "News Org", sway_locale:)
      member_org = create(:organization, name: "Member Org", sway_locale:)
      edited_org = create(:organization, name: "Edited Org", sway_locale:)
      news_position = OrganizationBillPosition.create!(
        bill:, organization: news_org, support: "FOR", summary: "Reported in the news.",
        active: true, source_kind: "news_article", source_url: "https://news.example.com/story"
      )
      member_position = OrganizationBillPosition.create!(
        bill:, organization: member_org, support: "AGAINST", summary: "Written by the members.",
        active: true, source_kind: "organization"
      )
      edited_position = OrganizationBillPosition.create!(
        bill:, organization: edited_org, support: "FOR", summary: "Before the edit.",
        active: true, source_kind: "news_article", source_url: "https://news.example.com/other"
      )

      post organizations_path, params: {
        bill_id: bill.id,
        organizations: [
          {label: news_org.name, value: news_org.id, support: "FOR", summary: "Reported in the news."},
          {label: member_org.name, value: member_org.id, support: "AGAINST", summary: "Written by the members."},
          {label: edited_org.name, value: edited_org.id, support: "FOR", summary: "After the edit."}
        ]
      }

      expect(news_position.reload.slice(:source_kind, :source_url))
        .to eq("source_kind" => "news_article", "source_url" => "https://news.example.com/story")
      expect(member_position.reload.source_kind).to eq("organization")
      expect(edited_position.reload.slice(:source_kind, :source_url))
        .to eq("source_kind" => "sway_admin", "source_url" => nil)
    end

    it "marks a withdrawn position an admin turns back on as a Sway admin entry" do
      sway_locale, = setup
      bill = create(:bill, sway_locale:)
      member_org = create(:organization, name: "Member Org", sway_locale:)
      withdrawn = OrganizationBillPosition.create!(
        bill:, organization: member_org, support: "FOR", summary: "Written by the members.",
        active: false, source_kind: "organization"
      )

      post organizations_path, params: {
        bill_id: bill.id,
        organizations: [
          {label: member_org.name, value: member_org.id, support: "FOR", summary: "Written by the members."}
        ]
      }

      expect(withdrawn.reload.slice(:active, :source_kind, :source_url))
        .to eq("active" => true, "source_kind" => "sway_admin", "source_url" => nil)
    end

    # @lat: [[organizations-controller#Icon addresses keep their source meaning]]
    describe "the icon_url column" do
      it "stays empty when an admin uploads an icon" do
        sway_locale, = setup
        blob = ActiveStorage::Blob.create_and_upload!(
          io: StringIO.new("icon"),
          filename: "icon.png",
          content_type: "image/png"
        )
        params = get_params(sway_locale)
        params[:organizations][0] = params[:organizations][0].merge(
          icon_url: nil,
          icon_signed_id: blob.signed_id
        )

        post organizations_path, params: params

        org = Organization.find_by!(name: params[:organizations][0][:label])
        expect(org.icon).to be_attached
        expect(org.icon_url).to be_nil
      end

      it "refuses an address of ours that the form handed back" do
        sway_locale, = setup
        params = get_params(sway_locale)
        params[:organizations][0] = params[:organizations][0].merge(
          icon_url: "https://localhost:3333/rails/active_storage/blobs/proxy/abc/icon.png"
        )

        post organizations_path, params: params

        org = Organization.find_by!(name: params[:organizations][0][:label])
        expect(org.icon_url).to be_nil
      end
    end

    # @lat: [[bill-creator-shell#The Bill Creator shell#Why tab URLs retain legacy compatibility]]
    it "redirects to the Summary tab when submitted from Summary" do
      sway_locale, = setup
      organization_params = get_params(sway_locale).merge(tab_key: "summary")
      bill_id = organization_params[:bill_id]

      post organizations_path, params: organization_params

      expect(response).to have_http_status(302)
      expect(response.location).to include("/admin/bill_creator/#{bill_id}/summary")
      expect(response.location).not_to include("tab_key=")
    end

    it "redirects to the Creator tab when submitted from Creator" do
      sway_locale, = setup
      organization_params = get_params(sway_locale).merge(tab_key: "creator")
      bill_id = organization_params[:bill_id]

      post organizations_path, params: organization_params

      expect(response).to have_http_status(302)
      expect(response.location).to include("/admin/bill_creator/#{bill_id}/creator")
    end

    it "falls back to the Positions tab when tab_key is unknown" do
      sway_locale, = setup
      organization_params = get_params(sway_locale).merge(tab_key: "garbage")
      bill_id = organization_params[:bill_id]

      post organizations_path, params: organization_params

      expect(response).to have_http_status(302)
      expect(response).to redirect_to(
        positions_bill_creator_path(
          id: bill_id,
          saved: "Supporting/Opposing Arguments Saved",
          event_key: "organizations"
        )
      )
    end

    # @lat: [[toasts#Toasts#Flash toast dedupe]]
    it "surfaces a success flash notice on the followed redirect" do
      sway_locale, = setup
      organization_params = get_params(sway_locale)

      post organizations_path, params: organization_params
      follow_redirect!

      expect(inertia).to have_flash(notice: "Supporting/Opposing Arguments Saved")
    end

    # @lat: [[organizations-controller#Create errors retain their row and field shape]]
    it "populates the field-error payload when a position fails validation" do
      sway_locale, = setup
      params = get_params(sway_locale)
      params[:organizations][0][:summary] = "" # blank summary → position invalid

      post organizations_path, params: params
      follow_redirect!

      expect(inertia).to render_component(Pages::BILL_CREATOR)
      org_errors = inertia.props[:errors][:organizations]
      expect(org_errors[0][:summary]).to be_present
    end

    it "rolls back the first org/position when a later one fails (transactional)" do
      sway_locale, = setup
      params = get_params(sway_locale)
      first_label = params[:organizations][0][:label]
      params[:organizations][1][:summary] = "" # second position invalid

      expect {
        post organizations_path, params: params
      }.not_to change(Organization, :count)

      expect(Organization.find_by(name: first_label)).to be_nil
    end

    # @lat: [[organization-position-removal#A Neutral position carries no testimony]]
    it "saves a Neutral (ABSTAIN) position with a blank summary by substituting DEFAULT_SUMMARY" do
      sway_locale, = setup
      bill = create(:bill, sway_locale:, summary: "Summary from spec")
      org = create(:organization, sway_locale:, name: "Neutral Coalition")

      post organizations_path, params: {
        bill_id: bill.id,
        organizations: [
          {
            value: org.id,
            label: org.name,
            support: "ABSTAIN",
            summary: "",
            icon_url: nil
          }
        ]
      }

      expect(response).to have_http_status(302)
      position = OrganizationBillPosition.find_by!(organization_id: org.id, bill_id: bill.id)
      expect(position.support).to eq("ABSTAIN")
      expect(position.summary).to eq(OrganizationBillPosition::DEFAULT_SUMMARY)
      expect(position.active).to be(true)
    end

    # @lat: [[organizations-controller#Choosing an organization for a bill]]
    it "reuses a unique eligible name and defaults new organizations to the bill locale" do
      sway_locale, = setup
      bill = create(:bill, sway_locale:)
      local = create(:organization, sway_locale:, name: "Harford Road Neighbors")
      global = create(:organization, sway_locale: nil, name: "Civic League")
      post organizations_path, params: {
        bill_id: bill.id,
        organizations: ["  harford   road neighbors ", "CIVIC league", "New Club"].map do |label|
          {value: -1, label:, support: "FOR", summary: "Supports the bill."}
        end
      }

      expect(bill.reload.organizations).to contain_exactly(local, global, Organization.find_by!(name: "New Club", sway_locale:))
    end

    it "creates a global organization only in an explicitly selected scope" do
      sway_locale, = setup
      params = get_params(sway_locale)
      local = create(:organization, sway_locale:, name: params[:organizations][0][:label])
      params[:organizations][0][:scope] = "global"
      post organizations_path, params: params

      global = Organization.find_by!(name: local.name, sway_locale_id: nil)
      expect(global.positions.sole.bill_id).to eq(params[:bill_id])
      expect(local.positions).to be_empty
    end

    it "rejects an ineligible ID without falling back to a label or writing other rows" do
      sway_locale, = setup
      params = get_params(sway_locale)
      params[:organizations][1][:value] = create(:organization, sway_locale: create(:sway_locale, :congress)).id

      expect { post organizations_path, params: params }.not_to change(Organization, :count)
      follow_redirect!
      expect(inertia).to have_props { |props| props.dig(:errors, :organizations, 1, :label).present? }
    end

    it "requires a selection when a chapter and a global organization share a name" do
      sway_locale, = setup
      params = get_params(sway_locale)
      local = create(:organization, sway_locale:, name: params[:organizations][0][:label])
      global = create(:organization, sway_locale: nil, name: local.name, icon_url: "https://example.org/icon")
      expect { post organizations_path, params: params }.not_to change(OrganizationBillPosition, :count)
      follow_redirect!
      expect(inertia).to have_props { |props| props.dig(:errors, :organizations, 0, :label).present? }

      params[:organizations][0].merge!(value: global.id, icon_url: nil)
      post organizations_path, params: params
      expect(global.positions.sole.bill_id).to eq(params[:bill_id])
      expect(local.positions).to be_empty
      expect(global.reload.icon_url).to eq("https://example.org/icon")
    end

    it "preserves an existing icon until the admin explicitly removes it" do
      sway_locale, = setup
      params = get_params(sway_locale)
      organization = create(:organization, sway_locale:, icon_url: "https://example.org/icon")
      organization.icon.attach(io: StringIO.new("icon"), filename: "icon.png", content_type: "image/png")
      row = params[:organizations][0]
      row[:value] = organization.id
      row[:icon_url] = "https://example.org/old-icon"
      post organizations_path, params: params
      expect(organization.reload.icon_url).to eq("https://example.org/icon")
      expect(organization.icon).to be_attached

      row[:remove_icon] = true
      post organizations_path, params: params
      expect(organization.reload.icon_url).to be_nil
      expect(organization.icon).not_to be_attached
    end

    it "requires confirmation to remove a global icon" do
      sway_locale, = setup
      params = get_params(sway_locale)
      organization = create(:organization, sway_locale: nil, icon_url: "https://example.org/icon")
      row = params[:organizations][0]
      row[:value] = organization.id
      row[:remove_icon] = true
      post organizations_path, params: params
      expect(organization.reload.icon_url).to eq("https://example.org/icon")
      expect(organization.positions).to be_empty

      row[:confirm_shared_change] = true
      post organizations_path, params: params
      expect(organization.reload.icon_url).to be_nil
      expect(organization.positions.sole.bill_id).to eq(params[:bill_id])
    end

    it "keeps the web failure redirect with its alert flash and row errors" do
      sway_locale, = setup
      params = get_params(sway_locale)
      params[:organizations][0][:summary] = ""

      post organizations_path, params: params

      expect(response).to have_http_status(302)
      follow_redirect!
      expect(inertia).to have_flash(alert: "Error Saving Supporting/Opposing Arguments")
      expect(inertia).to have_props { |props| props.dig(:errors, :organizations, 0, :summary).present? }
    end

    describe "for a bearer request" do
      let(:bearer_json_headers) do
        lambda do |user|
          authenticate_as(user).merge("Accept" => "application/json", "Content-Type" => "application/json")
        end
      end

      # @lat: [[mobile-bill-creator#Sections#The organizations section]]
      it "saves the organizations and answers 200 JSON with no redirect" do
        sway_locale, user = setup
        organization_params = get_params(sway_locale)

        expect {
          post organizations_path, params: organization_params.to_json, headers: bearer_json_headers.call(user)
        }.to change(Organization, :count).by(2)

        expect(response).to have_http_status(:ok)
        expect(response.media_type).to eq("application/json")
        expect(response.headers["Location"]).to be_nil
        expect(Organization.find_by!(name: organization_params[:organizations][1][:label]).positions.sole.support).to eq("AGAINST")
      end

      it "rejects same-scope temporary rows that resolve to one organization" do
        sway_locale, user = setup
        bill = create(:bill, sway_locale:)
        params = {
          bill_id: bill.id,
          organizations: [
            {value: -1, label: "New Coalition", scope: "local", support: "FOR", summary: "Supports the bill."},
            {value: -2, label: " new   coalition ", scope: "local", support: "AGAINST", summary: "Opposes the bill."}
          ]
        }

        expect {
          post organizations_path, params: params.to_json, headers: bearer_json_headers.call(user)
        }.not_to change(Organization, :count)

        expect(response).to have_http_status(:unprocessable_content)
        rows = response.parsed_body.dig("error", "details", "organizations")
        expect(rows.pluck("label")).to eq([nil, "Choose a different organization. This one already appears in the list."])
        expect(bill.organization_bill_positions).to be_empty
      end

      it "rejects two explicit rows for one organization and preserves its position and icon" do
        sway_locale, user = setup
        bill = create(:bill, sway_locale:)
        organization = create(:organization, sway_locale:, icon_url: "https://example.org/icon")
        position = create(:organization_bill_position, organization:, bill:, support: "FOR", summary: "Original.")
        params = {
          bill_id: bill.id,
          organizations: [
            {value: organization.id, label: organization.name, support: "AGAINST", summary: "First edit."},
            {value: organization.id, label: organization.name, support: "FOR", summary: "Second edit.", remove_icon: true}
          ]
        }

        post organizations_path, params: params.to_json, headers: bearer_json_headers.call(user)

        expect(response).to have_http_status(:unprocessable_content)
        rows = response.parsed_body.dig("error", "details", "organizations")
        expect(rows.pluck("label")).to eq([nil, "Choose a different organization. This one already appears in the list."])
        expect(position.reload.slice(:summary, :support)).to eq("summary" => "Original.", "support" => "FOR")
        expect(organization.reload.icon_url).to eq("https://example.org/icon")
      end

      it "answers an invalid row with 422 and each row's errors under organizations, saving nothing" do
        sway_locale, user = setup
        params = get_params(sway_locale)
        params[:organizations][1][:summary] = ""

        expect {
          post organizations_path, params: params.to_json, headers: bearer_json_headers.call(user)
        }.not_to change(Organization, :count)

        expect(response).to have_http_status(:unprocessable_content)
        error = response.parsed_body.fetch("error")
        expect(error.fetch("code")).to eq("validation_failed")
        expect(error.fetch("message")).to eq("Error Saving Supporting/Opposing Arguments")
        rows = error.dig("details", "organizations")
        expect(rows.size).to eq(2)
        expect(rows[0].values).to all(be_nil)
        expect(rows[1]["summary"]).to be_present
      end

      it "refuses a non-admin with a forbidden JSON error" do
        sway_locale, _admin = setup
        organization_params = get_params(sway_locale)
        non_admin = create(:user)
        create(:user_legislator, user: non_admin)
        non_admin.complete!

        expect {
          post organizations_path, params: organization_params.to_json, headers: bearer_json_headers.call(non_admin)
        }.not_to change(Organization, :count)

        expect(response).to have_http_status(:forbidden)
        expect(response.parsed_body.dig("error", "code")).to eq("forbidden")
      end
    end
  end

  describe "organization membership redirects" do
    it "canonicalizes an organization tab from an active member's URL" do
      _, admin = setup
      organization = create(:organization)
      admin_membership = create(:user_organization_membership, user: admin, organization:, role: :admin)
      member = create(:user)
      membership = create(:user_organization_membership, user: member, organization:)

      delete organization_membership_path(organization, membership),
        params: {org_tab: "members", tab: "changes"}

      expect(response).to have_http_status(:redirect)
      uri = URI.parse(response.location)
      expect(uri.path).to eq(organization_membership_path(organization, admin_membership))
      redirect_query = URI.decode_www_form(uri.query.to_s).to_h
      expect(redirect_query["org_tab"]).to eq("members")
      expect(redirect_query).not_to have_key("tab")
    end

    it "reads the legacy tab_key when redirecting back to the membership page" do
      _, admin = setup
      organization = create(:organization)
      create(:user_organization_membership, user: admin, organization:, role: :admin)
      member = create(:user)
      membership = create(:user_organization_membership, user: member, organization:)

      delete organization_membership_path(organization, membership), params: {tab_key: "members"}

      expect(response).to have_http_status(:redirect)
      uri = URI.parse(response.location)
      redirect_query = URI.decode_www_form(uri.query.to_s).to_h
      expect(redirect_query["org_tab"]).to eq("members")
      expect(redirect_query).not_to have_key("tab_key")
    end
  end

  # @lat: [[surfaces#Dual-rendered JSON]]
  describe "GET /organizations/:id" do
    it "renders the organization as JSON with its bill positions and no members" do
      sway_locale, = setup
      organization = create(:organization, sway_locale:)
      bill = create(:bill, sway_locale:)
      create(
        :organization_bill_position,
        organization:,
        bill:,
        support: "FOR"
      )

      get "/organizations/#{organization.id}"

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body["id"]).to eq(organization.id)
      expect(body["name"]).to eq(organization.name)
      expect(body).to have_key("positions")
      expect(body["positions"].length).to eq(1)
      expect(body).not_to have_key("members")
      expect(body).not_to have_key("memberships")
    end

    it "returns a 404 not_found envelope for an unknown id" do
      setup

      get "/organizations/0"

      # This used to answer 200 with { success: false }; it is now a real 404 error envelope.
      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body.dig("error", "code")).to eq("not_found")
      expect(response.parsed_body.dig("error", "message")).to eq("Organization not found.")
    end
  end

  # @lat: [[organization-position-removal#Renaming an organization changes it everywhere in its locale]]
  describe "PATCH /organizations/:id" do
    it "requires confirmation before changing scope or renaming a global organization" do
      sway_locale, = setup
      bill = create(:bill, sway_locale:)
      organization = create(:organization, sway_locale:)
      path = "/organizations/#{organization.id}"
      patch path, params: {scope: "global", bill_id: bill.id}
      expect(organization.reload.sway_locale).to eq(sway_locale)

      patch path, params: {scope: "global", bill_id: bill.id, confirm_shared_change: true}
      expect(organization.reload.sway_locale_id).to be_nil
      patch path, params: {name: "New global name"}
      expect(organization.reload.name).not_to eq("New global name")
      patch path, params: {name: "New global name", confirm_shared_change: true}
      expect(organization.reload.name).to eq("New global name")

      patch path, params: {scope: "local", confirm_shared_change: true}
      expect(organization.reload.sway_locale_id).to be_nil
      patch path, params: {scope: "local", bill_id: bill.id, confirm_shared_change: true}
      expect(organization.reload.sway_locale).to eq(sway_locale)
    end

    it "renames the global house organization and refuses to give it a local scope" do
      sway_locale, = setup
      bill = create(:bill, sway_locale:)
      organization = create(:organization, name: "Sway", sway_locale: nil, house: true)
      path = "/organizations/#{organization.id}"

      patch path, params: {name: "New Name", bill_id: bill.id, confirm_shared_change: true}
      expect(organization.reload).to have_attributes(name: "New Name", house: true)

      patch path, params: {scope: "local", bill_id: bill.id, confirm_shared_change: true}
      expect(organization.reload.sway_locale_id).to be_nil
      follow_redirect!
      expect(inertia).to have_flash(alert: "Could not update organization: Sway locale must be blank for the house organization")
    end

    it "refuses to localize a global organization with links outside the bill's locale" do
      sway_locale, = setup
      bill = create(:bill, sway_locale:)
      organization = create(:organization, sway_locale: nil)
      other_bill = create(:bill, sway_locale: create(:sway_locale, :congress))
      create(:organization_bill_position, organization:, bill: other_bill, active: false)
      patch "/organizations/#{organization.id}", params: {scope: "local", bill_id: bill.id, confirm_shared_change: true}
      expect(organization.reload.sway_locale_id).to be_nil
      follow_redirect!
      expect(inertia).to have_flash(alert: "Could not update organization: Sway locale must include the locale of every linked bill")
    end

    it "renames the organization and PRG-redirects back to the tab it was submitted from" do
      sway_locale, = setup
      org = create(:organization, sway_locale:, name: "Md Tenants Union")
      bill = create(:bill, sway_locale:)

      patch "/organizations/#{org.id}",
        params: {name: "Maryland Tenants Union", bill_id: bill.id, tab_key: "summary"}

      expect(response).to have_http_status(302)
      expect(response.location).to include("/admin/bill_creator/#{bill.id}/summary")
      expect(org.reload.name).to eq("Maryland Tenants Union")
    end

    it "surfaces a success flash notice on the followed redirect" do
      sway_locale, = setup
      org = create(:organization, sway_locale:, name: "Old Name")
      bill = create(:bill, sway_locale:)

      patch "/organizations/#{org.id}", params: {name: "New Name", bill_id: bill.id, tab_key: "summary"}
      follow_redirect!

      expect(inertia).to have_flash(notice: "Organization renamed to New Name.")
    end

    it "does not rename when the new name collides with another org in the locale" do
      sway_locale, = setup
      create(:organization, sway_locale:, name: "Existing Org")
      org = create(:organization, sway_locale:, name: "Org To Rename")
      bill = create(:bill, sway_locale:)

      patch "/organizations/#{org.id}", params: {name: "Existing Org", bill_id: bill.id, tab_key: "summary"}

      expect(response).to have_http_status(302)
      expect(org.reload.name).to eq("Org To Rename")
    end

    it "ignores mass-assignment of sway_locale_id (name-only permit list)" do
      sway_locale, = setup
      other_locale = create(:sway_locale)
      org = create(:organization, sway_locale:, name: "Scoped Org")
      bill = create(:bill, sway_locale:)

      patch "/organizations/#{org.id}",
        params: {name: "Scoped Org Renamed", sway_locale_id: other_locale.id, bill_id: bill.id, tab_key: "summary"}

      expect(org.reload.sway_locale_id).to eq(sway_locale.id)
    end

    it "keeps the web alert flash when the name is refused" do
      sway_locale, = setup
      create(:organization, sway_locale:, name: "Existing Org")
      org = create(:organization, sway_locale:, name: "Org To Rename")

      patch "/organizations/#{org.id}", params: {name: "Existing Org"}
      follow_redirect!

      expect(inertia).to have_flash(alert: "Could not rename organization: Name has already been taken")
    end

    describe "for a bearer request" do
      let(:bearer_json_headers) do
        lambda do |user|
          authenticate_as(user).merge("Accept" => "application/json", "Content-Type" => "application/json")
        end
      end

      # @lat: [[mobile-bill-creator#Sections#The organizations section]]
      it "renames the organization and answers 200 JSON with no redirect" do
        sway_locale, user = setup
        org = create(:organization, sway_locale:, name: "Md Tenants Union")

        patch "/organizations/#{org.id}", params: {name: "Maryland Tenants Union"}.to_json, headers: bearer_json_headers.call(user)

        expect(response).to have_http_status(:ok)
        expect(response.media_type).to eq("application/json")
        expect(response.headers["Location"]).to be_nil
        expect(org.reload.name).to eq("Maryland Tenants Union")
      end

      it "answers an invalid name with 422 whose message is the alert" do
        sway_locale, user = setup
        create(:organization, sway_locale:, name: "Existing Org")
        org = create(:organization, sway_locale:, name: "Org To Rename")

        patch "/organizations/#{org.id}", params: {name: "Existing Org"}.to_json, headers: bearer_json_headers.call(user)

        expect(response).to have_http_status(:unprocessable_content)
        error = response.parsed_body.fetch("error")
        expect(error.fetch("code")).to eq("validation_failed")
        expect(error.fetch("message")).to start_with("Could not rename organization")
        expect(org.reload.name).to eq("Org To Rename")
      end

      it "answers an unknown organization with 422 and the not-found alert" do
        _sway_locale, user = setup

        patch "/organizations/0", params: {name: "Anything"}.to_json, headers: bearer_json_headers.call(user)

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.parsed_body.dig("error", "message")).to eq("Organization not found.")
      end

      it "refuses a non-admin with a forbidden JSON error" do
        sway_locale, _admin = setup
        org = create(:organization, sway_locale:, name: "Md Tenants Union")
        non_admin = create(:user)
        create(:user_legislator, user: non_admin)
        non_admin.complete!

        patch "/organizations/#{org.id}", params: {name: "Renamed", scope: "global", confirm_shared_change: true}.to_json, headers: bearer_json_headers.call(non_admin)

        expect(response).to have_http_status(:forbidden)
        expect(response.parsed_body.dig("error", "code")).to eq("forbidden")
        expect(org.reload.name).to eq("Md Tenants Union")
      end
    end
  end
end
