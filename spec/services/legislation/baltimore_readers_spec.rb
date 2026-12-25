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
        [text.sub("0270", "0271"), "Cover memo\f#{text}"].each do |invalid|
          allow(extractor).to receive(:call).and_return(invalid)
          expect(readers.import).to eq({"26-0270" => "unrecognized reader"})
          expect(bill.reload.extracted_text).to be_nil
        end
        allow(extractor).to receive(:call).and_return(text)
        expect(readers.import).to eq({"26-0270" => "imported"})
        expect(bill.reload.extracted_text).to eq(text)
        expect(Legislation::Paths.bill_text_file(bill.external_id, sway_locale: locale.name).read).to eq(text)
        expect(readers.import).to be_empty
      end
    end
  end

  it "recognizes an ordinance with further ordained in its first section" do
    locale = create(:sway_locale, :baltimore)
    bill = create(:bill, sway_locale: locale, external_id: "26-0277", extracted_text: nil)
    Dir.mktmpdir do |root|
      with_app_config(:legislation, legislation_root: root) do
        dir = Pathname(root)
        pdf = dir.join("26-0277.pdf")
        pdf.write("%PDF-1.4")
        text = "CITY OF BALTIMORE\nCOUNCIL BILL 26-0277\n(First Reader)\nSECTION 1. AND BE IT FURTHER ORDAINED, That"
        allow(MupdfExtractor).to receive(:new).with(pdf.to_s).and_return(instance_double(MupdfExtractor, call: text))
        expect(described_class.new(dir).import).to eq({"26-0277" => "imported"})
        expect(bill.reload.extracted_text).to eq(text)
      end
    end
  end

  it "reuses matching shared extraction only for a PDF staged by the API collector" do
    locale = create(:sway_locale, :baltimore)
    bill = create(:bill, sway_locale: locale, external_id: "26-0277", extracted_text: nil)
    shared = class_double("Legislation::SharedBillAssets").as_stubbed_const
    Dir.mktmpdir do |root|
      with_app_config(:legislation, legislation_root: root) do
        dir = Pathname(root)
        pdf = dir.join("26-0277.pdf")
        pdf.write("%PDF-1.4")
        digest = Digest::SHA256.file(pdf.to_s).hexdigest
        provenance = dir.join("26-0277.api.sha256")
        provenance.write(Digest::SHA256.hexdigest("another file"))
        reader = described_class.new(dir)
        text = "CITY OF BALTIMORE\nCOUNCIL BILL 26-0277\n(Second Reader)\nSECTION 1. BE IT ORDAINED, café permits"
        extractor = instance_double(MupdfExtractor, call: text.sub("0277", "0278"))
        allow(MupdfExtractor).to receive(:new).with(pdf.to_s).and_return(extractor)
        expect(reader.import).to eq({"26-0277" => "unrecognized reader"})

        provenance.write(digest)
        expect(reader.import).to eq({"26-0277" => "unrecognized reader"})

        provenance.write("public-v1:#{digest}")
        expect(shared).to receive(:fetch).with(
          kind: "text",
          key: "mupdf/#{MupdfExtractor::TEXT_CACHE_VERSION}/#{digest}",
          ttl: 30.days.to_i,
          provider: "legistar",
          validate: anything,
          max_bytes: Legistar::AttachmentFetch::MAX_ATTACHMENT_BYTES
        ) do |validate:, **|
          expect(validate.call(text.sub("0277", "0278").b)).to be false
          expect(validate.call(text.b + MupdfExtractor::OCR_PAGE_TRUNCATION_NOTICE)).to be false
          expect(validate.call(text.b + "\xff".b)).to be false
          expect(validate.call(text.b + "\0")).to be false
          expect(validate.call(text.b)).to be true
          text.b
        end
        expect(reader.import).to eq({"26-0277" => "imported"})
        expect(bill.reload.extracted_text).to eq(text)
        expect(extractor).to have_received(:call).twice
      end
    end
  end

  [true, false].each do |cache_hit|
    it "uses local extraction if a manual replacement appears during a #{cache_hit ? "shared read" : "cache fill"}" do
      locale = create(:sway_locale, :baltimore)
      bill = create(:bill, sway_locale: locale, external_id: "26-0277", extracted_text: nil)
      Dir.mktmpdir do |root|
        with_app_config(:legislation, legislation_root: root) do
          dir = Pathname(root)
          pdf = dir.join("26-0277.pdf")
          pdf.write("%PDF-1.4")
          pdf.sub_ext(".api.sha256").write("public-v1:#{Digest::SHA256.hexdigest(pdf.binread)}")
          public_text = "CITY OF BALTIMORE COUNCIL BILL 26-0277 (Second Reader)\nSECTION 1. BE IT ORDAINED, public text"
          manual_text = public_text.sub("public text", "manual text")
          extractor = instance_double(MupdfExtractor)
          allow(MupdfExtractor).to receive(:new).with(pdf.to_s).and_return(extractor)
          allow(extractor).to receive(:call) do
            pdf.write("%PDF-1.4 manual copy")
            manual_text
          end
          expect(Legislation::SharedBillAssets).to receive(:fetch) do |validate:, **, &origin|
            # @type var origin: ^() -> String?
            if cache_hit
              pdf.write("%PDF-1.4 replacement")
              expect(validate.call(public_text)).to be false
              public_text
            else
              expect(origin.call).to be_nil
              nil
            end
          end
          expect(described_class.new(dir).import).to eq({"26-0277" => "imported"})
          expect(bill.reload.extracted_text).to eq(manual_text)
        end
      end
    end
  end
end
