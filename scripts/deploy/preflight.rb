#!/usr/bin/env ruby
# frozen_string_literal: true

require "optparse"
require_relative "../../lib/sway/deploy/preflight"

target = nil #: String?
initial_deploy = false
resolver_cmd = nil #: String?

parser = OptionParser.new do |opts|
  opts.banner = "Usage: ruby scripts/deploy/preflight.rb [options]"
  opts.on("--target NAME", String, "Non-production target name (skips readiness check)") { |value| target = value }
  opts.on("--initial-deploy", "Initial deploy mode (skips readiness check)") { initial_deploy = true }
  opts.on("--resolver-cmd PATH", String, "Executable to resolve host name") { |value| resolver_cmd = value }
end

begin
  parser.parse!(ARGV)
  raise OptionParser::InvalidArgument, ARGV.join(" ") unless ARGV.empty?

  exit Sway::Deploy::Preflight.run(
    target: target,
    initial_deploy: initial_deploy,
    resolver_cmd: resolver_cmd
  )
rescue OptionParser::ParseError, SwayDeployConfig::MissingValue => e
  warn(e.message)
  exit 1
end
