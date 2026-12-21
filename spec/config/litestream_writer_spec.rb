# frozen_string_literal: true

require "tmpdir"
require_relative "../../lib/sway/deploy/litestream_writer"

# @lat: [[deploy-configuration#Private Litestream replica selection]]
RSpec.describe Sway::Deploy::LitestreamWriter do
  let(:writer_directory) { Dir.mktmpdir }
  let(:writer_input) { File.join(writer_directory, "writer.json") }
  let(:writer_identity) do
    {"role" => "litestream-writer", "target" => SwayDeployConfig.litestream_target_id,
     "access-key-id" => "lsw_test_only_001", "secret-access-key" => "synthetic" * 5}
  end

  around do |example|
    previous = ENV[SwayDeployConfig::FILE_VARIABLE]
    ENV[SwayDeployConfig::FILE_VARIABLE] = File.join(SwayDeployConfig.root, SwayDeployConfig::TEST_FILE)
    SwayDeployConfig.reload!
    example.run
  ensure
    ENV[SwayDeployConfig::FILE_VARIABLE] = previous
    SwayDeployConfig.reload!
  end

  before do
    File.write(writer_input, JSON.generate(writer_identity), perm: 0o600)
  end

  it "creates an exclusive owner-only package with one pinned replica and no substitutions" do
    path = described_class.package(writer_directory)
    expect(File.basename(path)).to eq("litestream-#{writer_identity.fetch("target")}.yml")
    expect(File.stat(path).mode & 0o777).to eq(0o400)
    db = YAML.safe_load_file(path).fetch("dbs")
    expect(db.length).to eq(1)
    expect(db.first.fetch("path")).to eq("/data/production.sqlite3")
    expect(db.first.fetch("replica")).to eq(
      "type" => "s3", "region" => "us-east-1", "force-path-style" => true,
      "endpoint" => SwayDeployConfig.fetch("SWAY_BACKUP_S3_ENDPOINT"),
      "bucket" => SwayDeployConfig.fetch("SWAY_GCS_BUCKET_DB"),
      "path" => SwayDeployConfig.fetch("SWAY_LITESTREAM_PATH"), "sync-interval" => "30s",
      "access-key-id" => writer_identity.fetch("access-key-id"), "secret-access-key" => writer_identity.fetch("secret-access-key")
    )
    expect { described_class.package(writer_directory) }.to raise_error(ArgumentError, "Writer package refused")
  end

  it "rejects a changed template before opening the writer identity" do
    template = File.join(SwayDeployConfig.root, "config/litestream/litestream.yml.erb")
    changed = File.read(template).sub("force-path-style: true", "force-path-style: false")
    allow(File).to receive(:read).and_call_original
    allow(File).to receive(:read).with(template).and_return(changed)
    expect { described_class.package(writer_directory) }.to raise_error(ArgumentError, "Writer package refused")
    expect(Dir.children(writer_directory)).to eq(["writer.json"])
  end

  it "refuses missing, unsafe, malformed, unrelated and incomplete credentials without disclosing them" do
    expect { described_class.package(Dir.mktmpdir) }.to raise_error(ArgumentError, "Writer package refused")
    File.chmod(0o644, writer_input)
    expect { described_class.package(writer_directory) }.to raise_error(ArgumentError, "Writer package refused")
    File.chmod(0o600, writer_input)
    bad = %w[admin monitor reader].map { |role| writer_identity.merge("role" => role) }
    bad += [writer_identity.merge("target" => "other"), writer_identity.merge("access-key-id" => "admin"),
      writer_identity.merge("secret-access-key" => "${ENV}"), writer_identity.merge("extra" => true)]
    bad += writer_identity.keys.map { |key| writer_identity.except(key) }
    (bad.map(&:to_json) + ["{broken"]).each do |payload|
      File.write(writer_input, payload)
      expect { described_class.package(writer_directory) }.to raise_error(ArgumentError, "Writer package refused")
    end
    expect(Dir.children(writer_directory)).to eq(["writer.json"])
  end
end
