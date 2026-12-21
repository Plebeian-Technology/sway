# frozen_string_literal: true

require "spec_helper"
require "erb"
require "yaml"
require "support/env_helpers"
require_relative "../../lib/sway_deploy_config"

# @lat: [[backup-storage#Role files]]
RSpec.describe "Private backup mounts" do
  include EnvHelpers

  let(:deploy_config) do
    template = File.read(File.join(SwayDeployConfig.root, "config/deploy.yml"))
    YAML.safe_load(ERB.new(template).result, aliases: true)
  end

  it "keeps the unrendered template parseable by YAML tooling" do
    template = File.read(File.join(SwayDeployConfig.root, "config/deploy.yml"))
    expect(YAML.safe_load(template, aliases: true)).to have_key("accessories")
  end

  it "restricts the web role to boot snapshots and gives only jobs the monitor and legislation files" do
    shared = %w[replica-ca.pem backup-target.env snapshot.json]
    jobs = %w[legislation.json monitor.json]
    web = deploy_config.dig("servers", "web", "options", "mount")
    job = deploy_config.dig("servers", "job", "options", "mount")
    (shared + jobs).each do |name|
      mount = "type=bind,source=/etc/sway/#{name},target=/etc/sway/#{name},readonly"
      expect(job).to include(mount)
      if shared.include?(name)
        expect(web).to include(mount)
      else
        expect(web).not_to include(mount)
      end
    end
    expect(deploy_config.dig("env", "clear")).to include(
      "SWAY_DEPLOY_CONFIG_FILE" => "/etc/sway/backup-target.env",
      "SWAY_LITESTREAM_TARGET_ID" => SwayDeployConfig.litestream_target_id
    )
    expect(deploy_config.fetch("builder").to_s).not_to match(/backup-target|replica-ca|SWAY_LITESTREAM_TARGET_ID/)
    expect(deploy_config.to_s).not_to match(/AWS_ACCESS_KEY_ID|SECRET_ACCESS_KEY/)
  end

  it "keeps private S3 files and pins out of the Google deployment" do
    with_env("SWAY_LITESTREAM_BACKEND" => "gs") do
      expect(deploy_config.to_s).not_to match(%r{/etc/sway/(backup-target|replica-ca|snapshot|legislation|monitor)|SWAY_LITESTREAM_TARGET_ID})
    end
  end
end
