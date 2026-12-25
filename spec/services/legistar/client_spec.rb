# frozen_string_literal: true

require "rails_helper"

RSpec.describe Legistar::Client do
  around { |example| with_env("BALTIMORE_LEGISTAR_TOKEN" => nil) { example.run } }

  subject(:client) { described_class.new }

  let(:base) { "https://webapi.legistar.com/v1/baltimore" }

  def stub_legistar(path, body:, status: 200, query: nil)
    stub = stub_request(:get, "#{base}/#{path}")
    stub = stub.with(query: query) if query
    stub.to_return(status: status, body: body, headers: {"Content-Type" => "application/json"})
  end

  describe "shared public discovery metadata" do
    # @type self: LegistarClientSharedMetadataSpecContext
    before { allow(Legislation::SharedBillAssets).to receive(:enabled?).and_return(true) }

    let(:matter) do
      {"MatterId" => 1, "MatterFile" => "26-001", "MatterTitle" => "An ordinance",
       "MatterTypeName" => "Ordinance", "MatterStatusName" => "In Committee", "MatterIntroDate" => "2026-01-02"}
    end

    it "reuses a validated Matters page only for the same discovery query" do
      entries = {}
      allow(Legislation::SharedBillAssets).to receive(:fetch) do |key:, validate:, **, &source|
        # @type var source: ^() -> String
        entries[key] ||= source.call.tap { |bytes| expect(validate.call(bytes)).to be(true) }
      end
      query = {"$filter" => "MatterTypeName eq 'Ordinance'", "$orderby" => "MatterId desc", "$top" => "10"}
      source = stub_legistar("Matters", query: query, body: [matter].to_json)
      other_source = stub_legistar("Matters", query: query.merge("$top" => "5"), body: [matter].to_json)

      expect(client.matters(shared: true, filter: query.fetch("$filter"), orderby: "MatterId desc", top: 10)).to eq([matter])
      expect(client.matters(shared: true, top: 10, orderby: "MatterId desc", filter: query.fetch("$filter"))).to eq([matter])
      expect(client.matters(shared: true, filter: query.fetch("$filter"), orderby: "MatterId desc", top: 5)).to eq([matter])
      expect(source).to have_been_requested.once
      expect(other_source).to have_been_requested.once
      expect(entries.size).to eq(2)
    end

    it "never shares authenticated requests, disabled Legistar requests, or default exact reads" do
      expect(Legislation::SharedBillAssets).not_to receive(:fetch)
      stub_legistar("Matters", body: [matter].to_json)
      expect(client.matters).to eq([matter])

      with_env("BALTIMORE_LEGISTAR_TOKEN" => "token") do
        stub_legistar("Matters", query: {"token" => "token"}, body: [matter].to_json)
        expect(client.matters(shared: true)).to eq([matter])
      end

      conn = Faraday.new("https://webapi.legistar.com", headers: {"Authorization" => "Bearer token"})
      expect(described_class.new(connection: conn).matters(shared: true)).to eq([matter])

      allow(Sway::Settings.legislation).to receive(:legistar_enabled).and_return(false)
      expect { client.matters(shared: true) }.to raise_error(Legistar::Client::Error, /Legislation::ProviderGate::Deferred/)
    end

    it "shares public discovery fields and revision data from an otherwise unfiltered Matters row" do
      public_row = matter.merge("MatterVersion" => "0", "MatterRowVersion" => "AAAAAAChfZk=",
        "MatterLastModifiedUtc" => "2026-01-02T12:52:16.827")
      full_row = public_row.merge(
        "MatterPreviewUrl" => "https://example.org/doc.pdf?signature=test",
        "MatterExtras" => {"Metadata" => ["private"]}
      )
      stub_legistar("Matters", body: [full_row].to_json)
      expect(Legislation::SharedBillAssets).to receive(:fetch) do |validate:, **, &source|
        # @type var source: ^() -> String
        expect(validate.call([full_row].to_json)).to be(false)
        expect(validate.call([public_row.merge("MatterRowVersion" => full_row["MatterPreviewUrl"])].to_json)).to be(false)
        source.call.tap { |bytes| expect(validate.call(bytes)).to be(true) }
      end

      expect(client.matters(shared: true)).to eq([public_row])
      expect(client.matters).to eq([full_row])
      cache = Legislation::LegistarBillCache
      expect(cache.matter_fingerprint(public_row)).to eq(cache.matter_fingerprint(full_row))
      expect(cache.matter_fingerprint(public_row.merge("MatterRowVersion" => "AAAAAAChfZkA"))).not_to eq(cache.matter_fingerprint(full_row))
    end

    it "shares only non-empty attachment rows for the requested matter at their source timestamp" do
      attachment = {"MatterAttachmentId" => 3, "MatterAttachmentMatterId" => 1,
                    "MatterAttachmentFileName" => "bill.pdf", "MatterAttachmentHyperlink" => "https://baltimore.legistar1.com/bill.pdf"}
      new_attachment = attachment.merge("MatterAttachmentId" => 4)
      live = stub_legistar("Matters/1/Attachments", body: [attachment, new_attachment].to_json)
      checked_at = nil
      expect(Legislation::SharedBillAssets).to receive(:fetch) do |validate:, on_hit:, ttl:, **|
        expect(ttl).to eq(1.day.to_i)
        expect(validate.call("[]")).to be(false)
        expect(validate.call([attachment.merge("MatterAttachmentMatterId" => 2)].to_json)).to be(false)
        expect(validate.call([attachment].to_json)).to be(true)
        on_hit.call(123)
        [attachment].to_json
      end

      Legislation::Traffic.track do
        mark_checked_at = ->(value) { checked_at = value }
        expect(client.matter_attachments(1, matter_fingerprint: "matter-version", on_shared_hit: mark_checked_at)).to eq([attachment])
        expect(checked_at).to eq(123)

        hearing_client = described_class.new
        expect(hearing_client.matter_attachments(1)).to eq([attachment, new_attachment])
        expect(hearing_client.matter_attachments(1)).to eq([attachment, new_attachment])
        checked_at = nil
        expect(hearing_client.matter_attachments(1, matter_fingerprint: "matter-version", on_shared_hit: mark_checked_at)).to eq([attachment, new_attachment])
        expect(checked_at).to be_within(2).of(Time.current.to_i)
      end
      expect(live).to have_been_requested.once
    end

    it "rejects private or cross-tenant attachment links in either direction without altering the upstream response" do
      row = {
        "MatterAttachmentId" => 3, "MatterAttachmentGuid" => "7915DD57-64AF-4DD2-825D-F7255B438FDA",
        "MatterAttachmentLastModifiedUtc" => "2025-09-04T12:52:16.827", "MatterAttachmentRowVersion" => "AAAAAAChfZk=",
        "MatterAttachmentName" => "Planning & Zoning: 1st Reader.pdf",
        "MatterAttachmentHyperlink" => "https://baltimore.legistar1.com/baltimore/attachments/bill.pdf",
        "MatterAttachmentFileName" => "bill.pdf", "MatterAttachmentMatterVersion" => "0",
        "MatterAttachmentIsHyperlink" => false, "MatterAttachmentBinary" => nil, "MatterAttachmentIsSupportingDocument" => false,
        "MatterAttachmentShowOnInternetPage" => true, "MatterAttachmentIsMinuteOrder" => false, "MatterAttachmentIsBoardLetter" => false,
        "MatterAttachmentAgiloftId" => 0, "MatterAttachmentDescription" => nil, "MatterAttachmentPrintWithReports" => true,
        "MatterAttachmentSort" => 8
      }
      rejected = [
        row.merge("MatterAttachmentHyperlink" => "#{row.fetch("MatterAttachmentHyperlink")}?signature=test"),
        row.merge("MatterAttachmentHyperlink" => "https://baltimore.legistar.com/View.ashx?M=F&ID=10&token=test"),
        row.merge("MatterAttachmentHyperlink" => "https://other.legistar1.com/other/attachments/bill.pdf"),
        row.merge("MatterAttachmentHyperlink" => "https://baltimore.legistar1.com/other/attachments/bill.pdf"),
        row.merge("MatterAttachmentPreviewURL" => "https://baltimore.legistar.com/bill.pdf?token=test"),
        row.merge("MatterAttachmentDescription" => "See https://baltimore.legistar.com/bill.pdf?token=test"),
        row.merge("MatterAttachmentShowOnInternetPage" => false),
        row.merge("MatterAttachmentIsPublic" => 0)
      ]
      stub_legistar("Matters/1/Attachments", body: rejected.to_json)
      expect(Legislation::SharedBillAssets).to receive(:fetch) do |validate:, **, &origin|
        # @type var origin: ^() -> String
        rejected.each { |attachment| expect(validate.call([attachment].to_json)).to be(false) }
        expect(validate.call([row].to_json)).to be(true)
        expect(validate.call([row.merge("MatterAttachmentHyperlink" => "https://baltimore.legistar.com/View.ashx?M=F&ID=10")].to_json)).to be(true)
        origin.call.tap { |bytes| expect(validate.call(bytes)).to be(false) }
      end

      expect(client.matter_attachments(1, matter_fingerprint: "version")).to eq(rejected)
    end

    it "keeps a run-local attachment read out of the shared store" do
      stub_legistar("Matters/1/Attachments", body: "[]")
      expect(Legislation::SharedBillAssets).not_to receive(:fetch)

      Legislation::Traffic.track do
        expect(client.matter_attachments(1)).to eq([])
        expect(client.matter_attachments(1, matter_fingerprint: "matter-version")).to eq([])
      end
    end
  end

  describe "Baltimore access" do
    around { |example| with_env("BALTIMORE_LEGISTAR_TOKEN" => " test+token ") { example.run } }

    it "sends the token alongside OData and literal options" do
      stub_legistar("Events/1/EventItems", query: {"token" => "test+token", "$top" => "1", "Attachments" => "1"}, body: "[]")
      expect(client.get("Events/1/EventItems", :top => 1, "Attachments" => 1)).to eq([])
    end

    it "keeps alternate servers anonymous" do
      stub_request(:get, "https://example.org/v1/baltimore/Matters").to_return(body: "[]")
      expect(described_class.new(connection: Faraday.new("https://example.org")).matters).to eq([])
    end

    it "omits echoed credentials in malformed JSON" do
      stub_request(:get, %r{/baltimore/Matters}).to_return(body: "token=test+token")
      expect { client.matters }.to raise_error(described_class::ParseError) do |error|
        expect(error.message).not_to include("test+token")
        expect(error.cause).to be_nil
      end
    end

    it "keeps other tenants anonymous" do
      stub_request(:get, "https://webapi.legistar.com/v1/other/Matters").to_return(body: "[]")
      expect(described_class.new(client: "other").matters).to eq([])
    end

    it "keeps the denial reference without exposing the echoed URL" do
      stub_request(:get, %r{/baltimore/Matters}).to_return(status: 403,
        body: "<HTML>token=test%2Btoken<P>Reference&#32;&#35;18&#46;abc123&#46;456</P>")
      expect { client.matters }.to raise_error(described_class::HttpError) do |error|
        expect(error.message).to include("Reference #18.abc123.456")
        expect(error.message).not_to include("token")
      end
    end

    it "omits authenticated transport details and their cause" do
      stub_request(:get, %r{/baltimore/Matters}).to_raise(Faraday::ConnectionFailed.new("token=test+token"))
      expect { client.matters }.to raise_error(described_class::Error) do |error|
        expect(error.message).not_to include("test+token")
        expect(error.cause).to be_nil
      end
    end
  end

  describe "#get" do
    it "hits /v1/<client>/<resource> and parses the JSON array body" do
      stub_legistar("Matters", body: [{"MatterId" => 1}, {"MatterId" => 2}].to_json)

      result = client.get("Matters")

      expect(result).to eq([{"MatterId" => 1}, {"MatterId" => 2}])
    end

    it "encodes symbol OData options with a $ prefix and drops nils" do
      req = stub_legistar(
        "Matters",
        query: {"$top" => "5", "$orderby" => "MatterId desc", "$filter" => "MatterTypeName eq 'Ordinance'"},
        body: "[]"
      )

      client.get("Matters", top: 5, orderby: "MatterId desc", filter: "MatterTypeName eq 'Ordinance'", skip: nil)

      expect(req).to have_been_requested
    end

    # This class promises string keys pass through with NO $ added —
    # Legistar's EventItems Attachments flag takes no $ prefix, and a live
    # call proved the $-prefixed spelling returns HTTP 400.
    it "passes a string key through UNPREFIXED (no $ added) via #get_raw" do
      req = stub_legistar("Events/5065/EventItems", query: {"Attachments" => "1"}, body: "[]")

      client.get_raw("Events/5065/EventItems", "Attachments" => 1)

      expect(req).to have_been_requested
    end

    it "raises HttpError carrying status + path on a non-2xx response" do
      stub_legistar("Matters/9", body: "nope", status: 500)

      expect { client.get("Matters/9") }.to raise_error(Legistar::Client::HttpError) do |error|
        expect(error.status).to eq(500)
        expect(error.path).to eq("/v1/baltimore/Matters/9")
      end
    end

    it "raises ParseError (a subclass of Error) on a non-JSON 2xx body" do
      stub_legistar("Matters", body: "<html>not json</html>")

      # ParseError is a separate class from a plain transport Error so that
      # callers such as FetchBillsService can shrug off a garbage success body
      # without also swallowing network failures.
      expect(Legistar::Client::ParseError).to be < Legistar::Client::Error
      expect { client.get("Matters") }.to raise_error(Legistar::Client::ParseError, /non-JSON/)
    end

    # #parse used to open with a dead branch, since #get_raw scrubs the
    # body to a String first. If JSON middleware were ever mounted, that
    # branch would misreport good JSON as an error.
    describe "a connection whose middleware already decoded the body (A1-WR-04)" do
      def json_decoded_connection(body)
        Faraday.new do |conn|
          conn.adapter :test do |stub|
            stub.get("/v1/baltimore/Matters") { [200, {"Content-Type" => "application/json"}, body] }
          end
        end
      end

      # THE CASE THAT HAD TO FAIL FIRST.
      it "returns a pre-decoded Array unchanged instead of raising ParseError" do
        rows = [{"MatterId" => 1}, {"MatterId" => 2}]
        client = described_class.new(connection: json_decoded_connection(rows))

        expect(client.get("Matters")).to eq(rows)
      end

      it "returns a pre-decoded Hash unchanged instead of raising ParseError" do
        row = {"MatterId" => 10122, "MatterFile" => "25-0064"}
        client = described_class.new(connection: json_decoded_connection(row))

        expect(client.get("Matters")).to eq(row)
      end

      # The error path must keep working on such a connection too, and must keep
      # handing HttpError a String rather than the decoded object.
      it "still raises HttpError with a String body when a decoded body arrives non-2xx" do
        conn = Faraday.new do |c|
          c.adapter :test do |stub|
            stub.get("/v1/baltimore/Matters") { [500, {}, {"Error" => "boom"}] }
          end
        end

        expect { described_class.new(connection: conn).get("Matters") }
          .to raise_error(Legistar::Client::HttpError, /HTTP 500/)
      end
    end

    # Making bytes valid UTF-8 at the boundary covered mutool/txt but not
    # this: a badly encoded title reaches #downcase and JSON serialize,
    # neither a BillProcessingError, so both kill the run.
    describe "invalid UTF-8 in a 2xx body (A2-WR-01)" do
      let(:dirty_legistar_body) { %([{"MatterAttachmentId":975,"MatterAttachmentName":"caf\xC3\x28e Testimony 25-0064","MatterAttachmentFileName":"caf\xC3\x28e.pdf"}]).b }

      it "returns strings the regexp engine accepts" do
        stub_legistar("Matters/1/Attachments", body: dirty_legistar_body)

        name = client.get("Matters/1/Attachments").first["MatterAttachmentName"]

        expect(name.valid_encoding?).to be(true)
        expect { name.downcase }.not_to raise_error
        expect { name.match?(/testimony/i) }.not_to raise_error
        expect(name).to include("Testimony 25-0064")
      end

      it "returns strings JSON.generate can re-serialize (the coder: JSON seam)" do
        stub_legistar("Matters/1/Attachments", body: dirty_legistar_body)

        parsed = client.get("Matters/1/Attachments")

        expect { JSON.generate(parsed) }.not_to raise_error
        expect { JSON.pretty_generate(parsed) }.not_to raise_error
      end

      it "leaves a correctly-encoded multibyte body byte-identical" do
        clean = %([{"MatterAttachmentName":"Ordinance – “Small Box” café"}])
        stub_legistar("Matters/2/Attachments", body: clean)

        name = client.get("Matters/2/Attachments").first["MatterAttachmentName"]

        expect(name).to eq("Ordinance – “Small Box” café")
      end
    end

    # The success-path cleanup missed the error path: a raw body handed to
    # HttpError raised Encoding::CompatibilityError from ASCII-8BIT bytes —
    # an EncodingError no rescue catches, killing the run.
    describe "non-2xx bodies carrying non-ASCII bytes (A3-CR-01)" do
      it "raises HttpError, not Encoding::CompatibilityError, on a BINARY body with valid high bytes" do
        stub_legistar("Matters/9", body: "<html>Bad Gateway \xE2\x80\x94 upstream</html>".b, status: 502)

        expect { client.get("Matters/9") }.to raise_error(Legistar::Client::HttpError) do |error|
          expect(error.status).to eq(502)
          expect(error.message).to include("Bad Gateway")
        end
      end

      it "raises HttpError with a valid-UTF-8, JSON-serializable message on an invalid-byte body" do
        stub_legistar("Matters/9", body: "<html>caf\xC3\x28 error</html>".b, status: 500)

        expect { client.get("Matters/9") }.to raise_error(Legistar::Client::HttpError) do |error|
          # The message reaches bill_run.error_message and the stage_results
          # JSON column; JSON.generate raises on invalid UTF-8.
          expect(error.message.valid_encoding?).to be(true)
          expect { JSON.generate({error: error.message}) }.not_to raise_error
        end
      end
    end
  end

  # Only the wrappers that something actually calls were kept: matters,
  # matter_attachments, matter_histories and person.
  describe "typed convenience methods" do
    it "matter_histories requests /Matters/:id/Histories" do
      stub_legistar("Matters/9928/Histories", body: "[]")
      expect(client.matter_histories(9928)).to eq([])
    end

    it "matter_attachments requests /Matters/:id/Attachments" do
      stub_legistar("Matters/9928/Attachments", body: "[]")
      expect(client.matter_attachments(9928)).to eq([])
    end

    it "accepts a digit string id" do
      stub_legistar("Matters/9928/Histories", body: "[]")
      expect(client.matter_histories("9928")).to eq([])
    end

    it "maps the kept sub-resource wrappers to the right Legistar paths" do
      cases = {
        "Matters" => ["[]", -> { client.matters }],
        "Persons/104" => ["{}", -> { client.person(104) }]
      } #: Hash[String, [String, ^() -> untyped]]
      cases.each do |path, (body, call)|
        req = stub_legistar(path, body: body)
        call.call
        expect(req).to have_been_requested
      end
    end
  end

  describe "path id coercion" do
    it "rejects a non-digit string (no path injection)" do
      expect { client.person("9928/Histories?x=1") }.to raise_error(Legistar::Client::Error, /1-10 digits/)
    end

    it "rejects a non-positive id" do
      expect { client.person(0) }.to raise_error(Legistar::Client::Error, /positive integer/)
    end

    it "rejects a non-integer-coercible id" do
      expect { client.person(nil) }.to raise_error(Legistar::Client::Error, /Integer-coercible/)
    end
  end
end
