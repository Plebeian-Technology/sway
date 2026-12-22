# frozen_string_literal: true

require "erb"
require "yaml"
require_relative "../support/env_helpers"
require_relative "../../lib/sway_deploy_config"

RSpec.describe "Shared bill assets mounts" do
  # @type self: SharedBillAssetsMountsSpecContext
  let(:directory) { "/etc/sway/shared-bill-assets" }
  let(:deploy) do
    YAML.safe_load(ERB.new(File.read("config/deploy.yml")).result, aliases: true)
  end
  let(:dip) do
    YAML.safe_load(ERB.new(File.read("dip.yml")).result, aliases: true)
  end

  it "leaves the mount and runtime configuration out of an ordinary deploy" do
    with_env("SWAY_SHARED_BILL_ASSETS" => "disabled") do
      expect(deploy.to_s).not_to include(directory, "SHARED_BILL_ASSETS_DIRECTORY")
    end
  end

  it "mounts the configuration read-only in web and job even with Google backups" do
    with_env("SWAY_SHARED_BILL_ASSETS" => "enabled", "SWAY_LITESTREAM_BACKEND" => "gs") do
      %w[web job].each do |role|
        expect(deploy.dig("servers", role, "options", "mount")).to contain_exactly(
          "type=bind,source=#{directory},target=#{directory},readonly"
        )
      end
      expect(deploy.dig("env", "clear", "SHARED_BILL_ASSETS_DIRECTORY")).to eq(directory)
      expect(deploy.fetch("builder").to_s).not_to include(directory, "SHARED_BILL_ASSETS_DIRECTORY")
    end
  end

  it "adds the development overlay only when a source directory is provided" do
    overlay = ".dockerdev/compose.shared-bill-assets.yml"
    with_env("SWAY_SHARED_BILL_ASSETS_DEV_DIR" => nil) do
      expect(dip.dig("compose", "files")).not_to include(overlay)
    end
    with_env("SWAY_SHARED_BILL_ASSETS_DEV_DIR" => "/example/config") do
      configured = YAML.safe_load(ERB.new(File.read("dip.yml")).result, aliases: true)
      expect(configured.dig("compose", "files")).to include(overlay)
    end

    services = YAML.safe_load_file(overlay, aliases: true).fetch("services")
    expect(services.keys).to contain_exactly("rails", "web", "jobs")
    services.each_value do |service|
      expect(service.dig("environment", "SHARED_BILL_ASSETS_DIRECTORY")).to eq(directory)
      expect(service.fetch("volumes")).to contain_exactly(a_hash_including(
        "type" => "bind", "target" => directory, "read_only" => true, "bind" => {"create_host_path" => false}
      ))
    end
  end
end
