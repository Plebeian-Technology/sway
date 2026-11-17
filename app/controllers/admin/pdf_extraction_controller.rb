# frozen_string_literal: true

# @lat: [[admin-hub-and-tabs#Why /admin exists]]
# @lat: [[identity-and-access#The admin gate is a lint rule]]
# @lat: [[pdf-extraction-mutool-ocr-fallback#Admin PDF extraction page]]
module Admin
  class PdfExtractionController < ApplicationController
    before_action :verify_is_sway_admin

    def index
      time_range = params[:time_range].presence || "30d"
      extractor = params[:extractor].presence

      metrics = PdfExtractionMetricsService.new(
        time_range: time_range,
        extractor: extractor
      ).call

      serialized_metrics = PdfExtractionMetricsResource.new(metrics).serializable_hash

      respond_to do |format|
        format.html do
          render_inertia_or_json(
            page: Pages::ADMIN_PDF_EXTRACTION,
            props: {pdf_extraction: serialized_metrics}
          )
        end
        format.json do
          render json: serialized_metrics, status: :ok
        end
      end
    end
  end
end
