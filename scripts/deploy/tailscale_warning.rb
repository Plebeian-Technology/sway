#!/usr/bin/env ruby
# frozen_string_literal: true

require "optparse"
require_relative "../../lib/sway/deploy/tailscale"

macos_app_path = Sway::Deploy::Tailscale::DEFAULT_MACOS_APP_PATH
timeout = Float(Sway::Deploy::Tailscale::DEFAULT_TIMEOUT)

OptionParser.new do |opts|
  opts.on("--macos-app-path PATH", String) do |value|
    macos_app_path = value
  end
  opts.on("--timeout SECONDS", Float) do |value|
    timeout = value
  end
end.parse!(ARGV)

exit Sway::Deploy::Tailscale.warn_if_inactive(
  macos_app_path: macos_app_path,
  timeout: timeout
)
