# frozen_string_literal: true

require "rails_helper"

RSpec.describe "DocketCity hearing discovery" do
  let(:bill) { create(:bill, external_id: "26-0123", sway_locale: create(:sway_locale, :baltimore)) }
  let(:hearings_artifact) { Legislation::Paths.hearings_file(bill.external_id, sway_locale: bill.sway_locale.name) }
  let(:client) { instance_double(Legislation::DocketCity) }

  html = <<~HTML
    <main><div class="mono">26-0123</div>
      <h2>Where it was heard</h2>
      <a class="row" href="/md/baltimore/meeting/123">
        <span class="row-title">Housing &amp; Budget</span><span class="row-meta"><span>Dec 1, 2026</span></span>
      </a>
      <a class="row" href="/md/other/meeting/42"><span class="row-title">Foreign</span></a>
      <a href="https://baltimore.legistar.com/Gateway.aspx?M=L&amp;ID=42">Full text &amp; attachments</a>
    </main>
  HTML

  around do |example|
    Dir.mktmpdir do |root|
      with_app_config(:legislation, legistar_enabled: false, legislation_hearings_root: root) { example.run }
    end
  end

  before do
    allow(Legislation::DocketCity).to receive(:new).with(jurisdiction: "md/baltimore", client: "baltimore").and_return(client)
    allow(client).to receive(:matters).and_return([{"MatterFile" => "26-0123", "DocketCitySlug" => "bill-123"}])
    allow(client).to receive(:legislation_page).with("bill-123").and_return(html)
  end

  it "keeps verified evidence intact and records only local meeting links as incomplete" do
    mirror = hearings_artifact.sub_ext(".docket_city.json")
    hearings_artifact.dirname.mkpath
    hearings_artifact.write("original hearings")
    provisioning = bill.bill_llm_provisioning || bill.create_bill_llm_provisioning!
    provisioning.update!(extracted_testimony: "original letter")
    expect(FetchHearingsService.new(bill: bill).call).to eq(:docket_city_incomplete)
    expect(hearings_artifact.read).to eq("original hearings")
    expect(provisioning.reload.extracted_testimony).to eq("original letter")
    expect(JSON.parse(mirror.read)).to include(
      "source" => "docket_city", "testimony_available" => false,
      "events" => [include("EventDate" => "2026-12-01", "EventBodyName" => "Housing & Budget",
        "source_url" => "https://www.docketcity.com/md/baltimore/meeting/123")]
    )
  end

  it "uses the configured tenant and a verified bill link for Annapolis" do
    locale = create(:sway_locale, city: "annapolis", state: "maryland", country: "united_states")
    ordinance = create(:bill, external_id: "O-9-26", sway_locale: locale)
    path = Legislation::Paths.hearings_file(ordinance.external_id, sway_locale: locale.name).sub_ext(".docket_city.json")
    expect(Legislation::DocketCity).to receive(:new).with(jurisdiction: "md/annapolis", client: "annapolismd").and_return(client)
    allow(client).to receive(:matters).and_return([{"MatterFile" => "O-9-26", "DocketCitySlug" => "o-9-26"}])
    allow(client).to receive(:legislation_page).with("o-9-26").and_return(html.sub("26-0123", "O-9-26").sub("md/baltimore", "md/annapolis"))
    expect(FetchHearingsService.new(bill: ordinance).call).to eq(:docket_city_incomplete)
    expect(JSON.parse(path.read).fetch("events").sole.fetch("source_url")).to eq("https://www.docketcity.com/md/annapolis/meeting/123")
  end

  it "preserves prior evidence when a page belongs to another bill or has no meetings" do
    mirror = hearings_artifact.sub_ext(".docket_city.json")
    mirror.dirname.mkpath
    mirror.write("previous evidence")
    allow(client).to receive(:legislation_page).and_return(html.sub("26-0123", "26-9999"), "<main></main>")
    2.times do
      expect(FetchHearingsService.new(bill: bill).call).to eq(:docket_city_incomplete)
      expect(mirror.read).to eq("previous evidence")
    end
    expect(hearings_artifact).not_to exist
  end

  it "reports unavailable coverage when DocketCity fails and skips attachment retries" do
    allow(client).to receive(:matters).and_raise(Legislation::DocketCity::Error, "HTTP 403")
    service = FetchHearingsService.new(bill: bill)
    expect(service.call).to eq(:docket_city_incomplete)
    expect(service.retry_single_attachment!(attachment_id: 3, url: "https://baltimore.legistar1.com/3.pdf", filename: "3.pdf")).to be(false)
    expect(hearings_artifact).not_to exist
    expect(hearings_artifact.sub_ext(".docket_city.json")).not_to exist
  end
end
