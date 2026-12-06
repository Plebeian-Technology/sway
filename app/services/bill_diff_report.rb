# frozen_string_literal: true

# @lat: [[legislation-diff-viewer#Why diff content loads lazily from on-disk Markdown]]
class BillDiffReport
  Line = Data.define(:kind, :old_line, :new_line, :text)
  Section = Data.define(:key, :article, :title, :status, :additions, :deletions, :lines, :body)
  Summary = Data.define(
    :target,
    :generated_at,
    :sections_modified,
    :sections_referenced,
    :sections_not_found,
    :sections_failed,
    :total_additions,
    :total_deletions
  )
  Report = Data.define(
    :target,
    :generated_at,
    :sections_modified,
    :sections_referenced,
    :sections_not_found,
    :sections_failed,
    :total_additions,
    :total_deletions,
    :sections
  )

  HUNK_HEADER_PATTERN = /\A@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@/
  TARGET_HEADER_PATTERN = /\A-\s+\*\*Target:\*\*\s*(.+?)\s*\z/
  GENERATED_HEADER_PATTERN = /\A-\s+\*\*Generated:\*\*\s*(.+?)\s*\z/

  def self.call(bill, include_non_modified: false)
    return nil if bill.nil?

    markdown = read_diff_markdown(bill)
    return nil if markdown.blank?

    fallback_generated_at = bill.bill_llm_provisioning&.diff_generated_at&.iso8601
    report = parse_markdown(
      markdown,
      fallback_target: bill.parsing_target,
      fallback_generated_at: fallback_generated_at
    )
    return nil if report.nil?

    filtered_sections =
      if include_non_modified
        report.sections
      else
        report.sections.select { |sec| sec.status == "modified" }
      end

    return nil if filtered_sections.empty?

    Report.new(
      target: report.target,
      generated_at: report.generated_at,
      sections_modified: report.sections_modified,
      sections_referenced: report.sections_referenced,
      sections_not_found: report.sections_not_found,
      sections_failed: report.sections_failed,
      total_additions: report.total_additions,
      total_deletions: report.total_deletions,
      sections: filtered_sections
    )
  end

  def self.summary(bill, include_non_modified: false)
    report = call(bill, include_non_modified: include_non_modified)
    return nil if report.nil?
    return nil if !include_non_modified && report.sections_modified.zero?

    Summary.new(
      target: report.target,
      generated_at: report.generated_at,
      sections_modified: report.sections_modified,
      sections_referenced: report.sections_referenced,
      sections_not_found: report.sections_not_found,
      sections_failed: report.sections_failed,
      total_additions: report.total_additions,
      total_deletions: report.total_deletions
    )
  end

  def self.parse_markdown(markdown, fallback_target: nil, fallback_generated_at: nil)
    text = Sway::Utf8.scrub(markdown.to_s)
    return nil if text.strip.empty?

    target = fallback_target.presence
    generated_at = fallback_generated_at.presence
    current_article = ""
    raw_sections = [] #: Array[Hash[Symbol, untyped]]
    current_section = nil #: Hash[Symbol, untyped]?
    in_fence = false

    text.split("\n", -1).each do |line|
      stripped = line.rstrip

      if current_section.nil? && !in_fence
        if (m = TARGET_HEADER_PATTERN.match(stripped))
          parsed_target = m[1].to_s.strip
          target = parsed_target if parsed_target.present?
          next
        elsif (m = GENERATED_HEADER_PATTERN.match(stripped))
          parsed_date = m[1].to_s.strip
          generated_at ||= parsed_date if parsed_date.present?
          next
        end
      end

      if stripped.start_with?("```")
        in_fence = !in_fence
        current_section[:raw_lines] << line if current_section
        next
      end

      if !in_fence && stripped.start_with?("## ") && !stripped.start_with?("### ")
        current_article = stripped.sub(/\A##\s+/, "").strip
        current_section = nil
        next
      end

      if !in_fence && stripped.start_with?("### ")
        heading = stripped.sub(/\A###\s+/, "").strip
        entry = {
          article: current_article,
          heading: heading,
          raw_lines: [] #: Array[String]
        } #: Hash[Symbol, untyped]
        current_section = entry
        raw_sections << entry
        next
      end

      current_section[:raw_lines] << line if current_section
    end

    sections = raw_sections.each_with_index.map do |entry, idx|
      build_section(
        index: idx,
        article: entry[:article].to_s,
        heading: entry[:heading].to_s,
        raw_lines: entry[:raw_lines]
      )
    end

    sections_modified = sections.count { |s| s.status == "modified" }
    sections_referenced = sections.count { |s| s.status == "referenced_only" }
    sections_not_found = sections.count { |s| s.status == "section_not_found" }
    sections_failed = sections.count { |s| s.status == "operation_failed" }
    total_additions = sections.sum(&:additions)
    total_deletions = sections.sum(&:deletions)

    Report.new(
      target: target,
      generated_at: generated_at,
      sections_modified: sections_modified,
      sections_referenced: sections_referenced,
      sections_not_found: sections_not_found,
      sections_failed: sections_failed,
      total_additions: total_additions,
      total_deletions: total_deletions,
      sections: sections
    )
  end

  def self.read_diff_markdown(bill)
    segment = ::Legislation::Paths.external_id_segment(bill.external_id)
    return nil if segment.nil?

    sway_locale_segment = ::Legislation::Paths.sway_locale_segment(bill.sway_locale&.name)
    return nil if sway_locale_segment.nil?

    path = ::Legislation::Paths.diff_markdown_file(segment, sway_locale: sway_locale_segment)
    return nil unless path.exist?

    path.read
  rescue SystemCallError, IOError
    nil
  end
  private_class_method :read_diff_markdown

  def self.build_section(index:, article:, heading:, raw_lines:)
    title = heading.sub(/\ASection\s+/, "").presence || heading
    key = "#{index}-#{article}-#{title}".parameterize.presence || "section-#{index}"

    diff_block = extract_fenced_block(raw_lines, language: "diff")
    if diff_block
      lines, additions, deletions = parse_diff_lines(diff_block)
      return Section.new(
        key: key,
        article: article,
        title: title,
        status: "modified",
        additions: additions,
        deletions: deletions,
        lines: lines,
        body: nil
      )
    end

    joined = raw_lines.join("\n")
    plain_block = extract_fenced_block(raw_lines, language: nil)
    body = plain_block&.join("\n")&.strip.presence

    status =
      if joined.include?("Section not found:") || article == "Unresolved References"
        "section_not_found"
      elsif joined.include?("**Warning:**")
        "operation_failed"
      else
        "referenced_only"
      end

    Section.new(
      key: key,
      article: article,
      title: title,
      status: status,
      additions: 0,
      deletions: 0,
      lines: [],
      body: body
    )
  end
  private_class_method :build_section

  def self.extract_fenced_block(raw_lines, language:)
    inside = false
    collected = [] #: Array[String]

    raw_lines.each do |line|
      stripped = line.rstrip
      if !inside
        if language
          if stripped == "```#{language}"
            inside = true
          end
        elsif stripped == "```"
          inside = true
        end
      elsif stripped == "```"
        return collected
      else
        collected << line
      end
    end

    nil
  end
  private_class_method :extract_fenced_block

  def self.parse_diff_lines(raw_diff_lines)
    old_line = 0
    new_line = 0
    additions = 0
    deletions = 0
    parsed = [] #: Array[Line]

    raw_diff_lines.each do |raw|
      line = raw.chomp
      # @lat: [[legislation-diff-viewer#Why empty lines inside diff fences are skipped]]
      next if line.empty?

      if (m = HUNK_HEADER_PATTERN.match(line))
        old_line = m[1].to_i - 1
        new_line = m[2].to_i - 1
        next
      end

      prefix = line[0]
      content = line[1..].to_s

      case prefix
      when "+"
        new_line += 1
        additions += 1
        parsed << Line.new(kind: "add", old_line: nil, new_line: new_line, text: content)
      when "-"
        old_line += 1
        deletions += 1
        parsed << Line.new(kind: "del", old_line: old_line, new_line: nil, text: content)
      when " "
        old_line += 1
        new_line += 1
        parsed << Line.new(kind: "context", old_line: old_line, new_line: new_line, text: content)
      else
        old_line += 1
        new_line += 1
        parsed << Line.new(kind: "context", old_line: old_line, new_line: new_line, text: line)
      end
    end

    [parsed, additions, deletions]
  end
  private_class_method :parse_diff_lines
end
