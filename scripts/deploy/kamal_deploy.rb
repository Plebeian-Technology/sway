#!/usr/bin/env ruby
# frozen_string_literal: true

require "optparse"
require_relative "../../lib/sway/deploy/kamal_deploy"

target = nil #: String?
initial_deploy = false
no_build = false

parser = OptionParser.new do |opts|
  opts.banner = "Usage: ruby scripts/deploy/kamal_deploy.rb [options]"
  opts.on("--target NAME", "Deploy target name") { |value| target = value }
  opts.on("--initial-deploy", "Run initial kamal deploy instead of redeploy") { initial_deploy = true }
  opts.on("--no-build", "Skip building and pushing a new image (-P)") { no_build = true }
end

begin
  parser.parse!(ARGV)
  raise OptionParser::InvalidArgument, ARGV.join(" ") unless ARGV.empty?

  result = Sway::Deploy::KamalDeploy.run(
    target: target,
    initial_deploy: initial_deploy,
    no_build: no_build
  )
  exit(result.success? ? 0 : 1)
rescue OptionParser::ParseError, ArgumentError => e
  warn("kamal_deploy.rb: #{e.message}")
  exit 1
end
