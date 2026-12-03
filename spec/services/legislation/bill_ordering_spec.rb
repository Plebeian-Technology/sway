# frozen_string_literal: true

require "rails_helper"

RSpec.describe Legislation::BillOrdering do
  describe ".sort_metadatas_newest_first" do
    it "orders dated bills newest-first and puts undated bills last" do
      metadatas = [
        {external_id: "119-hr-9999", matter_id: 9999, introduction_date: nil},
        {external_id: "119-hr-1", matter_id: 1, introduction_date: "2025-01-03"},
        {external_id: "119-hr-8500", matter_id: 8500, introduction_date: "2026-11-30"},
        {external_id: "119-s-200", matter_id: 200, introduction_date: "2026-06-15"}
      ]

      ordered = described_class.sort_metadatas_newest_first(metadatas)

      expect(ordered.pluck(:external_id)).to eq(%w[119-hr-8500 119-s-200 119-hr-1 119-hr-9999])
    end

    it "breaks date ties by natural numeric bill segments descending" do
      metadatas = [
        {external_id: "119-hr-99", matter_id: 99, introduction_date: "2026-11-30"},
        {external_id: "119-hr-100", matter_id: 100, introduction_date: "2026-11-30"},
        {external_id: "119-hr-2", matter_id: 2, introduction_date: "2026-11-30"}
      ]

      ordered = described_class.sort_metadatas_newest_first(metadatas)

      expect(ordered.pluck(:external_id)).to eq(%w[119-hr-100 119-hr-99 119-hr-2])
    end

    it "orders Maryland HTML bills with shared session dates by highest bill number first" do
      metadatas = [
        {external_id: "HB0001", matter_id: 100_001, introduction_date: "2026-01-14"},
        {external_id: "SB0002", matter_id: 200_002, introduction_date: "2026-01-14"},
        {external_id: "HB1500", matter_id: 101_500, introduction_date: "2026-01-14"},
        {external_id: "SB1050", matter_id: 201_050, introduction_date: "2026-01-14"}
      ]

      ordered = described_class.sort_metadatas_newest_first(metadatas)

      expect(ordered.pluck(:external_id)).to eq(%w[HB1500 SB1050 SB0002 HB0001])
    end

    it "prefers matter_id descending on tied or missing dates when prefer_matter_id is true" do
      tied_dates = [
        {external_id: "O-10-25", matter_id: 1000, introduction_date: "2026-01-01"},
        {external_id: "O-2-26", matter_id: 1200, introduction_date: "2026-01-01"}
      ]
      missing_dates = [
        {external_id: "O-10-25", matter_id: 1000, introduction_date: nil},
        {external_id: "O-2-26", matter_id: 1200, introduction_date: nil}
      ]

      expect(described_class.sort_metadatas_newest_first(tied_dates, prefer_matter_id: true).pluck(:external_id))
        .to eq(%w[O-2-26 O-10-25])
      expect(described_class.sort_metadatas_newest_first(missing_dates, prefer_matter_id: true).pluck(:external_id))
        .to eq(%w[O-2-26 O-10-25])
      expect(described_class.sort_metadatas_newest_first(tied_dates, prefer_matter_id: false).pluck(:external_id))
        .to eq(%w[O-10-25 O-2-26])
    end

    it "falls back from prefer_matter_id across mixed metadata and DB Bill items so Bill matter_id -1 does not lose ties" do
      disk_metadata = {external_id: "25-0001", matter_id: 101, introduction_date: "2026-01-15"}
      db_bill = build(:bill, external_id: "26-0500", introduced_date_time_utc: Time.zone.parse("2026-01-15"))

      ordered_mixed = described_class.sort_metadatas_newest_first([disk_metadata, db_bill], prefer_matter_id: true)
      ordered_ids = ordered_mixed.map { |item| item.is_a?(Bill) ? item.external_id : item[:external_id] }
      expect(ordered_ids).to eq(%w[26-0500 25-0001])

      pure_metadatas = [
        {external_id: "O-10-25", matter_id: 1000, introduction_date: "2026-01-01"},
        {external_id: "O-2-26", matter_id: 1200, introduction_date: "2026-01-01"}
      ]
      expect(described_class.sort_metadatas_newest_first(pure_metadatas, prefer_matter_id: true).pluck(:external_id))
        .to eq(%w[O-2-26 O-10-25])
    end

    it "handles unparseable dates by placing them after valid dates" do
      metadatas = [
        {external_id: "26-0001", matter_id: 1, introduction_date: "not-a-date"},
        {external_id: "25-0001", matter_id: 2, introduction_date: "2025-02-01"}
      ]

      ordered = described_class.sort_metadatas_newest_first(metadatas)

      expect(ordered.pluck(:external_id)).to eq(%w[25-0001 26-0001])
    end
  end

  describe ".sort_legistar_matters_newest_first" do
    it "orders by MatterIntroDate desc then MatterId desc" do
      matters = [
        {"MatterId" => 101, "MatterFile" => "25-0001", "MatterIntroDate" => "2025-01-15T00:00:00"},
        {"MatterId" => 205, "MatterFile" => "26-0010", "MatterIntroDate" => "2026-10-01T00:00:00"},
        {"MatterId" => 210, "MatterFile" => "26-0011", "MatterIntroDate" => "2026-10-01T00:00:00"},
        {"MatterId" => 300, "MatterFile" => "26-0099", "MatterIntroDate" => nil}
      ]

      ordered = described_class.sort_legistar_matters_newest_first(matters)

      expect(ordered.pluck("MatterId")).to eq([210, 205, 101, 300])
    end
  end

  describe ".sort_congress_entries_newest_first" do
    it "prefers introducedDate over latestAction.actionDate and breaks ties by congress and bill number desc" do
      entries = [
        {"congress" => 119, "type" => "HR", "number" => "1", "introducedDate" => "2025-01-03",
         "latestAction" => {"actionDate" => "2026-12-01"}},
        {"congress" => 119, "type" => "HR", "number" => "99", "introducedDate" => "2026-11-30"},
        {"congress" => 119, "type" => "HR", "number" => "100", "introducedDate" => "2026-11-30"},
        {"congress" => 119, "type" => "S", "number" => "500"}
      ]

      ordered = described_class.sort_congress_entries_newest_first(entries)

      expect(ordered.map { |e| "#{e["type"]}-#{e["number"]}" }).to eq(%w[HR-100 HR-99 HR-1 S-500])
    end

    it "preserves upstream API order when introducedDate is absent despite latestAction, updateDate, or bill number" do
      entries = [
        {"congress" => 119, "type" => "S", "number" => "3500", "updateDate" => "2026-01-05"},
        {"congress" => 119, "type" => "HR", "number" => "5000", "latestAction" => {"actionDate" => "2026-11-15"}}
      ]

      ordered = described_class.sort_congress_entries_newest_first(entries)

      expect(ordered.map { |e| "#{e["type"]}-#{e["number"]}" }).to eq(%w[S-3500 HR-5000])
    end

    it "places entries with introducedDate before entries without introducedDate" do
      entries = [
        {"congress" => 119, "type" => "HR", "number" => "5000", "latestAction" => {"actionDate" => "2026-12-01"}},
        {"congress" => 119, "type" => "S", "number" => "10", "introducedDate" => "2025-02-01"}
      ]

      ordered = described_class.sort_congress_entries_newest_first(entries)

      expect(ordered.map { |e| "#{e["type"]}-#{e["number"]}" }).to eq(%w[S-10 HR-5000])
    end
  end

  describe ".sort_bills_newest_first" do
    it "orders Bill records by introduced_date_time_utc desc then numeric external_id desc" do
      locale = create(:sway_locale, :congress)
      older = create(:bill, sway_locale: locale, external_id: "119-hr-1", introduced_date_time_utc: Time.zone.parse("2025-01-03"))
      newer_low = create(:bill, sway_locale: locale, external_id: "119-hr-99", introduced_date_time_utc: Time.zone.parse("2026-11-30"))
      newer_high = create(:bill, sway_locale: locale, external_id: "119-hr-100", introduced_date_time_utc: Time.zone.parse("2026-11-30"))
      undated = build(:bill, sway_locale: locale, external_id: "119-hr-9999", introduced_date_time_utc: nil)

      ordered = described_class.sort_bills_newest_first([undated, older, newer_low, newer_high])

      expect(ordered.map(&:external_id)).to eq(%w[119-hr-100 119-hr-99 119-hr-1 119-hr-9999])
    end
  end
end
