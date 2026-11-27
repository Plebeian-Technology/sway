#!/usr/bin/env ruby
# frozen_string_literal: true

require "optparse"
require_relative "../../lib/sway/deploy/image_store_probe"

timeout = Sway::Deploy::ImageStoreProbe::DEFAULT_TIMEOUT #: Numeric

parser = OptionParser.new do |opts|
  opts.on("--timeout SECONDS", Float, "Deadline in seconds") do |value|
    timeout = value
  end
end

begin
  parser.parse!(ARGV)
  unless ARGV.empty?
    warn("image_store_probe.rb: unexpected arguments: #{ARGV.join(" ")}")
    exit 2
  end
  exit Sway::Deploy::ImageStoreProbe.run(timeout: timeout)
rescue OptionParser::ParseError, ArgumentError => e
  warn("image_store_probe.rb: #{e.message}")
  exit 2
rescue SwayDeployConfig::MissingValue => e
  warn(e.message)
  exit 1
end
