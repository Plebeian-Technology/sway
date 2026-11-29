# frozen_string_literal: true

namespace :sway do
  # @lat: [[hearing-fetch-pipeline#Standing constraint: never use MupdfExtractor for testimony]]
  desc "Probe host OCR cost on testimony PDFs that failed with no text layer"
  task testimony_ocr_probe: :environment do
    limit = Sway::TestimonyOcrProbe.parse_limit(ENV.fetch("LIMIT", nil))
    retry_failed = ENV.fetch("RETRY_FAILED", nil) == "1"
    Sway::TestimonyOcrProbe.new(limit: limit, retry_failed: retry_failed).call
  rescue Sway::TestimonyOcrProbe::ConfigurationError => e
    abort(e.message)
  end
end
