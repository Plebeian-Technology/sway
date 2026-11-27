#!/usr/bin/env ruby
# frozen_string_literal: true

require "optparse"
require_relative "../../lib/sway/deploy/release_metadata"

no_build = false
digest_script = Sway::Deploy::ReleaseMetadata::DEFAULT_DIGEST_SCRIPT

parser = OptionParser.new do |opts|
  opts.banner = "Usage: ruby scripts/deploy/release_metadata.rb [options]"
  opts.on("--no-build", "Skip release metadata computation") { no_build = true }
  opts.on("--digest-script PATH", "Path to uncommitted digest script") { |value| digest_script = value }
end

begin
  parser.parse!(ARGV)
  raise OptionParser::InvalidArgument, ARGV.join(" ") unless ARGV.empty?

  result = Sway::Deploy::ReleaseMetadata.run(
    no_build: no_build,
    digest_script: digest_script
  )
  exit result.exit_status unless result.success?

  $stdout.write(result.to_shell_assignments)
  exit 0
rescue OptionParser::ParseError, ArgumentError => e
  warn("release_metadata.rb: #{e.message}")
  exit 2
end
