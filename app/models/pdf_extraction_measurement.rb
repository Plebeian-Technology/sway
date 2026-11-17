# frozen_string_literal: true

require "net/http"

# @lat: [[pdf-extraction-mutool-ocr-fallback#Where extraction measurements are stored]]
# == Schema Information
#
# Table name: pdf_extraction_measurements
# Database name: primary
#
#  id                  :integer          not null, primary key
#  cpu_ms              :integer
#  error               :string(300)
#  extractor           :string           not null
#  mode                :string
#  native_ms           :integer
#  ocr_ms              :integer
#  ocr_page_count      :integer
#  outcome             :string           not null
#  page_count          :integer
#  pdf_path            :string           not null
#  peak_rss_kb         :integer
#  render_ms           :integer
#  service_duration_ms :integer
#  service_wait_ms     :integer
#  text_chars          :integer
#  truncated           :boolean          default(FALSE), not null
#  wall_ms             :integer          not null
#  created_at          :datetime         not null
#
# Indexes
#
#  index_pdf_extraction_measurements_on_created_at                (created_at)
#  index_pdf_extraction_measurements_on_extractor_and_created_at  (extractor,created_at)
#
class PdfExtractionMeasurement < ApplicationRecord
  EXTRACTORS = %w[MupdfExtractor TestimonyTextExtractor TestimonyOcrProbe].freeze
  OUTCOMES = %w[succeeded failed timed_out].freeze
  MODES = %w[native mutool_ocr tesseract].freeze
  MAX_ERROR_CHARS = 300

  SERVICE_STATS_COLUMN_MAP = {
    "mode" => :mode,
    "wait_ms" => :service_wait_ms,
    "duration_ms" => :service_duration_ms,
    "native_ms" => :native_ms,
    "render_ms" => :render_ms,
    "ocr_ms" => :ocr_ms,
    "page_count" => :page_count,
    "ocr_page_count" => :ocr_page_count,
    "cpu_ms" => :cpu_ms,
    "peak_rss_kb" => :peak_rss_kb
  }.freeze

  validates :extractor, presence: true, inclusion: {in: EXTRACTORS}
  validates :pdf_path, presence: true
  validates :outcome, presence: true, inclusion: {in: OUTCOMES}
  validates :mode, inclusion: {in: MODES}, allow_nil: true
  validates :wall_ms, presence: true, numericality: {only_integer: true, greater_than_or_equal_to: 0}
  validates :truncated, inclusion: {in: [true, false]}
  validates :error, length: {maximum: MAX_ERROR_CHARS}, allow_nil: true

  def self.relative_pdf_path(path)
    raw = path.to_s
    return "" if raw.empty?

    root = Pathname.new(File.expand_path(Legislation::Paths.root.to_s))
    target = Pathname.new(File.expand_path(raw))
    relative = target.relative_path_from(root).to_s
    return File.basename(raw) if relative == "." || relative == ".." || relative.start_with?("../")

    relative
  end

  def self.record(**attributes)
    attrs = attributes.dup
    attrs[:pdf_path] = relative_pdf_path(attrs[:pdf_path]) if attrs.key?(:pdf_path)
    if attrs.key?(:error) && !attrs[:error].nil?
      attrs[:error] = attrs[:error].to_s[0, MAX_ERROR_CHARS]
    end
    create!(attrs)
  rescue => e
    SwayLogging.warn("pdf_extraction_measurement.record_failed", error_class: e.class.name)
    nil
  end

  def self.attributes_from_service_stats(stats)
    return {} unless stats.is_a?(Hash)

    mapped = {} #: Hash[Symbol, untyped]
    stats.each do |key, value|
      column = SERVICE_STATS_COLUMN_MAP[key.to_s]
      next unless column

      mapped[column] = (column == :page_count && value == 0) ? nil : value
    end
    mapped
  end

  def self.outcome_for(error:, stats: nil)
    return "succeeded" if error.nil?
    return "timed_out" if stats_timed_out?(stats)

    cause = error.respond_to?(:cause) ? error.cause : nil
    return "timed_out" if timeout_error?(error) || timeout_error?(cause)

    "failed"
  end

  def self.stats_timed_out?(stats)
    return false unless stats.is_a?(Hash)

    stats["timed_out"] == true || stats[:timed_out] == true
  end
  private_class_method :stats_timed_out?

  def self.timeout_error?(error)
    error.is_a?(Net::ReadTimeout) || error.is_a?(Sway::Subprocess::TimedOut)
  end
  private_class_method :timeout_error?
end
