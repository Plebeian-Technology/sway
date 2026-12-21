# frozen_string_literal: true

require_relative "alert"

[[45, "Received", true], [46, "Received", false], [1, "timeout", false], [1, "Cancel", false]].each do |elapsed, answer, expected|
  times = [0, elapsed]
  result = begin
    RehearsalAlert.call(clock: -> { times.shift }, dialog: ->(*) { [answer, "", Struct.new(:success?).new(true)] }) == elapsed
  rescue IOError
    false
  end
  raise "Alert fixture mismatch" unless result == expected
end
puts "PASS simulated local receipt, timeout, delay and cancellation"
