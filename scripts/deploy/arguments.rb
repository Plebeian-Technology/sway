#!/usr/bin/env ruby
# frozen_string_literal: true

require_relative "../../lib/sway/deploy/arguments"

begin
  result = Sway::Deploy::Arguments.parse(ARGV)
  if result.help?
    $stdout.write(Sway::Deploy::Arguments::USAGE)
    exit Sway::Deploy::Arguments::HELP_EXIT_CODE
  end

  $stdout.write(result.to_shell_assignments)
  exit 0
rescue Sway::Deploy::Arguments::ParseError => e
  $stderr.write("#{e.message}\n")
  $stderr.write("\n#{Sway::Deploy::Arguments::USAGE}") if e.include_usage?
  exit 1
end
