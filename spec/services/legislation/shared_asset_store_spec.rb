# frozen_string_literal: true

require "rails_helper"
require "aws-sdk-s3"
require "fileutils"
require "tmpdir"

RSpec.describe Legislation::SharedAssetStore do
  # @type self: SharedAssetStoreSpecContext
  let(:directory) { Dir.mktmpdir }
  let(:config_path) { File.join(directory, "config.json") }
  let(:ca_path) { File.join(directory, "ca.pem") }
  let(:configuration) do
    {
      "role" => "shared-bill-assets",
      "endpoint" => "https://100.64.0.1:9000",
      "bucket" => "shared-bills-test",
      "access-key-id" => "test-bills-key",
      "secret-access-key" => "test-bills-secret"
    }
  end

  around do |example|
    with_app_config(:legislation, shared_bill_assets_directory: directory) { example.run }
  ensure
    FileUtils.remove_entry(directory)
  end

  before do
    allow(Rails.env).to receive(:test?).and_return(false)
    File.write(config_path, JSON.generate(configuration), perm: 0o600)
    FileUtils.cp(OpenSSL::X509::DEFAULT_CERT_FILE, ca_path)
    File.chmod(0o644, ca_path)
  end

  it "keeps test fixtures out of a mounted development bucket" do
    allow(Rails.env).to receive(:test?).and_call_original
    expect(described_class.enabled?).to be(false)
    expect(described_class.open).to be_nil
  end

  it "disables sharing when the directory is unset" do
    with_app_config(:legislation, shared_bill_assets_directory: nil) do
      expect(described_class.enabled?).to be(false)
      expect(described_class.open).to be_nil
    end
  end

  it "uses only the mounted identity and CA and reuses the client for the same settings" do
    with_env("AWS_ACCESS_KEY_ID" => "ambient-access", "AWS_SECRET_ACCESS_KEY" => "ambient-secret",
      "AWS_SESSION_TOKEN" => "ambient-token", "AWS_CA_BUNDLE" => "/ambient-ca.pem") do
      expect(described_class.enabled?).to be(true)
      store = described_class.open
      expect(store.bucket).to eq("shared-bills-test")
      expect(store.client.config).to have_attributes(
        credentials: have_attributes(access_key_id: "test-bills-key", secret_access_key: "test-bills-secret", session_token: nil),
        endpoint: URI("https://100.64.0.1:9000"), force_path_style: true,
        ssl_verify_peer: true, ssl_ca_bundle: ca_path
      )
      expect(described_class.open).to equal(store)
    end
  end

  it "raises for a missing config without looking for credentials elsewhere" do
    File.unlink(config_path)
    expect { described_class.open }.to raise_error(ArgumentError, /configuration/)
  end

  it "raises for an invalid CA" do
    File.write(ca_path, "invalid certificate")
    expect { described_class.open }.to raise_error(ArgumentError, /configuration/)
  end

  it "raises when credentials are readable by other users" do
    File.chmod(0o644, config_path)
    expect { described_class.open }.to raise_error(ArgumentError, /configuration/)
  end

  ["http://100.64.0.1:9000", "https://192.0.2.1:9000", "https://100.64.0.1:9000/prefix"].each do |endpoint|
    it "rejects #{endpoint}" do
      File.write(config_path, JSON.generate(configuration.merge("endpoint" => endpoint)))
      expect { described_class.open }.to raise_error(ArgumentError, /configuration/)
    end
  end

  it "rejects the signed exchange bucket" do
    File.write(config_path, JSON.generate(configuration.merge("bucket" => Legislation::Exchange::Transport::BUCKET)))
    expect { described_class.open }.to raise_error(ArgumentError, /configuration/)
  end

  %w[SWAY_GCS_BUCKET_ASSETS SWAY_GCS_BUCKET_DB SWAY_GCS_BUCKET_LEGISLATION SWAY_LITESTREAM_BUCKET].each do |name|
    it "rejects the bucket configured by #{name}" do
      with_env(name => configuration.fetch("bucket")) do
        expect { described_class.open }.to raise_error(ArgumentError, /configuration/)
      end
    end
  end
end
