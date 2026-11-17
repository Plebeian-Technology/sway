# frozen_string_literal: true

# @lat: [[pdf-extraction-mutool-ocr-fallback#Admin PDF extraction page]]
class PdfExtractionMetricsResource < ApplicationResource
  attributes :time_range,
    :time_ranges,
    :extractor,
    :groups,
    :slowest
end
