#!/usr/bin/env ruby
# frozen_string_literal: true

require_relative "../../lib/sway/deploy/release_state_notes"

exit(Sway::Deploy::ReleaseStateNotes.run)
