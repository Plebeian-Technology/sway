# frozen_string_literal: true

require "stringio"
require_relative "../../sway-api-client/lib/sway_api_client"

RSpec.describe SwayApiClient::CLI do
  let(:fake_client) { instance_double(SwayApiClient::Client) }
  let(:cli_stdout) { StringIO.new }
  let(:cli_stderr) { StringIO.new }

  def run_cli(*argv)
    described_class.new(argv, stdout: cli_stdout, stderr: cli_stderr, client: fake_client).run
  end

  describe "commands" do
    it "prints pdf-extraction as compact JSON" do
      allow(fake_client).to receive(:pdf_extraction).with(time_range: nil, extractor: nil).and_return("groups" => [])

      expect(run_cli("pdf-extraction")).to eq(0)
      expect(cli_stdout.string).to eq("{\"groups\":[]}\n")
    end

    it "passes --time-range and --extractor to pdf_extraction" do
      allow(fake_client).to receive(:pdf_extraction).with(time_range: "7d", extractor: "MupdfExtractor").and_return({})

      expect(run_cli("pdf-extraction", "--time-range", "7d", "--extractor", "MupdfExtractor")).to eq(0)
    end

    it "prints pipeline-runs as compact JSON" do
      allow(fake_client).to receive(:pipeline_runs).and_return("runs" => [{"id" => 1}])

      expect(run_cli("pipeline-runs")).to eq(0)
      expect(cli_stdout.string).to eq("{\"runs\":[{\"id\":1}]}\n")
    end

    it "prints pipeline-status even when the queue is unavailable" do
      body = {"active_runs" => [], "queue" => {"available" => false}}
      allow(fake_client).to receive(:pipeline_status).with(no_args).and_return(body)

      expect(run_cli("pipeline-status")).to eq(0)
      expect(cli_stdout.string).to eq("#{body.to_json}\n")
    end

    it "calls get with the path" do
      allow(fake_client).to receive(:get).with("/api/v1/things").and_return([1, 2])

      expect(run_cli("get", "/api/v1/things")).to eq(0)
      expect(cli_stdout.string).to eq("[1,2]\n")
    end

    ["--pretty pipeline-runs", "pipeline-runs --pretty"].each do |args|
      it "prints indented JSON for #{args}" do
        allow(fake_client).to receive(:pipeline_runs).and_return("runs" => [])

        expect(run_cli(*args.split)).to eq(0)
        expect(cli_stdout.string).to eq("{\n  \"runs\": []\n}\n")
      end
    end
  end

  describe "help" do
    it "prints usage to stdout and returns 0 for --help" do
      expect(run_cli("--help")).to eq(0)
      expect(cli_stdout.string).to include("Usage: sway-api", "pdf-extraction", "pipeline-runs", "pipeline-status", "get PATH")
    end

    it "prints the command's options for COMMAND --help" do
      expect(run_cli("pdf-extraction", "--help")).to eq(0)
      expect(cli_stdout.string).to include("--time-range", "--extractor")
    end
  end

  describe "usage errors" do
    [
      ["an unknown command", ["frobnicate"]],
      ["a missing command", []],
      ["an unknown option", ["pipeline-runs", "--nope"]],
      ["an extra pipeline-status argument", ["pipeline-status", "1"]],
      ["an unsupported pipeline-status option", ["pipeline-status", "--time-range", "7d"]],
      ["a missing path", ["get"]],
      ["an extra argument", ["pipeline-runs", "extra"]]
    ].each do |name, argv|
      it "prints usage to stderr and returns 2 for #{name}" do
        expect(run_cli(*argv)).to eq(2)
        expect(cli_stderr.string).to include("Usage: sway-api")
        expect(cli_stdout.string).to be_empty
      end
    end

    it "returns 2 for a path the client rejects" do
      allow(fake_client).to receive(:get).and_raise(ArgumentError, "path must start with a single slash: \"x\"")

      expect(run_cli("get", "x")).to eq(2)
      expect(cli_stderr.string).to include("single slash")
    end
  end

  describe "API errors" do
    {
      SwayApiClient::NotFoundError => 1,
      SwayApiClient::Error => 1,
      SwayApiClient::ConfigurationError => 3,
      SwayApiClient::UnauthorizedError => 3,
      SwayApiClient::ForbiddenError => 3,
      SwayApiClient::RateLimitedError => 4,
      SwayApiClient::NetworkError => 5,
      SwayApiClient::ServerError => 5
    }.each do |error_class, exit_code|
      it "returns #{exit_code} for #{error_class} and prints one line without the key" do
        allow(fake_client).to receive(:pipeline_runs).and_raise(error_class.new("Something failed"))

        expect(run_cli("pipeline-runs")).to eq(exit_code)
        expect(cli_stderr.string.lines.size).to eq(1)
        expect(cli_stderr.string).to include("Something failed")
        expect(cli_stderr.string).not_to include("test-key-sentinel")
      end
    end

    it "prints retry_after for a 429" do
      error = SwayApiClient::RateLimitedError.new("Slow down", status: 429, retry_after: 60)
      allow(fake_client).to receive(:pipeline_runs).and_raise(error)

      expect(run_cli("pipeline-runs")).to eq(4)
      expect(cli_stderr.string).to include("60")
    end
  end

  describe "configuration from the environment" do
    around do |example|
      saved = ENV.to_h.slice("SWAY_API_KEY", "SWAY_API_BASE_URL")
      ENV.delete("SWAY_API_KEY")
      ENV.delete("SWAY_API_BASE_URL")
      example.run
    ensure
      ENV.delete("SWAY_API_KEY")
      ENV.delete("SWAY_API_BASE_URL")
      ENV.update(saved)
    end

    def run_cli_from_env(*argv)
      described_class.new(argv, stdout: cli_stdout, stderr: cli_stderr).run
    end

    it "returns 3 and names SWAY_API_KEY when it is missing" do
      expect(run_cli_from_env("pipeline-runs")).to eq(3)
      expect(cli_stderr.string).to include("SWAY_API_KEY")
    end

    it "returns 3 for a base URL the client refuses, without printing the key" do
      ENV["SWAY_API_KEY"] = "test-key-sentinel"
      ENV["SWAY_API_BASE_URL"] = "http://api.example.test"

      expect(run_cli_from_env("pipeline-runs")).to eq(3)
      expect(cli_stderr.string).to include("base_url")
      expect(cli_stderr.string).not_to include("test-key-sentinel")
    end

    it "prints help without SWAY_API_KEY" do
      expect(run_cli_from_env("--help")).to eq(0)
    end
  end
end
