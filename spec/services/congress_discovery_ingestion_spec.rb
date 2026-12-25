# frozen_string_literal: true

require "rails_helper"

RSpec.describe FetchBillsService, "published Congress sponsor ingestion" do
  include ActiveSupport::Testing::TimeHelpers

  it "retries incomplete PDFs, reuses an eligible local PDF, and refreshes an explicit bill upstream" do
    travel_to(Time.zone.local(2026, 6, 1)) do
      locale = create(:sway_locale, :congress)
      create(:legislator, sway_locale: locale, external_id: "H000001")
      entry = {"congress" => 119, "type" => "HR", "number" => "1", "originChamber" => "House"}
      detail = entry.merge("title" => "Published bill", "introducedDate" => "2025-01-09",
        "sponsors" => [{"bioguideId" => "H000001"}], "textVersions" => {"count" => 1})
      conn = Faraday.new(url: "https://api.congress.gov/v3")
      stub_request(:get, %r{https://api\.congress\.gov/v3/bill/119\?}).to_return(body: {"bills" => [entry]}.to_json)
      stub_request(:get, %r{https://api\.congress\.gov/v3/bill/119/hr/1}).to_return(body: {"bill" => detail}.to_json)
      url = "https://www.govinfo.gov/content/pkg/BILLS-119hr1ih/pdf/BILLS-119hr1ih.pdf"
      partial = "%PDF-1.7\npartial"
      complete = "%PDF-1.7\n%%EOF"
      download = stub_request(:get, url).to_return({body: partial}, {body: complete}, {body: complete})
      Dir.mktmpdir do |root|
        with_app_config(:legislation, legislation_bills_raw_root: root) do
          3.times do
            run = create(:legislation_pipeline_run, sway_locale: locale, stages: ["fetch-bills"])
            described_class.new(run: run, faraday_conn: conn).call
          end
          expect(download).to have_been_requested.twice
          bill = locale.bills.find_by!(external_id: "119-hr-1")
          single = create(:legislation_pipeline_run, bill: bill, sway_locale: locale, stages: ["fetch-bills"])
          described_class.new(run: single, faraday_conn: conn).call
          expect(download).to have_been_requested.times(3)
        end
      end
    end
  end

  it "keeps a verified Congress fallback until expiry or explicit refresh" do
    travel_to(Time.zone.local(2026, 6, 1))
    locale = create(:sway_locale, :congress)
    create(:legislator, sway_locale: locale, external_id: "H000001")
    entry = {"congress" => 119, "type" => "HR", "number" => "1", "originChamber" => "House"}
    detail = entry.merge("title" => "Published bill", "introducedDate" => "2025-01-09",
      "sponsors" => [{"bioguideId" => "H000001"}], "textVersions" => {"count" => 1})
    conn = Faraday.new(url: "https://api.congress.gov/v3")
    stub_request(:get, %r{https://api\.congress\.gov/v3/bill/119\?}).to_return(body: {"bills" => [entry]}.to_json)
    stub_request(:get, %r{https://api\.congress\.gov/v3/bill/119/hr/1\?}).to_return(body: {"bill" => detail}.to_json)
    url = "https://www.congress.gov/119/bills/hr1/BILLS-119hr1eh.pdf"
    introduced = stub_request(:get, "https://www.govinfo.gov/content/pkg/BILLS-119hr1ih/pdf/BILLS-119hr1ih.pdf").to_return(status: 404)
    versions = stub_request(:get, %r{https://api\.congress\.gov/v3/bill/119/hr/1/text\?}).to_return(
      body: {"textVersions" => [{"formats" => [{"type" => "PDF", "url" => url}]}]}.to_json
    )
    download = stub_request(:get, url).to_return(body: "%PDF-1.7\n%%EOF")
    Dir.mktmpdir do |root|
      with_app_config(:legislation, legislation_bills_raw_root: root) do
        bulk = lambda do
          run = create(:legislation_pipeline_run, sway_locale: locale, stages: ["fetch-bills"])
          described_class.new(run: run, faraday_conn: conn).call
        end
        2.times { bulk.call }
        dir = Pathname(root).join(locale.name, "119-hr-1")
        expect(JSON.parse(dir.join("metadata.json").read)).to include("pdf_url" => url)
        expect(introduced).to have_been_requested.once
        expect(versions).to have_been_requested.once
        expect(download).to have_been_requested.once

        single = create(:legislation_pipeline_run, bill: locale.bills.find_by!(external_id: "119-hr-1"), sway_locale: locale, stages: ["fetch-bills"])
        described_class.new(run: single, faraday_conn: conn).call
        travel 7.days
        bulk.call
        dir.join("119-hr-1.pdf").write("%PDF-1.7\naltered\n%%EOF")
        bulk.call
        expect(introduced).to have_been_requested.times(4)
        expect(versions).to have_been_requested.times(4)
        expect(download).to have_been_requested.times(4)

        [url.sub("www.congress.gov", "example.org"), url.gsub("hr1", "hr10")].each do |invalid|
          path = dir.join("119-hr-1.pdf")
          metadata = dir.join("metadata.json")
          metadata.write(JSON.parse(metadata.read).merge("pdf_url" => invalid).to_json)
          Legislation::BillPdfCache.record(dir, Digest::SHA256.hexdigest(invalid), path.binread, path.lstat)
          bulk.call
          expect(JSON.parse(metadata.read)).to include("pdf_url" => url)
        end
        expect(introduced).to have_been_requested.times(6)
      end
    end
  end

  # @lat: [[legislation-ingestion#Published sponsor metadata]]
  it "discovers, downloads, and hydrates both chambers with their published sponsors" do
    travel_to(Time.zone.local(2026, 6, 1)) do
      locale = create(:sway_locale, :congress)
      house_sponsor = create(:legislator, sway_locale: locale, external_id: "H000001")
      senate_sponsor = create(:legislator, sway_locale: locale, external_id: "S000001")
      run = create(:legislation_pipeline_run, sway_locale: locale, stages: ["fetch-bills"])
      entries = [
        {"congress" => 119, "type" => "HR", "number" => "1", "originChamber" => "House"},
        {"congress" => 119, "type" => "S", "number" => "1", "originChamber" => "Senate"}
      ]
      stubs = Faraday::Adapter::Test::Stubs.new
      stubs.get("/v3/bill/119") { [200, {}, JSON.generate("bills" => entries)] }
      entries.zip([house_sponsor, senate_sponsor]).each do |entry, sponsor|
        type = entry.fetch("type").to_s.downcase
        detail = entry.merge("title" => "Published #{type} bill", "introducedDate" => "2025-01-09",
          "sponsors" => [{"bioguideId" => sponsor.external_id}],
          "textVersions" => {"count" => 1})
        stubs.get("/v3/bill/119/#{type}/1") { [200, {}, JSON.generate("bill" => detail)] }
        version = (type == "hr") ? "ih" : "is"
        if type == "hr"
          stubs.get("/content/pkg/BILLS-119hr1ih/pdf/BILLS-119hr1ih.pdf") { [404, {}, "missing"] }
          stubs.get("/v3/bill/119/hr/1/text") do
            [200, {}, JSON.generate("textVersions" => [{"formats" => [
              {"type" => "PDF", "url" => "https://www.congress.gov/119/bills/hr1/BILLS-119hr1eh.pdf"}
            ]}])]
          end
          stubs.get("https://www.congress.gov/119/bills/hr1/BILLS-119hr1eh.pdf") { [200, {}, "%PDF-1.7\nfixture"] }
        else
          stubs.get("/content/pkg/BILLS-119#{type}1#{version}/pdf/BILLS-119#{type}1#{version}.pdf") do
            [200, {"content-type" => "application/pdf"}, "%PDF-1.7\nfixture"]
          end
        end
      end
      conn = Faraday.new(url: "https://api.congress.gov/v3") { |f| f.adapter :test, stubs }

      Dir.mktmpdir("congress-ingestion") do |tmp|
        with_app_config(:legislation, legislation_bills_raw_root: tmp, legislation_bills_text_root: File.join(tmp, "text")) do
          expect(described_class.new(run: run, faraday_conn: conn).call.size).to eq(2)
          expect(Bill.find_by!(sway_locale: locale, external_id: "119-hr-1"))
            .to have_attributes(legislator: house_sponsor, chamber: "house")
          expect(Bill.find_by!(sway_locale: locale, external_id: "119-s-1"))
            .to have_attributes(legislator: senate_sponsor, chamber: "senate")
          expect(run.pipeline_run_bills.count).to eq(2)

          bill_run = run.pipeline_run_bills.find_by!(bill_external_id: "119-hr-1")
          house_pdf = Pathname.new(tmp).join(locale.name, "119-hr-1", "119-hr-1.pdf")
          expect(house_pdf.binread).to start_with("%PDF-")
          extractor = instance_double(MupdfExtractor, call: "A resolution expressing appreciation.")
          expect(MupdfExtractor).to receive(:new).with(house_pdf.to_s).and_return(extractor)
          RunLegislationPipelineJob.new.send(:execute_extract_text, bill_run)
          parsed_bill = Bill.find_by!(sway_locale: locale, external_id: "119-hr-1")
          expect(ParseSectionsService.new(bill: parsed_bill).call.no_sections_found).to be(true)
          expect(parsed_bill.reload.parsed_at).to be_present
          expect(parsed_bill.extracted_text).to eq("A resolution expressing appreciation.")

          entries.zip([house_sponsor, senate_sponsor]).each do |entry, sponsor|
            external_id = "119-#{entry.fetch("type").to_s.downcase}-1"
            directory = Pathname.new(tmp).join(locale.name, external_id)
            expect(directory.join("#{external_id}.pdf").binread).to start_with("%PDF-")
            disk = JSON.parse(directory.join("metadata.json").read)
            expect(disk).to include("legislator_external_id" => sponsor.external_id,
              "chamber" => entry.fetch("originChamber").to_s.downcase)
          end

          Bill.where(sway_locale: locale).destroy_all
          hydration_run = create(:legislation_pipeline_run, sway_locale: locale, stages: ["extract-text"])
          expect(described_class.new(run: hydration_run, faraday_conn: conn).seed_from_disk).to eq(2)
          expect(Bill.find_by!(sway_locale: locale, external_id: "119-hr-1"))
            .to have_attributes(legislator: house_sponsor, chamber: "house")
          expect(Bill.find_by!(sway_locale: locale, external_id: "119-s-1"))
            .to have_attributes(legislator: senate_sponsor, chamber: "senate")
          expect(hydration_run.pipeline_run_bills.count).to eq(2)
        end
      end
      stubs.verify_stubbed_calls
    end
  end

  it "isolates a per-bill PDF error, reports it to Sentry, and still downloads remaining bills" do
    travel_to(Time.zone.local(2026, 6, 1)) do
      locale = create(:sway_locale, :congress)
      sponsor = create(:legislator, sway_locale: locale, external_id: "H000001")
      run = create(:legislation_pipeline_run, sway_locale: locale, stages: ["fetch-bills"])
      entries = [
        {"congress" => 119, "type" => "HR", "number" => "11234", "originChamber" => "House"},
        {"congress" => 119, "type" => "HR", "number" => "11235", "originChamber" => "House"}
      ]

      stubs = Faraday::Adapter::Test::Stubs.new
      stubs.get("/v3/bill/119") { [200, {}, JSON.generate("bills" => entries)] }

      detail_11234 = entries[0].merge(
        "title" => "Bill without PDF",
        "introducedDate" => "2025-02-01",
        "sponsors" => [{"bioguideId" => sponsor.external_id}],
        "textVersions" => {"count" => 1}
      )
      stubs.get("/v3/bill/119/hr/11234") { [200, {}, JSON.generate("bill" => detail_11234)] }
      stubs.get("/content/pkg/BILLS-119hr11234ih/pdf/BILLS-119hr11234ih.pdf") do
        [302, {"location" => "https://www.congress.gov/"}, ""]
      end
      stubs.get("/v3/bill/119/hr/11234/text") { [200, {}, JSON.generate("textVersions" => [])] }

      detail_11235 = entries[1].merge(
        "title" => "Bill with PDF",
        "introducedDate" => "2025-01-31",
        "sponsors" => [{"bioguideId" => sponsor.external_id}],
        "textVersions" => {"count" => 1}
      )
      stubs.get("/v3/bill/119/hr/11235") { [200, {}, JSON.generate("bill" => detail_11235)] }
      stubs.get("/content/pkg/BILLS-119hr11235ih/pdf/BILLS-119hr11235ih.pdf") do
        [200, {"content-type" => "application/pdf"}, "%PDF-1.7\nsecond bill"]
      end

      conn = Faraday.new(url: "https://api.congress.gov/v3") { |f| f.adapter :test, stubs }
      allow(Sentry).to receive(:capture_exception)
      allow(SwayLogging).to receive(:warn)

      Dir.mktmpdir("congress-ingestion-isolation") do |tmp|
        with_app_config(:legislation, legislation_bills_raw_root: tmp, legislation_bills_text_root: File.join(tmp, "text")) do
          results = described_class.new(run: run, faraday_conn: conn).call
          expect(results.size).to eq(2)

          expect(Sentry).to have_received(:capture_exception).with(
            an_instance_of(BillProcessingError),
            extra: {
              run_id: run.id,
              bill_external_id: "119-hr-11234",
              sway_locale: locale.name
            }
          )
          expect(SwayLogging).to have_received(:warn).with(
            "fetch_bills.persist_bill_processing_error",
            hash_including(
              run_id: run.id,
              bill_external_id: "119-hr-11234",
              sway_locale: locale.name,
              backfillable: true
            )
          )

          missing_dir = Pathname.new(tmp).join(locale.name, "119-hr-11234")
          expect(missing_dir.join("metadata.json")).to exist
          expect(missing_dir.join("119-hr-11234.pdf")).not_to exist

          ok_pdf = Pathname.new(tmp).join(locale.name, "119-hr-11235", "119-hr-11235.pdf")
          expect(ok_pdf).to exist
          expect(ok_pdf.binread).to start_with("%PDF-")
        end
      end
      stubs.verify_stubbed_calls
    end
  end

  it "skips newly introduced bills with zero or omitted textVersions in multi-bill discovery while ingesting published ones" do
    travel_to(Time.zone.local(2026, 6, 1)) do
      locale = create(:sway_locale, :congress)
      sponsor = create(:legislator, sway_locale: locale, external_id: "H000001")
      run = create(:legislation_pipeline_run, sway_locale: locale, stages: ["fetch-bills"])
      entries = [
        {"congress" => 119, "type" => "HR", "number" => "11234", "originChamber" => "House"},
        {"congress" => 119, "type" => "HR", "number" => "11235", "originChamber" => "House"},
        {"congress" => 119, "type" => "HR", "number" => "11236", "originChamber" => "House"}
      ]

      stubs = Faraday::Adapter::Test::Stubs.new
      stubs.get("/v3/bill/119") { [200, {}, JSON.generate("bills" => entries)] }

      stubs.get("/v3/bill/119/hr/11234") do
        detail = entries[0].merge(
          "title" => "Unpublished bill with zero count",
          "introducedDate" => "2025-02-02",
          "sponsors" => [{"bioguideId" => sponsor.external_id}],
          "textVersions" => {"count" => 0}
        )
        [200, {}, JSON.generate("bill" => detail)]
      end

      stubs.get("/v3/bill/119/hr/11235") do
        detail = entries[1].merge(
          "title" => "Published bill",
          "introducedDate" => "2025-02-01",
          "sponsors" => [{"bioguideId" => sponsor.external_id}],
          "textVersions" => {"count" => 1}
        )
        [200, {}, JSON.generate("bill" => detail)]
      end
      stubs.get("/content/pkg/BILLS-119hr11235ih/pdf/BILLS-119hr11235ih.pdf") do
        [200, {"content-type" => "application/pdf"}, "%PDF-1.7\npublished"]
      end

      stubs.get("/v3/bill/119/hr/11236") do
        detail = entries[2].merge(
          "title" => "Unpublished bill without textVersions key",
          "introducedDate" => "2025-01-31",
          "sponsors" => [{"bioguideId" => sponsor.external_id}]
        )
        [200, {}, JSON.generate("bill" => detail)]
      end

      conn = Faraday.new(url: "https://api.congress.gov/v3") { |f| f.adapter :test, stubs }
      allow(SwayLogging).to receive(:info)

      Dir.mktmpdir("congress-ingestion-skip-unpublished") do |tmp|
        with_app_config(:legislation, legislation_bills_raw_root: tmp, legislation_bills_text_root: File.join(tmp, "text")) do
          results = described_class.new(run: run, faraday_conn: conn).call
          expect(results.pluck(:external_id)).to eq(["119-hr-11235"])

          expect(Bill.find_by(sway_locale: locale, external_id: "119-hr-11234")).to be_nil
          expect(run.pipeline_run_bills.find_by(bill_external_id: "119-hr-11234")).to be_nil
          expect(Bill.find_by(sway_locale: locale, external_id: "119-hr-11236")).to be_nil
          expect(run.pipeline_run_bills.find_by(bill_external_id: "119-hr-11236")).to be_nil

          expect(Bill.find_by(sway_locale: locale, external_id: "119-hr-11235")).to be_present
          expect(run.pipeline_run_bills.pluck(:bill_external_id)).to contain_exactly("119-hr-11235")

          expect(SwayLogging).to have_received(:info).with(
            "fetch_bills.congress_skip_unpublished_text",
            external_id: "119-hr-11234",
            sway_locale: locale.name
          )
          expect(SwayLogging).to have_received(:info).with(
            "fetch_bills.congress_skip_unpublished_text",
            external_id: "119-hr-11236",
            sway_locale: locale.name
          )
        end
      end
      stubs.verify_stubbed_calls
    end
  end
end
