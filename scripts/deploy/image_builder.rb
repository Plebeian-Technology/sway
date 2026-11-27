#!/usr/bin/env ruby
# frozen_string_literal: true

require_relative "../../lib/sway/deploy/image_builder"

exit(Sway::Deploy::ImageBuilder.run)
