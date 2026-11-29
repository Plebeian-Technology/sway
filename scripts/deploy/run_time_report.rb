#!/usr/bin/env ruby
# frozen_string_literal: true

require "optparse"
require_relative "../../lib/sway/deploy/run_time_report"

now = nil #: Time?

parser = OptionParser.new do |opts|
  opts.banner = "Usage: ruby scripts/deploy/run_time_report.rb [--now-epoch EPOCH] STARTED_AT STARTED_EPOCH EXIT_CODE"
  opts.on("--now-epoch EPOCH", Integer, "Override current epoch timestamp (for testing)") do |epoch|
    now = Time.at(epoch).utc
  end
end

begin
  parser.parse!(ARGV)
  raise OptionParser::InvalidArgument, "expected STARTED_AT STARTED_EPOCH EXIT_CODE" unless ARGV.length == 3

  started_at = ARGV.fetch(0)
  started_epoch = Integer(ARGV.fetch(1), 10)
  exit_code = Integer(ARGV.fetch(2), 10)

  exit Sway::Deploy::RunTimeReport.run(
    started_at: started_at,
    started_epoch: started_epoch,
    exit_code: exit_code,
    now: now || Time.now.utc
  )
rescue OptionParser::ParseError, ArgumentError => e
  warn(e.message)
  exit 1
end
