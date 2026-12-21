# frozen_string_literal: true

require "active_support"
require "active_support/core_ext"
require "digest/md5"
require "spec_helper"
require "tmpdir"
require_relative "../../app/lib/env_secret"
require_relative "../../lib/sway_google_cloud_storage"
require_relative "../../lib/sway_backup_storage"

# @lat: [[backup-storage#Private backup objects]]
RSpec.describe SwayBackupStorage do
  # @type self: SwayBackupStorageSpecContext
  subject(:storage) { Class.new { include SwayBackupStorage }.new }

  let(:bucket) { SwayDeployConfig.fetch("SWAY_GCS_BUCKET_DB") }
  let(:key) { "snapshots/test.sqlite3" }
  let(:client) { double("S3 client") }

  it "preserves the existing file metadata type" do
    expect(described_class::ListedFile).to equal(SwayGoogleCloudStorage::ListedFile)
  end

  describe ".client" do
    let(:endpoint) { SwayDeployConfig.fetch("SWAY_BACKUP_S3_ENDPOINT") }

    before do
      stub_const("Aws::S3::Client", Class.new do
        def initialize(**options)
          raise "Unexpected client construction"
        end
      end)
      allow(SwayDeployConfig).to receive(:[]).and_call_original
      allow(SwayDeployConfig).to receive(:[]).with("SWAY_LITESTREAM_BACKEND").and_return("gs")
      allow(SwayDeployConfig).to receive(:[]).with("SWAY_BACKUP_S3_REGION").and_return(nil)
      allow(EnvSecret).to receive(:fetch!).with("SWAY_BACKUP_S3_ACCESS_KEY_ID").and_return("fixture-access")
      allow(EnvSecret).to receive(:fetch!).with("SWAY_BACKUP_S3_SECRET_ACCESS_KEY").and_return("fixture-secret")
    end

    it "uses the validated endpoint, path addressing, verified TLS and dedicated credentials" do
      expect(SwayDeployConfig.litestream_s3_endpoint).to be_nil
      expect(Aws::S3::Client).to receive(:new).with(hash_including(
        endpoint: endpoint, region: "us-east-1", force_path_style: true, ssl_verify_peer: true,
        retry_mode: "standard", max_attempts: 3,
        access_key_id: "fixture-access", secret_access_key: "fixture-secret"
      )).and_return(client)
      expect(described_class.client).to equal(client)
    end

    it "refuses a monitor against an inactive S3 destination before reading credentials" do
      expect(EnvSecret).not_to receive(:fetch!)
      expect { described_class.client(monitor: true) }.to raise_error(ArgumentError, /inactive/)
    end

    it "uses one attempt and separate list-only credentials for the pinned monitor" do
      allow(SwayDeployConfig).to receive(:litestream_s3_endpoint).and_return(endpoint)
      expect(EnvSecret).to receive(:fetch!).with("SWAY_MONITOR_S3_ACCESS_KEY_ID").and_return("monitor")
      expect(EnvSecret).to receive(:fetch!).with("SWAY_MONITOR_S3_SECRET_ACCESS_KEY").and_return("fixture")
      expect(Aws::S3::Client).to receive(:new).with(hash_including(
        endpoint: endpoint, force_path_style: true, ssl_verify_peer: true, max_attempts: 1,
        access_key_id: "monitor", secret_access_key: "fixture"
      )).and_return(client)
      expect(described_class.client(monitor: true)).to equal(client)
    end

    it "accepts the configured signing region" do
      allow(SwayDeployConfig).to receive(:[]).with("SWAY_BACKUP_S3_REGION").and_return("us-west-2")
      expect(Aws::S3::Client).to receive(:new).with(hash_including(region: "us-west-2")).and_return(client)
      described_class.client
    end

    it "refuses an unpinned endpoint before reading credentials" do
      allow(SwayDeployConfig).to receive(:[]).with("SWAY_BACKUP_S3_ENDPOINT").and_return("https://other.invalid:9000")
      expect(EnvSecret).not_to receive(:fetch!)
      expect { described_class.client }.to raise_error(ArgumentError)
    end

    it "refuses missing credentials before constructing a client" do
      allow(EnvSecret).to receive(:fetch!).with("SWAY_BACKUP_S3_SECRET_ACCESS_KEY").and_raise(KeyError)
      expect(Aws::S3::Client).not_to receive(:new)
      expect { described_class.client }.to raise_error(KeyError)
    end
  end

  describe "object operations" do
    before do
      allow(described_class).to receive(:client).and_return(client)
    end

    it "streams binary bytes to the specified object" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "snapshot")
        bytes = "\x00\xff".b
        File.binwrite(path, bytes)
        expect(client).to receive(:put_object) do |params|
          expect(params).to include(bucket: bucket, key: key, body: be_a(File))
          expect(params.fetch(:body).read).to eq(bytes)
        end
        storage.upload_file(bucket_name: bucket, bucket_file_path: key, local_file_path: path)
      end
    end

    it "publishes a complete download by renaming a hidden sibling" do
      Dir.mktmpdir do |dir|
        path = Pathname(dir).join("snapshot")
        path.write("previous")
        expect(client).to receive(:get_object) do |params|
          expect(params).to include(bucket: bucket, key: key)
          target = params.fetch(:response_target)
          expect(Pathname(target.path).dirname).to eq(path.dirname)
          expect(File.basename(target.path)).to start_with(".")
          target.write("complete")
          expect(path.read).to eq("previous")
          expect(File).to receive(:rename).with(target.path, path).and_call_original
        end
        expect(storage.download_file(bucket_name: bucket, bucket_file_path: key, local_file_path: path.to_s)).to eq(path)
        expect(path.read).to eq("complete")
        expect(Dir.children(dir)).to eq(["snapshot"])
      end
    end

    it "preserves the previous download and discards a partial transfer on failure" do
      Dir.mktmpdir do |dir|
        path = Pathname(dir).join("snapshot")
        path.write("previous")
        expect(client).to receive(:get_object) do |params|
          params.fetch(:response_target).write("partial")
          raise IOError, "interrupted"
        end
        expect { storage.download_file(bucket_name: bucket, bucket_file_path: key, local_file_path: path.to_s) }
          .to raise_error(IOError, "interrupted")
        expect(path.read).to eq("previous")
        expect(Dir.children(dir)).to eq(["snapshot"])
      end
    end

    it "converts single-part hex tags to base64 and follows continuation tokens" do
      time = Time.utc(2026, 1, 1)
      hex = Digest::MD5.hexdigest("sample")
      tags = [%("#{hex}"), hex.upcase, %("#{hex}-2"), "invalid", nil]
      objects = tags.each_with_index.map do |tag, i|
        double(key: "snapshots/#{i}", size: i, last_modified: time, etag: tag)
      end
      expect(client).to receive(:list_objects_v2).with(bucket: bucket, prefix: "snapshots/").ordered
        .and_return(double(contents: objects.take(1), is_truncated: true, next_continuation_token: "next"))
      expect(client).to receive(:list_objects_v2).with(bucket: bucket, prefix: "snapshots/", continuation_token: "next").ordered
        .and_return(double(contents: objects.drop(1), is_truncated: false, next_continuation_token: nil))
      expected = objects.each_with_index.map do |object, i|
        SwayGoogleCloudStorage::ListedFile.new(name: object.key, size: i, created_at: time, md5: (Digest::MD5.base64digest("sample") if i < 2))
      end
      expect(storage.list_files(bucket_name: bucket, prefix: "snapshots/")).to eq(expected)
    end

    it "rejects truncated pages without a continuation token" do
      expect(client).to receive(:list_objects_v2).once.and_return(double(contents: [], is_truncated: true, next_continuation_token: nil))
      expect { storage.list_files(bucket_name: bucket, prefix: "snapshots/") }.to raise_error(IOError)
    end

    it "rejects repeated continuation tokens" do
      expect(client).to receive(:list_objects_v2).twice.and_return(double(contents: [], is_truncated: true, next_continuation_token: "same"))
      expect { storage.list_files(bucket_name: bucket, prefix: "snapshots/") }.to raise_error(IOError)
    end

    it "deletes a key and leaves external URLs alone" do
      expect(client).to receive(:delete_object).with(bucket: bucket, key: key).once
      storage.delete_file(bucket_name: bucket, file_name: key)
      storage.delete_file(bucket_name: bucket, file_name: "https://example.invalid/object")
    end

    it "refuses the public assets bucket before any S3 request" do
      assets = SwayDeployConfig.fetch("SWAY_GCS_BUCKET_ASSETS")
      expect { storage.upload_file(bucket_name: assets, bucket_file_path: key, local_file_path: __FILE__) }.to raise_error(ArgumentError)
      expect { storage.list_files(bucket_name: assets, prefix: "snapshots/") }.to raise_error(ArgumentError)
      expect { storage.delete_file(bucket_name: assets, file_name: key) }.to raise_error(ArgumentError)
      Dir.mktmpdir do |dir|
        expect { storage.download_file(bucket_name: assets, bucket_file_path: key, local_file_path: File.join(dir, "target")) }.to raise_error(ArgumentError)
      end
    end
  end
end
