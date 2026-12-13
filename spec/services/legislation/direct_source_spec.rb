# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Municipal source selection" do
  it "defaults to direct catalogs and hearing evidence for each declared municipality" do
    with_env("LEGISTAR_ENABLED" => nil) do
      with_app_config(:legislation) do
        expect(Sway::Settings.legislation.legistar_enabled).to be(false)
        {"annapolis" => "annapolismd", "baltimore" => "baltimore"}.each do |city, client|
          rules = SwayLocale::JurisdictionRulesRegistry.fetch("#{city}-maryland-united_states")
          [rules.legislation_rules, rules.hearings_rules].each do |config|
            expect(config).to include(docket_city_jurisdiction: "md/#{city}", docket_city_client: client)
            expect(Legislation::DocketCity.direct?(config || {})).to be(true)
          end
        end
        expect(Legislation::DocketCity.direct?({retrieval: "congress_dot_gov"})).to be(false)
      end
    end
  end

  it "finishes a municipal run with meeting evidence and a visible testimony gap" do
    locale = create(:sway_locale, :baltimore)
    bill = create(:bill, sway_locale: locale, external_id: "26-0231")
    run = create(:legislation_pipeline_run, bill: bill, sway_locale: locale,
      stages: %w[fetch-bills fetch-hearings clean-testimony], download_missing_assets: true)
    row = {file_no: bill.external_id, title: "Proposed ordinance", type: "Ordinance",
           status: "In Committee", intro_date: Date.current.iso8601, slug: "26-0231",
           source_url: "https://baltimore.legistar.com/Gateway.aspx?M=L&ID=1223"}
    stub_request(:get, "https://www.docketcity.com/api/v1/jurisdictions/md/baltimore/legislation?limit=200&page=1")
      .to_return(body: {results: [row]}.to_json)
    stub_request(:get, "https://www.docketcity.com/md/baltimore/legislation/26-0231").to_return(body: <<~HTML)
      <main><div class="mono">26-0231</div><h2>Where it was heard</h2>
        <a class="row" href="/md/baltimore/meeting/321">
          <span class="row-title">Council</span><span class="row-meta"><span>Dec 1, 2026</span></span>
        </a>
      </main>
    HTML
    Dir.mktmpdir do |root|
      with_app_config(:legislation, legistar_enabled: false, legislation_root: root) do
        RunLegislationPipelineJob.perform_now(run.id)
        expect(run.reload.status).to eq("partial")
        expect(run.error_message).to include("DocketCity")
        path = Legislation::Paths.hearings_file(bill.external_id, sway_locale: locale.name)
        expect(JSON.parse(path.sub_ext(".docket_city.json").read).fetch("events").first).to include("EventBodyName" => "Council")
        expect(Legislation::Traffic.rows(run).pluck(:provider).uniq).to eq(["docket_city"])
      end
    end
  end

  it "blocks API, gateway and document requests outside a tracked run" do
    with_app_config(:legislation, legistar_enabled: false) do
      %w[webapi.legistar.com annapolismd.legistar.com baltimore.legistar1.com].each do |host|
        request = stub_request(:get, "https://#{host}/test")
        expect { Sway::FaradayStack.plain.get("https://#{host}/test") }.to raise_error(Legislation::ProviderGate::Deferred)
        expect(request).not_to have_been_requested
      end
    end
  end

  it "restores the configured upstream when explicitly enabled" do
    with_app_config(:legislation, legistar_enabled: true) do
      rules = SwayLocale::JurisdictionRulesRegistry.fetch("annapolis-maryland-united_states")
      expect(Legislation::DocketCity.direct?(rules.legislation_rules || {})).to be(false)
      expect(Legislation::DocketCity.direct?(rules.hearings_rules || {})).to be(false)
    end
  end
end
