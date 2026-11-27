#!/usr/bin/env ruby
# frozen_string_literal: true

require_relative "../../lib/sway/deploy/runner"

exit Sway::Deploy::Runner.run(ARGV, repo_root: Dir.pwd)
