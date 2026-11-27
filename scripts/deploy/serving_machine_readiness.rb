#!/usr/bin/env ruby
# frozen_string_literal: true

require "optparse"
require_relative "../../lib/sway/deploy/serving_machine_readiness"

target = nil #: String?
initial_deploy = false
timeout = Sway::Deploy::ServingMachineReadiness::DEFAULT_TIMEOUT #: Numeric

parser = OptionParser.new do |opts|
  opts.banner = "Usage: ruby scripts/deploy/serving_machine_readiness.rb [options]"
  opts.on("--target NAME", "Non-production target name (skips readiness check)") { |value| target = value }
  opts.on("--initial-deploy", "Initial deploy mode (skips readiness check)") { initial_deploy = true }
  opts.on("--timeout SECONDS", "SSH readiness timeout in seconds") do |value|
    parsed = Integer(value, exception: false) || Float(value, exception: false)
    raise OptionParser::InvalidArgument, value if parsed.nil? || parsed.negative?

    timeout = parsed
  end
end

begin
  parser.parse!(ARGV)
  raise OptionParser::InvalidArgument, ARGV.join(" ") unless ARGV.empty?

  exit Sway::Deploy::ServingMachineReadiness.run(
    target: target,
    initial_deploy: initial_deploy,
    timeout: timeout
  )
rescue OptionParser::ParseError, SwayDeployConfig::MissingValue => e
  warn(e.message)
  exit 1
end
