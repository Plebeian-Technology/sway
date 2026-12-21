# frozen_string_literal: true

# @lat: [[proton-snapshot-export#Twice-daily snapshot staging]]
class ProtonSnapshotJob < ApplicationJob
  queue_as :background

  CONFIG = Pathname("/run/sway/proton")
  STAGE = Pathname("/sway/proton-stage")

  def perform
    status = CONFIG.join("status.json")
    return :disabled unless status.file?

    settings = JSON.parse(status.read)
    return :disabled unless settings.is_a?(Hash) && %w[enabled manual_expiry_acknowledged outside_sync].all? { |key| settings[key] == true }

    queued = enqueued_at
    raise ProtonSnapshotExport::Blocked unless queued

    interval = ProtonSnapshotExport::INTERVAL
    slot = Time.at(queued.to_i.div(interval) * interval).utc
    ProtonSnapshotExport.new(
      stage: STAGE, recipient: CONFIG.join("recipient.pem"),
      remote_stage: true, expiry_verified: true
    ).call(source: source_path, scheduled_at: slot)
  end

  private

  def source_path
    Rails.root.join("storage", "#{Rails.env}.sqlite3")
  end
end
