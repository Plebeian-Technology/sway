#!/usr/bin/env ruby
# frozen_string_literal: true

require_relative "../../lib/sway/deploy/first_deploy_seed"

exit(Sway::Deploy::FirstDeploySeed.run)
