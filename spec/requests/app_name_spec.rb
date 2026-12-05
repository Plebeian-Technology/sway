# frozen_string_literal: true

require "rails_helper"

# @lat: [[app-name#Where the name appears]]
RSpec.describe "The app's name", type: :request do
  let(:inertia_headers) do
    {
      "X-Inertia" => "true",
      "X-Inertia-Version" => InertiaRails.configuration.version.to_s
    }
  end

  it "titles a page with no title of its own sway.vote" do
    get "/", headers: inertia_headers

    expect(inertia).to render_component(Pages::HOME)
    expect(inertia.props[:title]).to eq("sway.vote")
    expect(inertia.props[:meta]).to include(a_hash_including(property: "og:title", content: "sway.vote"))
  end

  it "keeps Remember in November as the description, not the name" do
    get "/", headers: inertia_headers

    expect(inertia).to render_component(Pages::HOME)
    expect(inertia.props[:meta]).to include(a_hash_including(name: "description", content: "Remember in November"))
  end

  context "on a page that sets its own title" do
    include_context "SessionDouble"
    include_context "Setup"

    it "keeps the page's title out of the description" do
      setup

      get "/bills", headers: inertia_headers

      expect(inertia).to render_component(Pages::BILLS)
      expect(inertia.props[:title]).not_to eq("sway.vote")
      expect(inertia.props[:meta]).to include(a_hash_including(name: "description", content: "Remember in November"))
      expect(inertia.props[:meta]).to include(a_hash_including(property: "og:description", content: "Remember in November"))
    end
  end

  it "installs the web app as sway.vote" do
    manifest = JSON.parse(Rails.public_path.join("manifest.json").read)

    expect(manifest).to include("name" => "sway.vote", "short_name" => "sway.vote")
  end
end
