# frozen_string_literal: true

require_relative "../../sway-api-client/lib/sway_api_client"

RSpec.describe SwayApiClient::Client do
  let(:api_client) { described_class.new(base_url: "https://api.example.test", api_key: "test-key-sentinel") }

  describe "#get" do
    it "sends the bearer, Accept and User-Agent headers and returns the parsed JSON" do
      stub = stub_request(:get, "https://api.example.test/api/v1/things?page=2")
        .with(headers: {
          "Authorization" => "Bearer test-key-sentinel",
          "Accept" => "application/json",
          "User-Agent" => "sway-api-client/#{SwayApiClient::VERSION}"
        })
        .to_return(status: 200, body: '{"things":[1,2]}')

      expect(api_client.get("/api/v1/things", page: 2)).to eq("things" => [1, 2])
      expect(stub).to have_been_requested
    end

    {
      401 => SwayApiClient::UnauthorizedError,
      403 => SwayApiClient::ForbiddenError,
      404 => SwayApiClient::NotFoundError,
      429 => SwayApiClient::RateLimitedError,
      500 => SwayApiClient::ServerError
    }.each do |status, error_class|
      it "raises #{error_class} with the envelope's code and message on #{status}" do
        stub_request(:get, "https://api.example.test/x")
          .to_return(status: status, body: '{"error":{"code":"some_code","message":"Some message"}}')

        expect { api_client.get("/x") }.to raise_error(error_class) { |error|
          expect([error.status, error.code, error.message]).to eq([status, "some_code", "Some message"])
        }
      end
    end

    it "parses the flat message body of a 401" do
      stub_request(:get, "https://api.example.test/x")
        .to_return(status: 401, body: '{"message":"This API key does not belong to a Sway admin."}')

      expect { api_client.get("/x") }.to raise_error(SwayApiClient::UnauthorizedError) { |error|
        expect([error.status, error.code, error.message])
          .to eq([401, "http_401", "This API key does not belong to a Sway admin."])
      }
    end

    it "falls back to the raw body cut to 200 characters" do
      stub_request(:get, "https://api.example.test/x").to_return(status: 502, body: "b" * 300)

      expect { api_client.get("/x") }.to raise_error(SwayApiClient::ServerError) { |error|
        expect([error.status, error.message]).to eq([502, "b" * 200])
      }
    end

    it "exposes Retry-After on a 429 as retry_after in seconds" do
      stub_request(:get, "https://api.example.test/x")
        .to_return(status: 429, headers: {"Retry-After" => "60"}, body: '{"error":{"code":"rate_limited","message":"Slow down"}}')

      expect { api_client.get("/x") }.to raise_error(SwayApiClient::RateLimitedError) { |error|
        expect(error.retry_after).to eq(60)
      }
    end

    it "raises NetworkError when the connection is refused" do
      stub_request(:get, "https://api.example.test/x").to_raise(Errno::ECONNREFUSED)

      expect { api_client.get("/x") }.to raise_error(SwayApiClient::NetworkError)
    end

    it "raises NetworkError when the request times out" do
      stub_request(:get, "https://api.example.test/x").to_timeout

      expect { api_client.get("/x") }.to raise_error(SwayApiClient::NetworkError)
    end

    ["https://other.host/x", "//other.host/x", "x"].each do |path|
      it "rejects #{path.inspect} without making a request" do
        expect { api_client.get(path) }.to raise_error(ArgumentError)
        expect(a_request(:any, /.*/)).not_to have_been_made
      end
    end
  end

  describe "#pdf_extraction" do
    let(:body) do
      {"time_range" => "30d", "time_ranges" => ["7d", "30d"], "extractor" => nil, "groups" => [], "slowest" => []}
    end

    it "requests the path without a query string when no parameters are given" do
      stub = stub_request(:get, "https://api.example.test/admin/pdf_extraction.json").to_return(status: 200, body: body.to_json)

      expect(api_client.pdf_extraction).to eq(body)
      expect(stub).to have_been_requested
    end

    it "sends time_range and extractor when given" do
      stub = stub_request(:get, "https://api.example.test/admin/pdf_extraction.json")
        .with(query: {"time_range" => "7d", "extractor" => "TestimonyOcrProbe"})
        .to_return(status: 200, body: body.to_json)

      api_client.pdf_extraction(time_range: "7d", extractor: "TestimonyOcrProbe")

      expect(stub).to have_been_requested
    end

    it "omits the parameter that is nil" do
      stub = stub_request(:get, "https://api.example.test/admin/pdf_extraction.json?extractor=MupdfExtractor")
        .to_return(status: 200, body: body.to_json)

      api_client.pdf_extraction(extractor: "MupdfExtractor")

      expect(stub).to have_been_requested
    end

    it "raises ForbiddenError on a 403" do
      stub_request(:get, "https://api.example.test/admin/pdf_extraction.json").to_return(status: 403, body: "{}")

      expect { api_client.pdf_extraction }.to raise_error(SwayApiClient::ForbiddenError)
    end
  end

  describe "#pipeline_runs" do
    it "returns the whole parsed body" do
      body = {"runs" => [{"id" => 1, "stage_durations" => {}}]}
      stub = stub_request(:get, "https://api.example.test/pipeline_runs.json").to_return(status: 200, body: body.to_json)

      expect(api_client.pipeline_runs).to eq(body)
      expect(stub).to have_been_requested
    end

    it "raises ForbiddenError on a 403" do
      stub_request(:get, "https://api.example.test/pipeline_runs.json").to_return(status: 403, body: "{}")

      expect { api_client.pipeline_runs }.to raise_error(SwayApiClient::ForbiddenError)
    end
  end

  describe "#pipeline_status" do
    it "gets active runs and queue state without query parameters" do
      body = {"active_runs" => [{"id" => 1}], "queue" => {"available" => true}}
      stub = stub_request(:get, "https://api.example.test/pipeline_runs/status.json").to_return(status: 200, body: body.to_json)

      expect(api_client.pipeline_status).to eq(body)
      expect(stub).to have_been_requested.once
    end
  end

  describe ".new" do
    it "refuses an http base URL on a remote host" do
      expect { described_class.new(base_url: "http://api.example.test", api_key: "test-key-sentinel") }
        .to raise_error(ArgumentError)
    end

    ["http://localhost:3000", "http://127.0.0.1:3000"].each do |base_url|
      it "accepts #{base_url}" do
        expect(described_class.new(base_url: base_url, api_key: "test-key-sentinel"))
          .to be_a(described_class)
      end
    end
  end

  describe ".from_env" do
    around do |example|
      saved = ENV.to_h.slice("SWAY_API_KEY", "SWAY_API_BASE_URL")
      ENV.delete("SWAY_API_KEY")
      ENV.delete("SWAY_API_BASE_URL")
      example.run
    ensure
      ENV.delete("SWAY_API_KEY")
      ENV.update(saved)
    end

    it "raises ConfigurationError without SWAY_API_KEY" do
      expect { described_class.from_env }.to raise_error(SwayApiClient::ConfigurationError)
    end

    it "uses the default base URL without SWAY_API_BASE_URL" do
      ENV["SWAY_API_KEY"] = "test-key-sentinel"
      stub = stub_request(:get, "https://app.sway.vote/x").to_return(status: 200, body: "{}")

      described_class.from_env.get("/x")

      expect(stub).to have_been_requested
    end
  end

  describe "keeping the key secret" do
    it "leaves the key out of inspect" do
      expect(api_client.inspect).not_to include("test-key-sentinel")
    end

    [
      '{"error":{"code":"test-key-sentinel","message":"Bad key test-key-sentinel"}}',
      '{"message":"Bad key test-key-sentinel"}',
      "Bad key test-key-sentinel"
    ].each do |body|
      it "leaves a key the server echoes out of the error raised for #{body}" do
        stub_request(:get, "https://api.example.test/x").to_return(status: 401, body: body)

        expect { api_client.get("/x") }.to raise_error(SwayApiClient::UnauthorizedError) { |error|
          expect([error.code, error.message, error.inspect].join).not_to include("test-key-sentinel")
        }
      end
    end

    it "leaves a key the server echoes out of the error raised for a body that is not JSON" do
      stub_request(:get, "https://api.example.test/x").to_return(status: 200, body: "<html>test-key-sentinel")

      expect { api_client.get("/x") }.to raise_error(SwayApiClient::Error) { |error|
        expect(error.full_message).not_to include("test-key-sentinel")
      }
    end

    it "leaves the key out of a network error" do
      stub_request(:get, "https://api.example.test/x").to_raise(Errno::ECONNREFUSED.new("test-key-sentinel"))

      expect { api_client.get("/x") }.to raise_error(SwayApiClient::NetworkError) { |error|
        expect([error.full_message, error.inspect].join).not_to include("test-key-sentinel")
      }
    end

    it "refuses a key with a line break without echoing it" do
      expect { described_class.new(base_url: "https://api.example.test", api_key: "test-key-sentinel\n") }
        .to raise_error(ArgumentError) { |error| expect(error.message).not_to include("test-key-sentinel") }
    end
  end
end
