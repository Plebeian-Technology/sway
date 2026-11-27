#!/usr/bin/env ruby
# frozen_string_literal: true

require "optparse"
require_relative "../../lib/sway/deploy/litestream_key"

target = nil #: String?
script_path = Sway::Deploy::LitestreamKey::DEFAULT_SCRIPT_PATH

parser = OptionParser.new do |opts|
  opts.banner = "Usage: ruby scripts/deploy/litestream_key.rb [options]"
  opts.on("--target NAME", "Non-production target name (skips Litestream keyfile provisioning)") do |value|
    target = value.empty? ? nil : value
  end
  opts.on("--script-path PATH", "Path to the Litestream keyfile provisioning script") do |value|
    script_path = value
  end
end

begin
  parser.parse!(ARGV)
  raise OptionParser::InvalidArgument, ARGV.join(" ") unless ARGV.empty?

  exit Sway::Deploy::LitestreamKey.run(
    target: target,
    script_path: script_path
  )
rescue OptionParser::ParseError, ArgumentError => e
  warn(e.message)
  exit 1
end
