#!/usr/bin/env ruby
# frozen_string_literal: true

require "optparse"
require_relative "../../lib/sway/deploy/release_tag"

no_build = false

parser = OptionParser.new do |opts|
  opts.banner = "Usage: ruby scripts/deploy/release_tag.rb [--no-build]"
  opts.on("--no-build", "Skip tagging and pushing because no image was built") { no_build = true }
end

begin
  parser.parse!(ARGV)
  raise OptionParser::InvalidArgument, ARGV.join(" ") unless ARGV.empty?

  exit Sway::Deploy::ReleaseTag.run(no_build: no_build)
rescue OptionParser::ParseError => e
  warn(e.message)
  exit 1
end
