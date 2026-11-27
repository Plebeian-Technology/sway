#!/usr/bin/env ruby
# frozen_string_literal: true

require "optparse"
require_relative "../../lib/sway/deploy/kamal_env"

file_option = nil #: String?

parser = OptionParser.new do |opts|
  opts.banner = "Usage: ruby scripts/deploy/kamal_env.rb [--file PATH] [PATH]"
  opts.on("--file PATH", "Path to .env.kamal file (default: #{Sway::Deploy::KamalEnv::DEFAULT_PATH})") do |value|
    file_option = value
  end
end

begin
  parser.parse!(ARGV)
  raise OptionParser::InvalidArgument, ARGV.join(" ") if ARGV.length > 1 || (!file_option.nil? && !ARGV.empty?)

  path = file_option || ARGV.first || Sway::Deploy::KamalEnv::DEFAULT_PATH
  exit Sway::Deploy::KamalEnv.run(path: path)
rescue OptionParser::ParseError => e
  warn("kamal_env.rb: #{e.message}")
  exit 1
end
