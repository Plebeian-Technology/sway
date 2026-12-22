# frozen_string_literal: true

require "open3"

class RehearsalAlert
  SCRIPT = <<~APPLESCRIPT
    set reply to display dialog "Synthetic replica stall. Confirm receipt of this local test." buttons {"Cancel", "Received"} default button "Received" giving up after 45
    if gave up of reply then return "timeout"
    return button returned of reply
  APPLESCRIPT

  def self.call(clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }, dialog: Open3.method(:capture3))
    started = clock.call
    response, _, status = dialog.call("/usr/bin/osascript", "-e", SCRIPT)
    elapsed = clock.call - started
    raise IOError unless status.success? && response.strip == "Received" && elapsed.between?(0, 45)

    elapsed
  end
end

if $PROGRAM_NAME == __FILE__
  abort "STOP explicit local approval required" unless ARGV == ["alert"] && $stdin.tty?
  begin
    puts format("PASS Mac acknowledgment in %.2fs. External delivery untested.", RehearsalAlert.call)
  rescue IOError, SystemCallError
    abort "STOP Mac acknowledgment missing or late"
  end
end
