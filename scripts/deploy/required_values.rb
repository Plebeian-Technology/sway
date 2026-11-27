#!/usr/bin/env ruby
# frozen_string_literal: true

require "optparse"
require_relative "../../lib/sway/deploy/required_values"

root = Dir.pwd

parser = OptionParser.new do |opts|
  opts.banner = "Usage: ruby scripts/deploy/required_values.rb [--root DIR]"
  opts.on("--root DIR", String, "Repository root containing config/credentials.yml.enc") { |value| root = value }
end

begin
  parser.parse!(ARGV)
  raise OptionParser::InvalidArgument, ARGV.join(" ") unless ARGV.empty?

  exit(Sway::Deploy::RequiredValues.run(root: root))
rescue OptionParser::ParseError => e
  warn(e.message)
  exit(1)
end
