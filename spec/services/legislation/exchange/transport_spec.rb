# frozen_string_literal: true

require "aws-sdk-s3"
require "tempfile"
require_relative "../../../../app/services/legislation/exchange/transport"

RSpec.describe Legislation::Exchange::Transport do
  # @type self: ExchangeTransportSpecContext
  let(:client) do
    Aws::S3::Client.new(stub_responses: true, region: "us-east-1", access_key_id: "fixture", secret_access_key: "fixture")
  end
  let(:writer) { described_class::Writer.new(client) }
  let(:reader) { described_class::Reader.new(client) }
  let(:key) { "blobs/#{"a" * 64}" }

  it "publishes with a create-only condition, treating collisions as existing without reading" do
    client.stub_responses(:put_object, {}, "PreconditionFailed", "AccessDenied")
    expect(writer.create(key, "first")).to eq(:created)
    expect(writer.create(key, "second")).to eq(:exists)
    expect { writer.create(key, "third") }.to raise_error(Aws::S3::Errors::AccessDenied)
    expect(client.api_requests.map { |r| r.fetch(:operation_name) }).to eq([:put_object] * 3)
    client.api_requests.each do |request|
      expect(request.fetch(:context).http_request.headers["if-none-match"]).to eq("*")
      expect(request.fetch(:params)).to include(bucket: "sway-bill-exchange", key: "v1/#{key}", if_none_match: "*")
    end
    expect(writer).not_to respond_to(:read)
    expect(writer).not_to respond_to(:delete)
  end

  it "bounds downloads and propagates denied reads" do
    manifest = "manifests/#{"b" * 64}.json"
    client.stub_responses(:get_object, {body: "abc"}, {body: "abcd"}, "AccessDenied")
    expect(reader.read(manifest, 3)).to eq("abc")
    expect { reader.read(manifest, 3) }.to raise_error(IOError)
    expect { reader.read(manifest, 3) }.to raise_error(Aws::S3::Errors::AccessDenied)
    expect(client.api_requests.first.fetch(:params)).to include(bucket: "sway-bill-exchange", key: "v1/#{manifest}")
    expect(reader).not_to respond_to(:create)
    expect(reader).not_to respond_to(:delete)
  end

  it "rejects backup, traversal and malformed keys without S3 requests" do
    ["litestream/data", "snapshots/database", "assets/file", "../#{key}", "#{key}\n", "#{key}.json", "manifests/short.json"].each do |path|
      expect { writer.create(path, "x") }.to raise_error(ArgumentError)
      expect { reader.read(path, 1) }.to raise_error(ArgumentError)
    end
    expect { reader.read(key, 0) }.to raise_error(ArgumentError)
    expect(client.api_requests).to be_empty
  end

  it "uses the pinned endpoint and refuses mismatched roles, insecure permissions and shared buckets" do
    allow(SwayDeployConfig).to receive(:backup_s3_endpoint).and_return("https://100.64.0.1:9000")
    allow(SwayDeployConfig).to receive(:[]).and_return(nil)
    expect(Aws::S3::Client).to receive(:new).once.with(hash_including(
      endpoint: "https://100.64.0.1:9000", ssl_verify_peer: true, force_path_style: true,
      region: "us-east-1", max_attempts: 1, access_key_id: "fixture", secret_access_key: "fixture"
    ))
    Tempfile.create("exchange-identity") do |file|
      file.write(JSON.generate(role: "reader", access_key_id: "fixture", secret_access_key: "fixture"))
      file.flush
      args = {credentials_file: file.path, ca_file: __FILE__}
      expect(described_class.reader(**args)).to be_a(described_class::Reader)
      expect { described_class.writer(**args) }.to raise_error(ArgumentError)
      file.chmod(0o644)
      expect { described_class.reader(**args) }.to raise_error(ArgumentError)
      file.chmod(0o600)
      allow(SwayDeployConfig).to receive(:[]).with("SWAY_GCS_BUCKET_DB").and_return("sway-bill-exchange")
      expect { described_class.reader(**args) }.to raise_error(ArgumentError)
    end
  end
end
