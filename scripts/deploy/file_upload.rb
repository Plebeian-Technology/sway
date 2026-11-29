#!/usr/bin/env ruby
# frozen_string_literal: true

require "optparse"
require_relative "../../lib/sway/deploy/file_upload"

skip = false

parser = OptionParser.new do |opts|
  opts.banner = "Usage: ruby scripts/deploy/file_upload.rb [options]"
  opts.on("--skip-file-upload", "Skip copying geojson and seed files to cloud storage") { skip = true }
  opts.on("--skip-file-uploads", "Alias for --skip-file-upload") { skip = true }
end

begin
  parser.parse!(ARGV)
  raise OptionParser::InvalidArgument, ARGV.join(" ") unless ARGV.empty?

  exit Sway::Deploy::FileUpload.run(skip: skip)
rescue OptionParser::ParseError, ArgumentError, SwayDeployConfig::MissingValue => e
  warn(e.message)
  exit 1
end
