# frozen_string_literal: true

require_relative "../../../../app/services/legislation/adapters/generic_legislation_adapter"
require_relative "../../../../app/services/legislation/paths"
require_relative "../../../../app/services/legislation/exchange/batch"
require_relative "../../../../app/services/legislation/exchange/resolution"
require_relative "../../../../app/services/fetch_bills_service"

RSpec.describe FetchBillsService, "verified exchange lookup" do
  it "replays two current bills without a client and requests only the amended bill" do
    bill_model = Class.new
    bill_model.define_singleton_method(:find_by) { |**| raise "Unexpected bill lookup" }
    stub_const("Bill", bill_model)
    stub_const("SwayLocale", Class.new)
    locale = double("locale", id: 7, jurisdiction_rules: nil)
    catalog = double("catalog", locale: locale, session: double(id: 42))
    clock = Time.utc(2030)
    resolver = Legislation::Exchange::Resolution.new(catalog: catalog, versions: {"extract" => "1"}, clock: -> { clock })
    bills = %w[A B].to_h do |number|
      link = "https://official.example/#{number}"
      bill = double("bill", external_version: "1", link: link, title: number, extracted_text: "current")
      allow(Bill).to receive(:find_by).with(sway_locale_id: 7, legislative_session_id: 42,
        external_id: number, archived_at: nil).and_return(bill)
      allow(catalog).to receive(:lookup).with(number).and_return(
        "number" => number, "revision" => 1, "source" => link, "title" => number, "verified_at" => clock
      )
      [number, bill]
    end
    adapters = Legislation::Adapters::GenericLegislationAdapter
    adapter = double("adapter", retrieval: :legistar)
    allow(adapters).to receive(:new).and_return(adapter)
    allow(adapter).to receive(:legistar_metadata_for).and_return(nil)
    expect(Faraday).not_to receive(:new)
    fetch = lambda do |number, revision|
      described_class.import_bill(external_id: number, sway_locale: locale, exchange: resolver,
        revision: revision, faraday_conn: double("offline"))
    end

    2.times do
      bills.each { |number, bill| expect(fetch.call(number, 1)).to eq(bill) }
    end
    expect(adapters).not_to have_received(:new)
    expect(fetch.call("A", 2)).to be_nil
    expect(fetch.call("B", 1)).to eq(bills["B"])
    expect(adapters).to have_received(:new).once
    expect(adapter).to have_received(:legistar_metadata_for).once.with("A", sway_locale: locale, allow_fallback: true)
  end
end
