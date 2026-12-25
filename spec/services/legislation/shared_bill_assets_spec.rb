# frozen_string_literal: true

require "rails_helper"
require "aws-sdk-s3"

RSpec.describe Legislation::SharedBillAssets do
  # @type self: SharedBillAssetsSpecContext
  include ActiveSupport::Testing::TimeHelpers

  let(:objects) { {} }
  let(:client) do
    Aws::S3::Client.new(stub_responses: true, region: "us-east-1", access_key_id: "fixture", secret_access_key: "fixture")
  end
  let(:store) { Legislation::SharedAssetStore.new(client, "shared-test") }
  let(:options) do
    {kind: "pdf", key: "tenant/url?secret", ttl: 60, provider: "legistar",
     max_bytes: 100, validate: ->(bytes) { bytes.start_with?("%PDF") }}
  end

  before do
    allow(Legislation::SharedAssetStore).to receive(:open).and_return(store)
    client.stub_responses(:get_object, lambda do |context|
      entry = objects[context.params.fetch(:key)]
      entry || "NoSuchKey"
    end)
    client.stub_responses(:put_object, lambda do |context|
      params = context.params
      key = params.fetch(:key)
      entry = objects[key]
      matches = entry ? params[:if_match] == entry.fetch(:etag) : params[:if_none_match] == "*"
      if matches
        etag = SecureRandom.hex
        objects[key] = {etag: etag, body: params.fetch(:body)}
        {etag: etag} #: Hash[Symbol, String]
      else
        "PreconditionFailed"
      end
    end)
  end

  it "reuses validated bytes with the original observation time across clients" do
    freeze_time do
      original = Time.current.to_i
      expect(described_class.fetch(**options) { "%PDF\xff".b }).to eq("%PDF\xff".b)
      expect(objects.keys.fetch(0)).to match(%r{\Abill-assets/v1/pdf/[a-f0-9]{64}\z})
      expect(objects.values.fetch(0)[:body]).not_to include("secret")
      travel 59.seconds
      expect(Legislation::Traffic).to receive(:cache_hit).with("legistar")
      hit = ->(timestamp) { expect(timestamp).to eq(original) }
      expect(described_class.fetch(**options, on_hit: hit) { raise "duplicate" }).to eq("%PDF\xff".b)
      travel 1.second
      expect(described_class.fetch(**options) { "%PDFnew" }).to eq("%PDFnew")
    end
  end

  it "does not accept swapped, damaged, oversized or semantically invalid content" do
    described_class.fetch(**options) { "%PDFold" }
    stored = objects.values.fetch(0)
    stored[:body] = stored.fetch(:body).sub("old", "bad")
    expect(described_class.fetch(**options) { "%PDFnew" }).to eq("%PDFnew")
    expect(described_class.fetch(**options, validate: ->(_) { false }) { "invalid" }).to eq("invalid")
    expect(described_class.fetch(**options) { "%PDF" + "x" * 200 }.size).to eq(204)
    expect(described_class.fetch(**options) { "%PDFagain" }).to eq("%PDFagain")
    described_class.fetch(**options, key: "other") { "%PDFother" }
    objects[objects.keys.fetch(1)] = objects.values.fetch(0)
    expect(described_class.fetch(**options, key: "other") { "%PDFfixed" }).to eq("%PDFfixed")
  end

  it "forces refresh and releases a failed download without retrying the source" do
    described_class.fetch(**options) { "%PDFold" }
    expect(described_class.fetch(**options, force: true) { "%PDFfresh" }).to eq("%PDFfresh")
    expect(described_class.fetch(**options) { raise "duplicate" }).to eq("%PDFfresh")
    expect { described_class.fetch(**options, force: true) { raise "origin failed" } }.to raise_error("origin failed")
    expect(described_class.fetch(**options) { "%PDFretry" }).to eq("%PDFretry")
  end

  it "uses the winner's bytes after a concurrent miss" do
    described_class.fetch(**options) { "%PDFwinner" }
    winning_object = objects.values.fetch(0)
    objects.clear
    client.stub_responses(:put_object, lambda do |context|
      objects[context.params.fetch(:key)] = winning_object
      "PreconditionFailed"
    end)
    expect(described_class.fetch(**options) { raise "duplicate" }).to eq("%PDFwinner")
  end

  it "reclaims an expired lease and fences the original slow writer" do
    original = described_class.fetch(**options) do
      travel 121.seconds do
        expect(described_class.fetch(**options) { "%PDFwinner" }).to eq("%PDFwinner")
      end
      "%PDFlate"
    end
    expect(original).to eq("%PDFlate")
    travel 122.seconds do
      expect(described_class.fetch(**options) { raise "duplicate" }).to eq("%PDFwinner")
    end
  end

  it "waits for an active claim and reads the completed object" do
    described_class.fetch(**options) { "%PDFcomplete" }
    object = objects.values.fetch(0)
    completed = object.fetch(:body)
    object[:body] = "pending #{Time.current.to_i} #{SecureRandom.hex}"
    allow_any_instance_of(described_class).to receive(:sleep) { object[:body] = completed }
    expect(described_class.fetch(**options) { raise "duplicate" }).to eq("%PDFcomplete")
  end

  it "does not republish or repeat a provider request on a storage failure" do
    client.stub_responses(:put_object, {etag: "claimed"}, "AccessDenied")
    calls = 0
    bytes = described_class.fetch(**options) do
      calls += 1
      "%PDFok"
    end
    expect(bytes).to eq("%PDFok")
    expect(calls).to eq(1)
    client.stub_responses(:get_object, "AccessDenied")
    expect(described_class.fetch(**options) { "%PDFdirect" }).to eq("%PDFdirect")
    allow(Legislation::SharedAssetStore).to receive(:open).and_return(nil)
    expect(described_class.fetch(**options) { nil }).to be_nil
  end

  it "bypasses shared storage after a network error and tries it again when the cooldown expires" do
    now = 100.0
    allow(Process).to receive(:clock_gettime).and_call_original
    allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC) { now }
    client.stub_responses(:get_object, ->(_) { raise Seahorse::Client::NetworkingError.new(Errno::ETIMEDOUT.new("test")) })
    expect(described_class.fetch(**options) { "%PDFdirect" }).to eq("%PDFdirect")

    client.stub_responses(:get_object, "NoSuchKey")
    now += Legislation::SharedAssetStore::RETRY_DELAY_SECONDS - 1
    expect(described_class.fetch(**options, key: "another") { "%PDFbypass" }).to eq("%PDFbypass")
    expect(client.api_requests.pluck(:operation_name)).to eq([:get_object])

    now += 1
    expect(described_class.fetch(**options, key: "another") { "%PDFrecovered" }).to eq("%PDFrecovered")
    expect(client.api_requests.pluck(:operation_name)).to eq(%i[get_object get_object put_object put_object])
  end
end
