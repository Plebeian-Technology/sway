# frozen_string_literal: true

require "rails_helper"

RSpec.describe BillDiffReport do
  include_context "Setup"

  sample_markdown = <<~MD
    # Zoning Reform Act

    - **Target:** code
    - **Sections modified:** 1
    - **Sections not found:** 1
    - **Generated:** 2026-12-04

    ---

    ## Article 32 - Zoning

    ### Section 6-201 Permitted Uses

    ```diff
     Line one unchanged.

    -Maximum height is 35 feet.

    +Maximum height is 45 feet.

    +Accessory dwellings are permitted by right.
    ```

    ### Section 6-202 Definitions

    > Bill references this section but no specific amendments were detected.

    ```
    Original definitions text.
    ```

    ### Section 6-203 Parking

    > **Warning:** Some operations could not be applied to this section.
    > Showing original law text only.

    ```
    Existing parking requirement.
    ```

    ## Unresolved References

    ### Section 9-999

    > **Section not found:** This section was referenced in the bill but could not be matched to a section in the law corpus.
  MD

  describe ".parse_markdown" do
    it "parses modified, referenced, failed, and not-found sections with accurate line numbers" do
      report = described_class.parse_markdown(sample_markdown)

      expect(report).not_to be_nil
      expect(report.target).to eq("code")
      expect(report.generated_at).to eq("2026-12-04")
      expect(report.sections_modified).to eq(1)
      expect(report.sections_referenced).to eq(1)
      expect(report.sections_failed).to eq(1)
      expect(report.sections_not_found).to eq(1)
      expect(report.total_additions).to eq(2)
      expect(report.total_deletions).to eq(1)

      modified = report.sections.find { |s| s.status == "modified" }
      expect(modified.article).to eq("Article 32 - Zoning")
      expect(modified.title).to eq("6-201 Permitted Uses")
      expect(modified.additions).to eq(2)
      expect(modified.deletions).to eq(1)
      expect(modified.lines.map { |l| [l.kind, l.old_line, l.new_line, l.text] }).to eq([
        ["context", 1, 1, "Line one unchanged."],
        ["del", 2, nil, "Maximum height is 35 feet."],
        ["add", nil, 2, "Maximum height is 45 feet."],
        ["add", nil, 3, "Accessory dwellings are permitted by right."]
      ])

      referenced = report.sections.find { |s| s.status == "referenced_only" }
      expect(referenced.body).to eq("Original definitions text.")

      failed = report.sections.find { |s| s.status == "operation_failed" }
      expect(failed.body).to eq("Existing parking requirement.")

      not_found = report.sections.find { |s| s.status == "section_not_found" }
      expect(not_found.title).to eq("9-999")
      expect(not_found.body).to be_nil
    end
  end

  describe ".call and .summary" do
    around do |example|
      Dir.mktmpdir do |tmp|
        with_app_config(:legislation, legislation_diffs_root: tmp) { example.run }
      end
    end

    it "filters to modified sections for readers and includes all sections for admins" do
      sway_locale, _user = setup
      bill = create(:bill, sway_locale:, external_id: "26-0101")
      path = Legislation::Paths.diff_markdown_file(bill.external_id, sway_locale: sway_locale.name)
      path.dirname.mkpath
      path.write(sample_markdown)

      reader_report = described_class.call(bill)
      expect(reader_report.sections.map(&:status)).to eq(["modified"])

      admin_report = described_class.call(bill, include_non_modified: true)
      expect(admin_report.sections.map(&:status)).to eq(%w[modified referenced_only operation_failed section_not_found])

      reader_summary = described_class.summary(bill)
      expect(reader_summary.sections_modified).to eq(1)
      expect(reader_summary.total_additions).to eq(2)
      expect(reader_summary.total_deletions).to eq(1)
    end

    it "returns nil for readers when a diff file has no modified sections, but returns summary for admins" do
      sway_locale, _user = setup
      bill = create(:bill, sway_locale:, external_id: "26-0102")
      path = Legislation::Paths.diff_markdown_file(bill.external_id, sway_locale: sway_locale.name)
      path.dirname.mkpath
      path.write(<<~MD)
        # Resolution

        - **Target:** code
        - **Sections modified:** 0
        - **Sections not found:** 1
        - **Generated:** 2026-12-04

        ---

        ## Unresolved References

        ### Section 1-1

        > **Section not found:** This section was referenced in the bill but could not be matched to a section in the law corpus.
      MD

      expect(described_class.call(bill)).to be_nil
      expect(described_class.summary(bill)).to be_nil

      admin_summary = described_class.summary(bill, include_non_modified: true)
      expect(admin_summary).not_to be_nil
      expect(admin_summary.sections_modified).to eq(0)
      expect(admin_summary.sections_not_found).to eq(1)
    end

    it "returns nil for header-only diff files with zero sections even when include_non_modified is true" do
      sway_locale, _user = setup
      bill = create(:bill, sway_locale:, external_id: "26-0104")
      path = Legislation::Paths.diff_markdown_file(bill.external_id, sway_locale: sway_locale.name)
      path.dirname.mkpath
      path.write(<<~MD)
        # Empty Diff

        - **Target:** code
        - **Sections modified:** 0
        - **Generated:** 2026-12-04
      MD

      expect(described_class.call(bill)).to be_nil
      expect(described_class.summary(bill)).to be_nil
      expect(described_class.call(bill, include_non_modified: true)).to be_nil
      expect(described_class.summary(bill, include_non_modified: true)).to be_nil
    end

    it "returns nil when no diff file exists on disk" do
      sway_locale, _user = setup
      bill = create(:bill, sway_locale:, external_id: "26-0103")

      expect(described_class.call(bill)).to be_nil
      expect(described_class.summary(bill, include_non_modified: true)).to be_nil
    end
  end
end
