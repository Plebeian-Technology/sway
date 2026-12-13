# frozen_string_literal: true

require "rails_helper"

RSpec.describe "DocketCity hearing discovery" do
  # @type self: DocketCityHearingsSpecContext
  let(:bill) { create(:bill, external_id: "26-0123", sway_locale: create(:sway_locale, :baltimore)) }
  let(:hearings_artifact) { Legislation::Paths.hearings_file(bill.external_id, sway_locale: bill.sway_locale.name) }
  let(:client) { instance_double(Legislation::DocketCity) }

  let(:mirror) { hearings_artifact.dirname.join("docket_city", hearings_artifact.basename) }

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
    hearings_artifact.dirname.mkpath
    hearings_artifact.write("original hearings")
    provisioning = bill.bill_llm_provisioning || bill.create_bill_llm_provisioning!
    provisioning.update!(extracted_testimony: "original letter")
    expect(FetchHearingsService.new(bill: bill).call).to have_attributes(summary: include("found 1 meeting"))
    expect(hearings_artifact.read).to eq("original hearings")
    expect(provisioning.reload.extracted_testimony).to eq("original letter")
    expect(JSON.parse(mirror.read)).to include(
      "source" => "docket_city", "testimony_available" => false,
      "events" => [{"EventDate" => "2026-12-01", "EventBodyName" => "Housing & Budget",
                    "source_url" => "https://www.docketcity.com/md/baltimore/meeting/123"}]
    )
  end

  it "records published action and outcome as source evidence for the meeting" do
    meeting = <<~HTML
      <a class="row" href="/md/baltimore/meeting/25">
        <span class="row-title">Land Use &amp; Transportation Committee</span>
        <span class="row-meta"><span>Oct 22, 2026</span>
          <span class="dot">Recommended Favorably</span>
          <span class="pill plain">Pass</span></span></a>
      <a class="row" href="/md/baltimore/meeting/25">
        <span class="row-title">Land Use &amp; Transportation Committee</span>
        <span class="row-meta"><span>Oct 22, 2026</span><span class="dot">Hearing Held</span></span></a>
    HTML
    allow(client).to receive(:legislation_page).and_return(html.sub("</main>", "#{meeting}</main>"))

    expect(FetchHearingsService.new(bill: bill).call).to have_attributes(summary: include("found 2 meetings"))
    events = JSON.parse(mirror.read).fetch("events")
    expect(events).to include({
      "EventDate" => "2026-10-22",
      "EventBodyName" => "Land Use & Transportation Committee",
      "source_url" => "https://www.docketcity.com/md/baltimore/meeting/25",
      "action" => "Recommended Favorably",
      "outcome" => "Pass"
    }, {
      "EventDate" => "2026-10-22",
      "EventBodyName" => "Land Use & Transportation Committee",
      "source_url" => "https://www.docketcity.com/md/baltimore/meeting/25",
      "action" => "Hearing Held"
    })
  end

  it "keeps another bill's official hearing file separate even if its ID ends in .docket_city" do
    other = Legislation::Paths.hearings_file("26-0123.docket_city", sway_locale: bill.sway_locale.name)
    other.dirname.mkpath
    other.write("other official hearings")
    FetchHearingsService.new(bill: bill).call
    expect(other.read).to eq("other official hearings")
    expect(mirror).to exist
  end

  it "ignores an invalid meeting date while recording the remaining valid meetings" do
    invalid = <<~HTML
      <a class="row" href="/md/baltimore/meeting/321">
        <span class="row-title">Council</span><span class="row-meta"><span>Feb 30, 2026</span></span>
      </a>
    HTML
    allow(client).to receive(:legislation_page).and_return(html.sub("</main>", "#{invalid}</main>"))

    expect(FetchHearingsService.new(bill: bill).call).to have_attributes(summary: include("found 1 meeting"))
    expect(JSON.parse(mirror.read).fetch("events").sole).to include("EventDate" => "2026-12-01")
  end

  it "uses the configured tenant and a verified bill link for Annapolis" do
    locale = create(:sway_locale, city: "annapolis", state: "maryland", country: "united_states")
    ordinance = create(:bill, external_id: "O-9-26", sway_locale: locale)
    path = Legislation::Paths.hearings.join(locale.name, "docket_city", "O-9-26.json")
    expect(Legislation::DocketCity).to receive(:new).with(jurisdiction: "md/annapolis", client: "annapolismd").and_return(client)
    allow(client).to receive(:matters).and_return([{"MatterFile" => "O-9-26", "DocketCitySlug" => "o-9-26"}])
    allow(client).to receive(:legislation_page).with("o-9-26").and_return(html.sub("26-0123", "O-9-26").sub("md/baltimore", "md/annapolis"))
    expect(FetchHearingsService.new(bill: ordinance).call).to have_attributes(summary: include("found 1 meeting"))
    expect(JSON.parse(path.read).fetch("events").sole.fetch("source_url")).to eq("https://www.docketcity.com/md/annapolis/meeting/123")
  end

  it "preserves prior evidence when a page belongs to another bill or has no meetings" do
    mirror.dirname.mkpath
    mirror.write("previous evidence")
    allow(client).to receive(:legislation_page).and_return(html.sub("26-0123", "26-9999"), "<main></main>")
    2.times do
      expect(FetchHearingsService.new(bill: bill).call).to have_attributes(summary: nil)
      expect(mirror.read).to eq("previous evidence")
    end
    expect(hearings_artifact).not_to exist
  end

  it "reports unavailable coverage when DocketCity fails and skips attachment retries" do
    allow(client).to receive(:matters).and_raise(Legislation::DocketCity::Error, "HTTP 403")
    service = FetchHearingsService.new(bill: bill)
    expect(service.call).to have_attributes(summary: nil)
    expect(service.retry_single_attachment!(attachment_id: 3, url: "https://baltimore.legistar1.com/3.pdf", filename: "3.pdf")).to be(false)
    expect(hearings_artifact).not_to exist
    expect(mirror).not_to exist
  end
end
