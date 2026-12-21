# frozen_string_literal: true

require "active_support"
require "active_support/core_ext"
require "digest/md5"
require "spec_helper"
require "openssl"
require "json"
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

    let(:directory) { Dir.mktmpdir }
    let(:ca_path) { File.join(directory, "replica-ca.pem") }
    let(:target) { SwayDeployConfig.litestream_target_id }
    let(:role_data) do
      {"role" => "snapshot", "target" => target,
       "access-key-id" => "snap_test_only_001", "secret-access-key" => "synthetic" * 5}
    end

    before do
      stub_const("Aws::S3::Client", Class.new do
        def initialize(**options)
          raise "Unexpected client construction"
        end
      end)
      stub_const("SwayBackupStorage::DIRECTORY", directory)
      allow(SwayDeployConfig).to receive(:[]).and_call_original
      allow(SwayDeployConfig).to receive(:[]).with("SWAY_LITESTREAM_TARGET_ID").and_return(target)
      allow(SwayDeployConfig).to receive(:[]).with("SWAY_BACKUP_S3_REGION").and_return(nil)
      key = OpenSSL::PKey::EC.generate("prime256v1")
      cert = OpenSSL::X509::Certificate.new
      cert.subject = cert.issuer = OpenSSL::X509::Name.parse("/CN=synthetic")
      cert.public_key = key
      cert.not_before = Time.now.utc - 60
      cert.not_after = Time.now.utc + 3600
      cert.sign(key, "SHA256")
      File.write(ca_path, cert.to_pem, perm: 0o644)
      File.write(File.join(directory, "snapshot.json"), JSON.generate(role_data), perm: 0o600)
    end

    it "uses the pinned endpoint, path addressing, trusted CA and snapshot identity" do
      expect(Aws::S3::Client).to receive(:new).with(hash_including(
        endpoint: endpoint, region: "us-east-1", force_path_style: true, ssl_verify_peer: true, ssl_ca_bundle: ca_path,
        retry_mode: "standard", max_attempts: 3, access_key_id: role_data.fetch("access-key-id"),
        secret_access_key: role_data.fetch("secret-access-key")
      )).and_return(client)
      expect(described_class.client(bucket_name: bucket)).to equal(client)
    end

    it "uses only the dedicated identity for each bucket and the list-only monitor" do
      {"monitor" => "mon_test_only_001", "legislation" => "leg_test_only_001"}.each do |role, id|
        data = role_data.merge("role" => role, "access-key-id" => id)
        File.write(File.join(directory, "#{role}.json"), JSON.generate(data), perm: 0o600)
      end
      allow(client).to receive(:list_objects_v2).and_return(double(contents: [], is_truncated: false))
      expect(Aws::S3::Client).to receive(:new).with(hash_including(access_key_id: "mon_test_only_001", max_attempts: 1)).and_return(client)
      expect(Aws::S3::Client).to receive(:new).with(hash_including(access_key_id: "leg_test_only_001", max_attempts: 3)).and_return(client)
      storage.list_files(bucket_name: bucket, prefix: "litestream/test/ltx/", monitor: true)
      storage.list_files(bucket_name: SwayDeployConfig.fetch("SWAY_GCS_BUCKET_LEGISLATION"), prefix: "legislation/")
    end

    it "refuses missing or blank target pins before reading credentials" do
      expect(described_class).not_to receive(:read_identity)
      expect(Aws::S3::Client).not_to receive(:new)
      [nil, "", " "].each do |pin|
        allow(SwayDeployConfig).to receive(:[]).with("SWAY_LITESTREAM_TARGET_ID").and_return(pin)
        expect { described_class.client(bucket_name: bucket) }.to raise_error(ArgumentError, "Backup target mismatch")
      end
    end

    it "refuses inactive S3, unpinned endpoints and mismatched target files" do
      expect(Aws::S3::Client).not_to receive(:new)
      allow(SwayDeployConfig).to receive(:[]).with("SWAY_LITESTREAM_BACKEND").and_return("gs")
      expect { described_class.client(monitor: true) }.to raise_error(ArgumentError)
      allow(SwayDeployConfig).to receive(:[]).with("SWAY_LITESTREAM_BACKEND").and_return("s3")
      allow(SwayDeployConfig).to receive(:[]).with("SWAY_LITESTREAM_TARGET_ID").and_return("other")
      expect { described_class.client(bucket_name: bucket) }.to raise_error(ArgumentError)
      allow(SwayDeployConfig).to receive(:[]).with("SWAY_LITESTREAM_TARGET_ID").and_return(target)
      allow(SwayDeployConfig).to receive(:[]).with("SWAY_BACKUP_S3_ENDPOINT").and_return("https://other.invalid:9000")
      expect { described_class.client(bucket_name: bucket) }.to raise_error(ArgumentError)
    end

    it "accepts the configured signing region" do
      allow(SwayDeployConfig).to receive(:[]).with("SWAY_BACKUP_S3_REGION").and_return("us-west-2")
      expect(Aws::S3::Client).to receive(:new).with(hash_including(region: "us-west-2")).and_return(client)
      described_class.client(bucket_name: bucket)
    end

    it "refuses missing, unsafe, malformed or mismatched credentials without disclosing them" do
      expect(Aws::S3::Client).not_to receive(:new)
      expect { described_class.client(monitor: true) }.to raise_error(ArgumentError, "Backup identity refused")
      path = File.join(directory, "snapshot.json")
      File.chmod(0o644, path)
      expect { described_class.client(bucket_name: bucket) }.to raise_error(ArgumentError, "Backup identity refused")
      File.chmod(0o600, path)
      bad = [role_data.merge("target" => "other"), role_data.merge("role" => "monitor"),
        role_data.merge("access-key-id" => "lsw_test_only_001"), role_data.merge("secret-access-key" => ""), role_data.merge("extra" => true)]
      (bad.map(&:to_json) + ["{synthetic"]).each do |payload|
        File.write(path, payload)
        expect { described_class.client(bucket_name: bucket) }.to raise_error(ArgumentError, "Backup identity refused")
      end
    end

    it "refuses malformed or writable CA files before constructing a client" do
      expect(Aws::S3::Client).not_to receive(:new)
      File.chmod(0o666, ca_path)
      expect { described_class.client(bucket_name: bucket) }.to raise_error(ArgumentError)
      File.chmod(0o644, ca_path)
      File.write(ca_path, "invalid")
      expect { described_class.client(bucket_name: bucket) }.to raise_error(ArgumentError)
    end

    it "rejects unknown or ambiguous buckets" do
      expect(Aws::S3::Client).not_to receive(:new)
      expect { described_class.client(bucket_name: "other") }.to raise_error(ArgumentError)
      allow(SwayDeployConfig).to receive(:[]).with("SWAY_GCS_BUCKET_LEGISLATION").and_return(bucket)
      expect { described_class.client(bucket_name: bucket) }.to raise_error(ArgumentError)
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
