# frozen_string_literal: true

module PipelineStopResponses
  private

  def respond_to_pipeline_stop_contention(path)
    message = "The database is busy. Retry stopping the pipeline in a moment."
    if mobile_api_request?
      render_error(code: "pipeline_stop_busy", message: message, status: :service_unavailable)
    else
      respond_after_write(path, status: :see_other, alert: message)
    end
  end
end
