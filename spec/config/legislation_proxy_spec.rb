# frozen_string_literal: true

require "rails_helper"
require "erb"
require "yaml"
require_relative "../../lib/sway/deploy/legislation_proxy_image"

RSpec.describe "Legislation proxy deployment" do
  # @type self: LegislationProxySpecContext
  let(:node) { "100.100.22.33" }
  let(:deploy) do
    allow(SwayDeployConfig).to receive(:[]).and_call_original
    allow(SwayDeployConfig).to receive(:[]).with("SWAY_MULLVAD_EXIT_NODE").and_return(node)
    YAML.safe_load(ERB.new(Rails.root.join("config", "deploy.yml").read).result, aliases: true)
  end

  context "without an exit node" do
    let(:node) { " " }

    it "keeps direct connections and creates no proxy" do
      expect(deploy.fetch("accessories")).not_to have_key("legislation_proxy")
      expect(deploy.dig("env", "clear")).not_to have_key("LEGISLATION_HTTP_PROXY")
    end
  end

  context "with automatic selection" do
    let(:node) { "auto:any" }

    it "passes the selector to the accessory and enables the private proxy" do
      expect(deploy.dig("accessories", "legislation_proxy", "env", "clear", "SWAY_MULLVAD_EXIT_NODE")).to eq(node)
      expect(deploy.dig("env", "clear", "LEGISLATION_HTTP_PROXY")).to eq("http://sway-egress:8080")
    end
  end

  context "with an invalid exit node" do
    let(:node) { "192.0.2.1" }

    it "rejects a non-Tailscale address at deploy time" do
      expect { deploy }.to raise_error(ArgumentError, /SWAY_MULLVAD_EXIT_NODE/)
    end
  end

  it "changes the tag for image inputs and reuses it for mounted files" do
    Dir.mktmpdir do |dir|
      stub_const("Sway::Deploy::LegislationProxyImage::CONTEXT", dir)
      File.write(File.join(dir, "Dockerfile"), "FROM ruby")
      File.write(File.join(dir, "proxy_dial.go"), "first")
      original = Sway::Deploy::LegislationProxyImage.image
      File.write(File.join(dir, "guard.rb"), "mounted")
      expect(Sway::Deploy::LegislationProxyImage.image).to eq(original)
      File.write(File.join(dir, "proxy_dial.go"), "second")
      changed = Sway::Deploy::LegislationProxyImage.image
      expect(changed).not_to eq(original)
      File.write(File.join(dir, "Dockerfile"), "FROM alpine")
      expect(Sway::Deploy::LegislationProxyImage.image).not_to eq(changed)
    end
  end

  it "only sets the legislation proxy for the application" do
    expect(deploy.dig("env", "clear", "LEGISLATION_HTTP_PROXY")).to eq("http://sway-egress:8080")
    expect(deploy.fetch("accessories").to_s).not_to include("LEGISLATION_HTTP_PROXY")
    expect(deploy.dig("env", "clear").keys).not_to include("HTTP_PROXY", "HTTPS_PROXY")
  end

  it "disables subnet routes when selecting the exit" do
    launcher = Rails.root.join("deploy", "legislation-proxy.sh").read
    expect(launcher).to match(/tailscale set .*--accept-routes=false .*--exit-node=/)
  end

  it "retains a separate identity without host networking or privileges" do
    accessory = deploy.fetch("accessories").fetch("legislation_proxy")
    expect(accessory.fetch("image")).to eq(Sway::Deploy::LegislationProxyImage.image)
    expect(accessory).to include(
      "service" => "sway-egress", "role" => "job",
      "volumes" => ["sway-egress-state:/var/lib/tailscale"],
      "files" => [
        "deploy/legislation-proxy.sh:/usr/local/bin/legislation-proxy:ro",
        "deploy/egress/guard.rb:/usr/local/bin/guard.rb:ro"
      ],
      "cmd" => "sh /usr/local/bin/legislation-proxy",
      "env" => {"clear" => {"SWAY_MULLVAD_EXIT_NODE" => node}}
    )
    expect(accessory.keys).not_to include("port", "proxy", "network")
    expect(accessory.fetch("options")).to eq("cap-drop" => ["ALL"], "security-opt" => ["no-new-privileges:true"])
  end
end
