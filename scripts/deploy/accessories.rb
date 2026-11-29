#!/usr/bin/env ruby
# frozen_string_literal: true

require "optparse"
require_relative "../../lib/sway/deploy/accessories"

initial_deploy = false
deploy_config_path = Sway::Deploy::Accessories::DEFAULT_DEPLOY_CONFIG_PATH

parser = OptionParser.new do |opts|
  opts.banner = "Usage: ruby scripts/deploy/accessories.rb [options]"
  opts.on("--initial-deploy", "Boot accessories for initial deploy instead of rebooting") do
    initial_deploy = true
  end
  opts.on("--config PATH", "Path to deploy YAML configuration") do |value|
    deploy_config_path = value
  end
end

begin
  parser.parse!(ARGV)
  raise OptionParser::InvalidArgument, ARGV.join(" ") unless ARGV.empty?

  exit Sway::Deploy::Accessories.run(
    initial_deploy: initial_deploy,
    deploy_config_path: deploy_config_path
  )
rescue OptionParser::ParseError, ArgumentError, KeyError, SwayDeployConfig::MissingValue => e
  warn("accessories.rb: #{e.message}")
  exit 1
end
