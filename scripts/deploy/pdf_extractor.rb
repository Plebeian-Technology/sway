#!/usr/bin/env ruby
# frozen_string_literal: true

require "optparse"
require_relative "../../lib/sway/deploy/pdf_extractor"

target = nil #: String?
poll_count = Sway::Deploy::PdfExtractor::DEFAULT_HEALTH_POLLS
poll_interval = Sway::Deploy::PdfExtractor::DEFAULT_HEALTH_POLL_INTERVAL #: Numeric

parser = OptionParser.new do |opts|
  opts.banner = "Usage: ruby scripts/deploy/pdf_extractor.rb [options]"
  opts.on("--target NAME", "Non-production target name (skips host pdf-extractor deploy)") { |value| target = value }
  opts.on("--poll-count N", "Number of health check attempts") do |value|
    parsed = Integer(value, exception: false)
    raise OptionParser::InvalidArgument, value if parsed.nil? || parsed < 1

    poll_count = parsed
  end
  opts.on("--poll-interval SECONDS", "Seconds between failed health check attempts") do |value|
    parsed = Integer(value, exception: false) || Float(value, exception: false)
    raise OptionParser::InvalidArgument, value if parsed.nil? || parsed.negative? || !Float(parsed).finite?

    poll_interval = parsed
  end
end

begin
  parser.parse!(ARGV)
  raise OptionParser::InvalidArgument, ARGV.join(" ") unless ARGV.empty?

  exit Sway::Deploy::PdfExtractor.run(
    target: target,
    poll_count: poll_count,
    poll_interval: poll_interval
  )
rescue OptionParser::ParseError, ArgumentError, SwayDeployConfig::MissingValue => e
  warn(e.message)
  exit 1
end
