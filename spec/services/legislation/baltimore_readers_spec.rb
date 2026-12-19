# frozen_string_literal: true

require "rails_helper"

RSpec.describe Legislation::BaltimoreReaders do
  it "links only missing text to its matter and imports a matching council reader once" do
    locale = create(:sway_locale, :baltimore)
    bill = create(:bill, sway_locale: locale, external_id: "26-0270", extracted_text: nil)
    create(:bill, sway_locale: locale, external_id: "26-0271", extracted_text: "Existing")
    Dir.mktmpdir do |root|
      with_app_config(:legislation, legislation_root: root) do
        dir = Pathname(root)
        metadata = Legislation::Paths.bill_metadata_file(bill.external_id, sway_locale: locale.name)
        metadata.dirname.mkpath
        metadata.write({external_id: bill.external_id, matter_id: 10730}.to_json)
        readers = described_class.new(dir)
        expect(readers.missing).to eq({"26-0270" => 10730})
        pdf = dir.join("26-0270.pdf")
        pdf.write("%PDF-1.4")
        text = "CITY OF BALTIMORE\nCOUNCIL BILL 26-0270\n(First Reader)\nA BILL ENTITLED\n1\nAN ORDINANCE concerning public records\nSECTION 1. BE IT ORDAINED BY THE MAYOR AND CITY COUNCIL OF BALTIMORE"
        extractor = instance_double(MupdfExtractor)
        allow(MupdfExtractor).to receive(:new).with(pdf.to_s).and_return(extractor)
        allow(extractor).to receive(:call).and_return(text.sub("0270", "0271"), text)
        expect(readers.import).to eq({"26-0270" => "unrecognized reader"})
        expect(bill.reload.extracted_text).to be_nil
        expect(readers.import).to eq({"26-0270" => "imported"})
        expect(bill.reload.extracted_text).to eq(text)
        expect(Legislation::Paths.bill_text_file(bill.external_id, sway_locale: locale.name).read).to eq(text)
        expect(readers.import).to be_empty
      end
    end
  end
end
