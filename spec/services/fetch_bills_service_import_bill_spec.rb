# frozen_string_literal: true

require "rails_helper"

RSpec.describe FetchBillsService, ".import_bill" do
  include ActiveSupport::Testing::TimeHelpers

  let(:import_congress_locale) { create(:sway_locale, :congress) }
  let(:import_baltimore_locale) { create(:sway_locale, :baltimore) }
  let(:import_maryland_locale) do
    loc = create(:sway_locale, :maryland)
    create(
      :legislative_session,
      sway_locale: loc,
      name: "2026 Regular Session",
      start_date: Date.new(2026, 1, 14),
      end_date: Date.new(2027, 1, 13),
      active: true
    )
    loc.reload
  end

  def import_congress_connection(stubs)
    Faraday.new(url: "https://api.congress.gov/v3") { |f| f.adapter :test, stubs }
  end

  def import_maryland_connection(stubs)
    Faraday.new(url: "https://mgaleg.maryland.gov") { |f| f.adapter :test, stubs }
  end

  def import_legistar_connection
    Faraday.new(url: "https://webapi.legistar.com/v1") { |f| f.adapter Faraday.default_adapter }
  end

  def congress_bill_detail_payload(bioguide_id:, title: "Imported Senate Bill", origin_chamber: "Senate", text_count: 1)
    {
      "bill" => {
        "congress" => 119,
        "type" => "S",
        "number" => "5653",
        "title" => title,
        "originChamber" => origin_chamber,
        "introducedDate" => "2026-04-15",
        "sponsors" => [{"bioguideId" => bioguide_id}],
        "textVersions" => {"count" => text_count}
      }
    }
  end

  describe "Congress" do
    let!(:import_senate_sponsor) do
      create(:legislator, sway_locale: import_congress_locale, external_id: "S000001")
    end

    it "discovers one bill by external ID, persists its Bill row without creating pipeline runs or disk artifacts" do
      travel_to(Time.zone.local(2026, 6, 1)) do
        stubs = Faraday::Adapter::Test::Stubs.new
        stubs.get("/v3/bill/119/s/5653") do
          [200, {"content-type" => "application/json"}, congress_bill_detail_payload(bioguide_id: import_senate_sponsor.external_id).to_json]
        end
        conn = import_congress_connection(stubs)

        Dir.mktmpdir("import-bill-congress") do |tmp|
          with_app_config(:legislation, legislation_bills_raw_root: tmp) do
            bill = nil #: Bill?
            expect {
              bill = described_class.import_bill(
                external_id: "119-s-5653",
                sway_locale: import_congress_locale,
                faraday_conn: conn
              )
            }.to change { Bill.where(sway_locale: import_congress_locale).count }.by(1)
              .and change { LegislationPipelineRun.count }.by(0)
              .and change { PipelineRunBill.count }.by(0)

            expect(bill).to be_a(Bill)
            expect(bill).to be_persisted
            expect(bill).to have_attributes(
              external_id: "119-s-5653",
              sway_locale: import_congress_locale,
              chamber: "senate",
              legislator: import_senate_sponsor,
              title: "Imported Senate Bill"
            )
            expect(Pathname.new(tmp).join(import_congress_locale.name, "119-s-5653").exist?).to be(false)
          end
        end

        stubs.verify_stubbed_calls
      end
    end

    it "updates the existing Bill row when called twice without creating a duplicate" do
      travel_to(Time.zone.local(2026, 6, 1)) do
        stubs = Faraday::Adapter::Test::Stubs.new
        stubs.get("/v3/bill/119/s/5653") do
          [200, {"content-type" => "application/json"}, congress_bill_detail_payload(bioguide_id: import_senate_sponsor.external_id, title: "Initial Title").to_json]
        end
        stubs.get("/v3/bill/119/s/5653") do
          [200, {"content-type" => "application/json"}, congress_bill_detail_payload(bioguide_id: import_senate_sponsor.external_id, title: "Updated Title").to_json]
        end
        conn = import_congress_connection(stubs)

        first_bill = described_class.import_bill(
          external_id: "119-s-5653",
          sway_locale: import_congress_locale,
          faraday_conn: conn
        )
        second_bill = nil #: Bill?
        expect {
          second_bill = described_class.import_bill(
            external_id: "119-s-5653",
            sway_locale: import_congress_locale,
            faraday_conn: conn
          )
        }.not_to change { Bill.count }

        expect(second_bill&.id).to eq(first_bill&.id)
        expect(second_bill&.reload&.title).to eq("Updated Title")
        stubs.verify_stubbed_calls
      end
    end

    it "normalizes mixed-case Congress IDs to the canonical lowercase external_id" do
      travel_to(Time.zone.local(2026, 6, 1)) do
        stubs = Faraday::Adapter::Test::Stubs.new
        stubs.get("/v3/bill/119/s/5653") do
          [200, {"content-type" => "application/json"}, congress_bill_detail_payload(bioguide_id: import_senate_sponsor.external_id).to_json]
        end
        conn = import_congress_connection(stubs)

        bill = described_class.import_bill(
          external_id: "119-S-5653",
          sway_locale: import_congress_locale,
          faraday_conn: conn
        )

        expect(bill&.external_id).to eq("119-s-5653")
        stubs.verify_stubbed_calls
      end
    end

    it "builds the default Faraday connection for the supplied sway_locale when faraday_conn is omitted" do
      travel_to(Time.zone.local(2026, 6, 1)) do
        stub_request(:get, %r{\Ahttps://api\.congress\.gov/v3/bill/119/s/5653})
          .to_return(
            status: 200,
            headers: {"Content-Type" => "application/json"},
            body: congress_bill_detail_payload(bioguide_id: import_senate_sponsor.external_id).to_json
          )

        bill = described_class.import_bill(
          external_id: "119-s-5653",
          sway_locale: import_congress_locale
        )

        expect(bill).to have_attributes(
          external_id: "119-s-5653",
          sway_locale: import_congress_locale
        )
      end
    end

    it "returns nil without creating a Bill when Congress detail returns HTTP 404" do
      travel_to(Time.zone.local(2026, 6, 1)) do
        stubs = Faraday::Adapter::Test::Stubs.new
        stubs.get("/v3/bill/119/s/5653") { [404, {}, JSON.generate("error" => "Not found")] }
        conn = import_congress_connection(stubs)

        result = nil #: Bill?
        expect {
          result = described_class.import_bill(
            external_id: "119-s-5653",
            sway_locale: import_congress_locale,
            faraday_conn: conn
          )
        }.not_to change { Bill.count }

        expect(result).to be_nil
        stubs.verify_stubbed_calls
      end
    end

    it "returns nil without creating a Bill when Congress detail returns HTTP 400" do
      travel_to(Time.zone.local(2026, 6, 1)) do
        stubs = Faraday::Adapter::Test::Stubs.new
        stubs.get("/v3/bill/119/sx/1") { [400, {}, JSON.generate("error" => "Bad bill type")] }
        conn = import_congress_connection(stubs)

        result = nil #: Bill?
        expect {
          result = described_class.import_bill(
            external_id: "119-sx-1",
            sway_locale: import_congress_locale,
            faraday_conn: conn
          )
        }.not_to change { Bill.count }

        expect(result).to be_nil
        stubs.verify_stubbed_calls
      end
    end

    it "propagates non-not-found BillProcessingError and Faraday::Error unchanged" do
      travel_to(Time.zone.local(2026, 6, 1)) do
        server_error_stubs = Faraday::Adapter::Test::Stubs.new
        server_error_stubs.get("/v3/bill/119/s/5653") { [500, {}, "Internal Server Error"] }

        expect {
          described_class.import_bill(
            external_id: "119-s-5653",
            sway_locale: import_congress_locale,
            faraday_conn: import_congress_connection(server_error_stubs)
          )
        }.to raise_error(BillProcessingError, /Congress\.gov HTTP 500/)

        timeout_stubs = Faraday::Adapter::Test::Stubs.new
        timeout_stubs.get("/v3/bill/119/s/5653") { raise Faraday::TimeoutError, "timed out" }

        expect {
          described_class.import_bill(
            external_id: "119-s-5653",
            sway_locale: import_congress_locale,
            faraday_conn: import_congress_connection(timeout_stubs)
          )
        }.to raise_error(Faraday::TimeoutError, "timed out")
      end
    end

    it "returns nil with no HTTP request when the external ID is malformed" do
      travel_to(Time.zone.local(2026, 6, 1)) do
        conn = instance_double(Faraday::Connection)
        expect(conn).not_to receive(:get)

        result = nil #: Bill?
        expect {
          result = described_class.import_bill(
            external_id: "not-an-id",
            sway_locale: import_congress_locale,
            faraday_conn: conn
          )
        }.not_to change { Bill.count }

        expect(result).to be_nil
      end
    end

    it "returns nil and leaves an archived Bill row unchanged" do
      travel_to(Time.zone.local(2026, 6, 1)) do
        archived = create(
          :bill,
          sway_locale: import_congress_locale,
          external_id: "119-s-5653",
          title: "Archived Original Title",
          archived_at: 1.day.ago
        )
        stubs = Faraday::Adapter::Test::Stubs.new
        stubs.get("/v3/bill/119/s/5653") do
          [200, {"content-type" => "application/json"}, congress_bill_detail_payload(bioguide_id: import_senate_sponsor.external_id, title: "New Upstream Title").to_json]
        end
        conn = import_congress_connection(stubs)

        result = nil #: Bill?
        expect {
          result = described_class.import_bill(
            external_id: "119-s-5653",
            sway_locale: import_congress_locale,
            faraday_conn: conn
          )
        }.not_to change { Bill.unscoped.count }

        expect(result).to be_nil
        reloaded = Bill.unscoped.find(archived.id)
        expect(reloaded.title).to eq("Archived Original Title")
        expect(reloaded.archived_at).to be_present
        stubs.verify_stubbed_calls
      end
    end

    it "raises IngestionError and creates no Bill when the sponsor bioguide ID is not in the roster" do
      travel_to(Time.zone.local(2026, 6, 1)) do
        stubs = Faraday::Adapter::Test::Stubs.new
        stubs.get("/v3/bill/119/s/5653") do
          [200, {"content-type" => "application/json"}, congress_bill_detail_payload(bioguide_id: "Z999999").to_json]
        end
        conn = import_congress_connection(stubs)

        expect {
          described_class.import_bill(
            external_id: "119-s-5653",
            sway_locale: import_congress_locale,
            faraday_conn: conn
          )
        }.to raise_error(LegislationIngestionService::IngestionError, /Z999999/)
          .and change { Bill.count }.by(0)

        stubs.verify_stubbed_calls
      end
    end
  end

  describe "Legistar" do
    let!(:import_baltimore_council_president) do
      district = import_baltimore_locale.districts.find_or_create_by!(name: "at-large")
      legislator = create(
        :legislator,
        district: district,
        external_id: "baltimore-council-president-import-test"
      )
      create(:legislator_term, legislator: legislator, district: district, title: "Council President")
      legislator
    end

    it "looks up one Baltimore matter by MatterFile, persists its Bill row, and makes no other Matters request" do
      matters_stub = stub_request(:get, "https://webapi.legistar.com/v1/baltimore/Matters")
        .with(query: {"$filter" => "MatterFile eq '26-0001'", "$top" => "1"})
        .to_return(
          status: 200,
          headers: {"Content-Type" => "application/json"},
          body: [
            {
              "MatterId" => 501,
              "MatterFile" => "26-0001",
              "MatterTitle" => "Baltimore Clean Streets Ordinance",
              "MatterIntroDate" => "2026-03-10T00:00:00",
              "MatterTypeName" => "Ordinance",
              "MatterStatusName" => "In Committee"
            }
          ].to_json
        )
      attachments_stub = stub_request(:get, "https://webapi.legistar.com/v1/baltimore/Matters/501/Attachments")
        .to_return(
          status: 200,
          headers: {"Content-Type" => "application/json"},
          body: [
            {
              "MatterAttachmentName" => "26-0001 1st Reader",
              "MatterAttachmentFileName" => "26-0001.pdf",
              "MatterAttachmentHyperlink" => "https://legistar.blob.test/26-0001.pdf",
              "MatterAttachmentLastModifiedUtc" => "2026-03-11T00:00:00"
            }
          ].to_json
        )
      resolver = instance_double(Legistar::DetailUrlResolver)
      allow(Legistar::DetailUrlResolver).to receive(:new).and_return(resolver)
      allow(resolver).to receive(:resolve).with(501).and_return(
        "https://baltimore.legistar.com/LegislationDetail.aspx?ID=501&GUID=ABC-123"
      )

      Dir.mktmpdir("import-bill-legistar") do |tmp|
        with_app_config(:legislation, legislation_bills_raw_root: tmp) do
          bill = nil #: Bill?
          expect {
            bill = described_class.import_bill(
              external_id: "26-0001",
              sway_locale: import_baltimore_locale,
              faraday_conn: import_legistar_connection
            )
          }.to change { Bill.where(sway_locale: import_baltimore_locale).count }.by(1)
            .and change { LegislationPipelineRun.count }.by(0)
            .and change { PipelineRunBill.count }.by(0)

          expect(bill).to be_a(Bill)
          expect(bill).to be_persisted
          expect(bill).to have_attributes(
            external_id: "26-0001",
            sway_locale: import_baltimore_locale,
            title: "Baltimore Clean Streets Ordinance",
            status: Bill::Status::COMMITTEE,
            link: "https://baltimore.legistar.com/LegislationDetail.aspx?ID=501&GUID=ABC-123",
            legislator: import_baltimore_council_president
          )
          expect(Pathname.new(tmp).join(import_baltimore_locale.name, "26-0001").exist?).to be(false)
        end
      end

      expect(matters_stub).to have_been_requested.once
      expect(attachments_stub).to have_been_requested.once
      expect(WebMock).to have_requested(:get, %r{\Ahttps://webapi\.legistar\.com/v1/baltimore/Matters(?:\?|\z)}).once
    end

    it "returns nil without creating a Bill when the filtered Matters request returns an empty list" do
      matters_stub = stub_request(:get, "https://webapi.legistar.com/v1/baltimore/Matters")
        .with(query: {"$filter" => "MatterFile eq '26-9999'", "$top" => "1"})
        .to_return(status: 200, headers: {"Content-Type" => "application/json"}, body: "[]")

      result = nil #: Bill?
      expect {
        result = described_class.import_bill(
          external_id: "26-9999",
          sway_locale: import_baltimore_locale,
          faraday_conn: import_legistar_connection
        )
      }.not_to change { Bill.count }

      expect(result).to be_nil
      expect(matters_stub).to have_been_requested.once
    end

    it "preserves the Legistar error when the mirror also fails" do
      stub_request(:get, %r{www\.docketcity\.com/}).to_return(status: 503)
      stub_request(:get, "https://webapi.legistar.com/v1/baltimore/Matters")
        .with(query: {"$filter" => "MatterFile eq '26-0001'", "$top" => "1"})
        .to_return(status: 500, body: "upstream error")

      expect {
        described_class.import_bill(
          external_id: "26-0001",
          sway_locale: import_baltimore_locale,
          faraday_conn: import_legistar_connection
        )
      }.to raise_error(BillProcessingError, /Legistar::Client::HttpError/)

      stub_request(:get, "https://webapi.legistar.com/v1/baltimore/Matters")
        .with(query: {"$filter" => "MatterFile eq '26-0002'", "$top" => "1"})
        .to_raise(Faraday::ConnectionFailed.new("connection reset"))

      expect {
        described_class.import_bill(
          external_id: "26-0002",
          sway_locale: import_baltimore_locale,
          faraday_conn: import_legistar_connection
        )
      }.to raise_error(BillProcessingError, /Legistar::Client::Error/)
    end
  end

  describe "Maryland" do
    let!(:import_maryland_speaker) do
      district = create(:district, sway_locale: import_maryland_locale, name: "MD-21")
      legislator = create(
        :legislator,
        district: district,
        external_id: "ocd-person/366c0122-84a8-460e-bc98-93d4ca5f0176"
      )
      create(
        :legislator_term,
        legislator: legislator,
        district: district,
        title: "Delegate",
        term_start_year: 2023,
        term_end_year: 2027
      )
      legislator
    end

    it "returns nil and creates no Bill when the detail page has neither a PDF link nor a .bill-title element" do
      travel_to(Time.zone.local(2026, 6, 1)) do
        stubs = Faraday::Adapter::Test::Stubs.new
        stubs.get("/mgawebsite/Legislation/Details/hb9999?ys=2026RS") do
          [200, {"content-type" => "text/html"}, "<html><body><h1>Maryland General Assembly</h1><p>Bill not found.</p></body></html>"]
        end
        conn = import_maryland_connection(stubs)

        result = nil #: Bill?
        expect {
          result = described_class.import_bill(
            external_id: "HB9999",
            sway_locale: import_maryland_locale,
            faraday_conn: conn
          )
        }.not_to change { Bill.count }

        expect(result).to be_nil
        stubs.verify_stubbed_calls
      end
    end

    it "imports a normal MGA detail page and normalizes the external_id" do
      travel_to(Time.zone.local(2026, 6, 1)) do
        stubs = Faraday::Adapter::Test::Stubs.new
        html_body = <<~HTML
          <html>
            <body>
              <h1 class="bill-title">Clean Energy Standards Act</h1>
              <a href="/2026RS/bills/hb/hb0001f.pdf">Bill Text</a>
            </body>
          </html>
        HTML
        stubs.get("/mgawebsite/Legislation/Details/hb0001?ys=2026RS") do
          [200, {"content-type" => "text/html"}, html_body]
        end
        conn = import_maryland_connection(stubs)

        bill = nil #: Bill?
        expect {
          bill = described_class.import_bill(
            external_id: "hb0001",
            sway_locale: import_maryland_locale,
            faraday_conn: conn
          )
        }.to change { Bill.where(sway_locale: import_maryland_locale).count }.by(1)

        expect(bill).to have_attributes(
          external_id: "HB0001",
          sway_locale: import_maryland_locale,
          chamber: "house",
          legislator: import_maryland_speaker,
          title: "Clean Energy Standards Act"
        )
        stubs.verify_stubbed_calls
      end
    end
  end
end
