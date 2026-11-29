# frozen_string_literal: true

# @lat: [[rails-pulse-spike]]
RailsPulse.configure do |config|
  # @lat: [[rails-pulse-spike#Off by default]]
  config.enabled = !Rails.env.test? && Sway::Settings.ops.rails_pulse_enabled

  # @lat: [[rails-pulse-spike#No dashboard served from the app]]
  config.mount_dashboard = false
  config.api_token = EnvSecret.read("RAILS_PULSE_API_TOKEN")

  # @lat: [[rails-pulse-spike#Separate SQLite database]]
  if Rails.application.config.database_configuration.dig(Rails.env, "rails_pulse").present?
    config.connects_to = {database: {writing: :rails_pulse, reading: :rails_pulse}}
  end

  config.track_jobs = true

  # @lat: [[rails-pulse-spike#What Rails Pulse does not capture or retain]]
  config.track_exceptions = false
  config.capture_actual_sql = false
  config.capture_job_arguments = false
  config.capture_exception_params = false
  config.exception_message_filter = ->(_message, _exception) { "[filtered]" }

  # @lat: [[rails-pulse-spike#Bounded retention for the spike]]
  config.full_retention_period = 7.days
  config.async = true
end
