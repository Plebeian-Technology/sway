# frozen_string_literal: true

module PipelineStopResponses
  private

  def handle_pipeline_stop_contention
    yield
  rescue ActiveRecord::StatementTimeout => e
    raise unless e.cause.is_a?(SQLite3::BusyException)

    message = "The database is busy. Retry stopping the pipeline in a moment."
    if mobile_api_request?
      render_error(code: "pipeline_stop_busy", message: message, status: :service_unavailable)
    else
      respond_after_write(@pipeline_stop_back_path || pipeline_runs_path, status: :see_other, alert: message)
    end
  end
end
