#!/usr/bin/env ruby
# frozen_string_literal: true

require "optparse"
require_relative "../../lib/sway/deploy/target_check"

config_dir = File.join(Dir.pwd, "config")

parser = OptionParser.new do |opts|
  opts.banner = "Usage: ruby scripts/deploy/target_check.rb [NAME] [--config-dir DIR]"
  opts.on("--config-dir DIR", String, "Directory containing deploy config files") { |value| config_dir = value }
end

begin
  parser.parse!(ARGV)
  raise OptionParser::InvalidArgument, ARGV[1..].join(" ") if ARGV.length > 1

  exit(Sway::Deploy::TargetCheck.run(ARGV[0], config_dir: config_dir))
rescue OptionParser::ParseError => e
  warn(e.message)
  exit 1
end
