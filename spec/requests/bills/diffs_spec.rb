# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Bill diffs", type: :request do
  include_context "SessionDouble"
  include_context "Setup"

  around do |example|
    Dir.mktmpdir do |tmp|
      with_app_config(:legislation, legislation_diffs_root: tmp) { example.run }
    end
  end

  diff_markdown = <<~MD
    # Speed Limit Update

    - **Target:** code
    - **Sections modified:** 1
    - **Sections not found:** 1
    - **Generated:** 2026-12-05

    ---

    ## Article 31 - Transit and Traffic

    ### Section 6-101 Speed Limits

    ```diff
     Residential zones:

    -Limit is 25 mph.

    +Limit is 20 mph.
    ```

    ## Unresolved References

    ### Section 9-999

    > **Section not found:** This section was referenced in the bill but could not be matched to a section in the law corpus.
  MD

  describe "GET /bills/:bill_id/diff" do
    it "returns only modified sections as JSON for public readers" do
      sway_locale, _user = setup
      bill = create(:bill, sway_locale:, external_id: "26-0500")
      path = Legislation::Paths.diff_markdown_file(bill.external_id, sway_locale: sway_locale.name)
      path.dirname.mkpath
      path.write(diff_markdown)

      get "/bills/#{bill.id}/diff", headers: {"Accept" => "application/json"}

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body["sections_modified"]).to eq(1)
      expect(body["total_additions"]).to eq(1)
      expect(body["total_deletions"]).to eq(1)
      expect(body["sections"].length).to eq(1)
      expect(body["sections"].first["status"]).to eq("modified")
      expect(body["sections"].first["lines"].length).to eq(3)
    end

    it "returns null when no diff exists on disk" do
      sway_locale, _user = setup
      bill = create(:bill, sway_locale:, external_id: "26-0501")

      get "/bills/#{bill.id}/diff", headers: {"Accept" => "application/json"}

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to be_nil
    end
  end

  describe "GET /bills/:id (Inertia bill page)" do
    it "sends eager bill_diff_summary and loads bill_diff only on partial reload" do
      sway_locale, _user = setup
      bill = create(:bill, sway_locale:, external_id: "26-0502")
      path = Legislation::Paths.diff_markdown_file(bill.external_id, sway_locale: sway_locale.name)
      path.dirname.mkpath
      path.write(diff_markdown)

      inertia_headers = {
        "X-Inertia" => "true",
        "X-Inertia-Version" => InertiaRails.configuration.version.to_s
      }

      get "/bills/#{bill.id}", headers: inertia_headers
      expect(response).to have_http_status(:ok)
      props = response.parsed_body.fetch("props")
      expect(props["bill_diff_summary"]["sections_modified"]).to eq(1)
      expect(props).not_to have_key("bill_diff")

      get "/bills/#{bill.id}",
        headers: inertia_headers.merge(
          "X-Inertia-Partial-Component" => "Bill",
          "X-Inertia-Partial-Data" => "bill_diff"
        )
      expect(response).to have_http_status(:ok)
      partial_props = response.parsed_body.fetch("props")
      expect(partial_props["bill_diff"]["sections"].length).to eq(1)
    end
  end

  describe "GET /admin/bill_creator/:id/summary (admin diff props)" do
    it "includes non-modified sections when the admin requests bill_diff" do
      sway_locale, user = setup
      sign_in(user)
      bill = create(:bill, sway_locale:, external_id: "26-0503")
      path = Legislation::Paths.diff_markdown_file(bill.external_id, sway_locale: sway_locale.name)
      path.dirname.mkpath
      path.write(diff_markdown)

      inertia_headers = {
        "X-Inertia" => "true",
        "X-Inertia-Version" => InertiaRails.configuration.version.to_s
      }

      get "/admin/bill_creator/#{bill.id}/summary", headers: inertia_headers
      expect(response).to have_http_status(:ok)
      props = response.parsed_body.fetch("props")
      expect(props["bill_diff_summary"]["sections_modified"]).to eq(1)
      expect(props["bill_diff_summary"]["sections_not_found"]).to eq(1)
      expect(props).not_to have_key("bill_diff")

      get "/admin/bill_creator/#{bill.id}/summary",
        headers: inertia_headers.merge(
          "X-Inertia-Partial-Component" => Pages::BILL_CREATOR,
          "X-Inertia-Partial-Data" => "bill_diff"
        )
      expect(response).to have_http_status(:ok)
      admin_diff = response.parsed_body.dig("props", "bill_diff")
      expect(admin_diff["sections"].pluck("status")).to eq(%w[modified section_not_found])
    end
  end
end
