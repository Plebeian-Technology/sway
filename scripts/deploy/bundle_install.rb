#!/usr/bin/env ruby
# frozen_string_literal: true

require_relative "../../lib/sway/deploy/bundle_install"

exit(Sway::Deploy::BundleInstall.run)
