#!/usr/bin/env ruby
# frozen_string_literal: true

require "shellwords"
require_relative "../../lib/sway/deploy/secrets_unlock"

result = Sway::Deploy::SecretsUnlock.run
exit(result.exit_status) unless result.success?

session = result.session
$stdout.write("BW_SESSION=#{Shellwords.escape(session)}\n") if session
exit(0)
