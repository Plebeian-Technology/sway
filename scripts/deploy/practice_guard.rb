#!/usr/bin/env ruby
# frozen_string_literal: true

require_relative "../../lib/sway/deploy/practice_guard"

target = ARGV[0]
exit(Sway::Deploy::PracticeGuard.run(target))
