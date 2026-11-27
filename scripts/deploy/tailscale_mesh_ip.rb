#!/usr/bin/env ruby
# frozen_string_literal: true

require "optparse"
require "shellwords"
require_relative "../../lib/sway/deploy/tailscale_mesh_ip"

target = nil #: String?
macos_app_path = Sway::Deploy::Tailscale::DEFAULT_MACOS_APP_PATH

parser = OptionParser.new do |opts|
  opts.banner = "Usage: ruby scripts/deploy/tailscale_mesh_ip.rb [options]"
  opts.on("--target NAME", "Non-production target name (skips Tailscale probe)") do |value|
    target = value
  end
  opts.on("--macos-app-path PATH", "Path to macOS Tailscale app CLI") do |value|
    macos_app_path = value
  end
end

begin
  parser.parse!(ARGV)
  raise OptionParser::InvalidArgument, ARGV.join(" ") unless ARGV.empty?

  result = Sway::Deploy::TailscaleMeshIp.run(
    target: target,
    macos_app_path: macos_app_path
  )
  ip = result.tailscale_ip
  $stdout.write("SWAY_TAILSCALE_IP=#{Shellwords.escape(ip)}\n") unless ip.nil?
  exit result.exit_status
rescue OptionParser::ParseError, ArgumentError => e
  warn("tailscale_mesh_ip.rb: #{e.message}")
  exit 2
end
