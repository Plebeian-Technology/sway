# frozen_string_literal: true

require "spec_helper"
require "erb"
require "yaml"
require "support/env_helpers"
require_relative "../../lib/sway_deploy_config"

# @lat: [[proton-snapshot-export#Twice-daily snapshot staging]]
RSpec.describe "Encrypted snapshot mounts" do
  include EnvHelpers

  let(:deploy_config) do
    template = File.read(File.join(SwayDeployConfig.root, "config/deploy.yml"))
    YAML.safe_load(ERB.new(template).result, aliases: true)
  end

  it "packages the CMS executable in the final worker image" do
    recipe = File.read(File.join(SwayDeployConfig.root, "docker/dockerfiles/production.alpine.dockerfile"))
    runtime = recipe.split(/^FROM base$/).fetch(1)
    expect(runtime).to match(/^ +openssl +\\$/)
    expect(runtime).to include("openssl cms -help")
  end

  it "keeps staging disabled without an explicit selection" do
    with_env("SWAY_PROTON_STAGING" => nil) do
      expect(deploy_config.to_s).not_to include("/proton")
    end
  end

  it "keeps the recipient read-only and the writable staging mount private to jobs" do
    with_env("SWAY_PROTON_STAGING" => "enabled") do
      mounts = deploy_config.dig("servers", "job", "options", "mount")
      expect(mounts).to include("type=bind,source=/etc/sway/proton,target=/run/sway/proton,readonly",
        "type=bind,source=/var/lib/sway/proton-stage,target=/sway/proton-stage")
      expect(deploy_config.dig("servers", "web").to_s).not_to include("/proton")
      expect(deploy_config.fetch("accessories").to_s).not_to include("/proton")
    end
  end

  it "keeps a rollback free of staging mounts" do
    with_env("SWAY_PROTON_STAGING" => "enabled", "SWAY_LITESTREAM_BACKEND" => "gs") do
      expect(deploy_config.to_s).not_to include("/proton")
    end
  end
end
