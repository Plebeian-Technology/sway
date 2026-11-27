#!/usr/bin/env ruby
# frozen_string_literal: true

require "optparse"
require_relative "../../lib/sway/deploy/name_lookup_note"

resolver_cmd = nil #: String?
timeout = Sway::Deploy::NameLookupNote::DEFAULT_TIMEOUT #: Numeric
slow_threshold = Sway::Deploy::NameLookupNote::DEFAULT_SLOW_THRESHOLD #: Numeric

OptionParser.new do |parser|
  parser.banner = "Usage: ruby scripts/deploy/name_lookup_note.rb [options]"
  parser.on("--resolver-cmd PATH", String, "Executable to resolve host name") { |value| resolver_cmd = value }
  parser.on("--timeout SECONDS", Float, "Lookup timeout in seconds") { |value| timeout = value }
  parser.on("--slow-threshold SECONDS", Float, "Elapsed seconds above which lookup is noted as slow") do |value|
    slow_threshold = value
  end
end.parse!(ARGV)

exit Sway::Deploy::NameLookupNote.run(
  resolver_cmd: resolver_cmd,
  timeout: timeout,
  slow_threshold: slow_threshold
)
