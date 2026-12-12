# frozen_string_literal: true

require "rails_helper"
require "erb"
require "yaml"

RSpec.describe "Legislation proxy deployment" do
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

  context "with an invalid exit node" do
    let(:node) { "192.0.2.1" }

    it "rejects a non-Tailscale address at deploy time" do
      expect { deploy }.to raise_error(ArgumentError, /SWAY_MULLVAD_EXIT_NODE/)
    end
  end

  it "only sets the legislation proxy for the application" do
    expect(deploy.dig("env", "clear", "LEGISLATION_HTTP_PROXY")).to eq("http://sway-egress:8080")
    expect(deploy.fetch("accessories").to_s).not_to include("LEGISLATION_HTTP_PROXY")
    expect(deploy.dig("env", "clear").keys).not_to include("HTTP_PROXY", "HTTPS_PROXY")
  end

  it "retains a separate identity without host networking or privileges" do
    accessory = deploy.fetch("accessories").fetch("legislation_proxy")
    expect(accessory).to include(
      "service" => "sway-egress", "role" => "job",
      "volumes" => ["sway-egress-state:/var/lib/tailscale"],
      "files" => ["deploy/legislation-proxy.sh:/usr/local/bin/legislation-proxy:ro"],
      "cmd" => "sh /usr/local/bin/legislation-proxy",
      "env" => {"clear" => {"SWAY_MULLVAD_EXIT_NODE" => node}}
    )
    expect(accessory.keys).not_to include("port", "proxy", "network")
    expect(accessory.fetch("options")).to eq("cap-drop" => ["ALL"], "security-opt" => ["no-new-privileges:true"])
  end

  describe "connection admission" do
    def forward(node, state: "Running", exit_node: node, online: true)
      status = {"BackendState" => state, "Self" => {"Online" => true, "TailscaleIPs" => ["#{node}/32"]}}
      status["ExitNodeStatus"] = {"Online" => online, "TailscaleIPs" => ["#{exit_node}/32"]} if exit_node
      Dir.mktmpdir("legislation-proxy", Rails.root.join("tmp").to_s) do |dir|
        File.write("#{dir}/tailscale", "#!/bin/sh\ncat <<'JSON'\n#{JSON.pretty_generate(status)}\nJSON\n")
        File.write("#{dir}/nc", "#!/bin/sh\necho \"$@\"\n")
        File.chmod(0o755, "#{dir}/tailscale", "#{dir}/nc")
        Sway::Subprocess.capture3(
          "/usr/bin/env", "PATH=#{dir}:/usr/bin:/bin", "SWAY_MULLVAD_EXIT_NODE=#{node}",
          "sh", Rails.root.join("deploy", "legislation-proxy.sh").to_s, "forward", timeout_seconds: 5
        )
      end
    end

    it "forwards only to the private listener when the selected exit is online" do
      stdout, stderr, status = forward(node)
      expect(status).to be_success, stderr
      expect(stdout.strip).to eq("127.0.0.1 8081")
    end

    it "closes connections on startup, logout, exit loss and mismatched state" do
      [{state: "Starting"}, {state: "NeedsLogin"}, {exit_node: nil}, {online: false}, {exit_node: "100.66.44.33"}].each do |args|
        stdout, _stderr, status = forward(node, **args)
        expect(status).not_to be_success
        expect(stdout).to be_empty
      end
    end
  end
end
