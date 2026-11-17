# frozen_string_literal: true

# @lat: [[pdf-extraction-mutool-ocr-fallback#Summarising extraction measurements]]
class PdfExtractionMetricsService
  TIME_RANGES = [
    {id: "24h", label: "Last 24 Hours"},
    {id: "7d", label: "Last 7 Days"},
    {id: "30d", label: "Last 30 Days"},
    {id: "all", label: "All Time"}
  ].freeze

  SLOWEST_LIMIT = 20

  Result = Struct.new(
    :time_range,
    :time_ranges,
    :extractor,
    :groups,
    :slowest
  )

  def initialize(time_range: "30d", extractor: nil)
    matched_range = TIME_RANGES.find { |range| range[:id] == time_range }
    @time_range = matched_range ? matched_range.fetch(:id) : "30d"
    @extractor = PdfExtractionMeasurement::EXTRACTORS.find { |name| name == extractor }
  end

  def call
    scope = base_scope

    Result.new(
      time_range: @time_range,
      time_ranges: TIME_RANGES,
      extractor: @extractor,
      groups: build_groups(scope),
      slowest: fetch_slowest(scope)
    )
  end

  private

  def base_scope
    scope = apply_time_filter(PdfExtractionMeasurement.all)
    @extractor ? scope.where(extractor: @extractor) : scope
  end

  def apply_time_filter(scope)
    case @time_range
    when "24h"
      scope.where(created_at: 24.hours.ago..)
    when "7d"
      scope.where(created_at: 7.days.ago..)
    when "30d"
      scope.where(created_at: 30.days.ago..)
    when "all"
      scope
    else
      scope.where(created_at: 30.days.ago..)
    end
  end

  def build_groups(scope)
    rows = scope.select(
      :extractor,
      :mode,
      :outcome,
      :truncated,
      :text_chars,
      :wall_ms,
      :page_count,
      :ocr_page_count,
      :ocr_ms,
      :render_ms,
      :peak_rss_kb,
      :cpu_ms
    ).to_a

    rows
      .group_by { |row| [row.extractor, row.mode || "unknown"] }
      .sort_by { |key, _group_rows| key }
      .map { |key, group_rows| summarize_group(key[0], key[1], group_rows) }
  end

  def summarize_group(extractor, mode, rows)
    wall_values = rows.map(&:wall_ms).sort
    ocr_rates = ocr_seconds_per_page(rows)
    render_rates = render_seconds_per_page(rows)
    page_counts = rows.filter_map(&:page_count)
    peak_rss_values = rows.filter_map(&:peak_rss_kb)
    cpu_values = rows.filter_map(&:cpu_ms)

    {
      extractor: extractor,
      mode: mode,
      count: rows.size,
      failed_count: rows.count { |row| row.outcome == "failed" },
      timed_out_count: rows.count { |row| row.outcome == "timed_out" },
      truncated_count: rows.count(&:truncated),
      empty_text_count: rows.count { |row| row.outcome == "succeeded" && row.text_chars == 0 },
      wall_ms_p50: nearest_rank(wall_values, 0.5),
      wall_ms_p95: nearest_rank(wall_values, 0.95),
      wall_ms_max: wall_values.last,
      pages_total: page_counts.sum,
      ocr_pages_total: rows.filter_map(&:ocr_page_count).sum,
      page_count_max: page_counts.max,
      over_cap_count: page_counts.count { |pages| pages > MupdfExtractor::MAX_OCR_PAGES },
      seconds_per_ocr_page_p50: rounded_percentile(ocr_rates, 0.5),
      seconds_per_ocr_page_p95: rounded_percentile(ocr_rates, 0.95),
      seconds_per_render_page_p50: rounded_percentile(render_rates, 0.5),
      peak_rss_kb_max: peak_rss_values.max,
      cpu_ms_total: cpu_values.empty? ? nil : cpu_values.sum
    }
  end

  def ocr_seconds_per_page(rows)
    per_page_rates(rows) { |row| [row.ocr_ms, row.ocr_page_count] }
  end

  def render_seconds_per_page(rows)
    per_page_rates(rows) { |row| [row.render_ms, row.page_count] }
  end

  def per_page_rates(rows)
    rows.filter_map do |row|
      next unless row.outcome == "succeeded"

      numerator_ms, pages = yield(row)
      next unless numerator_ms&.positive? && pages&.positive?

      numerator_ms / (pages * 1000.0)
    end.sort
  end

  def rounded_percentile(sorted_values, quantile)
    nearest_rank(sorted_values, quantile)&.round(2)&.to_f
  end

  def nearest_rank(sorted_values, quantile)
    return nil if sorted_values.empty?

    idx = [(sorted_values.size * quantile).ceil - 1, 0].max
    sorted_values[idx]
  end

  def fetch_slowest(scope)
    scope
      .order(wall_ms: :desc, id: :desc)
      .limit(SLOWEST_LIMIT)
      .select(
        :id,
        :extractor,
        :pdf_path,
        :mode,
        :outcome,
        :wall_ms,
        :page_count,
        :ocr_page_count,
        :peak_rss_kb,
        :truncated,
        :created_at
      )
      .map do |row|
        {
          id: row.id,
          extractor: row.extractor,
          pdf_path: row.pdf_path,
          mode: row.mode,
          outcome: row.outcome,
          wall_ms: row.wall_ms,
          page_count: row.page_count,
          ocr_page_count: row.ocr_page_count,
          peak_rss_kb: row.peak_rss_kb,
          truncated: row.truncated,
          created_at: row.created_at
        }
      end
  end
end
