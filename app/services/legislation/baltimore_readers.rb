# frozen_string_literal: true

module Legislation
  # @lat: [[baltimore-readers#Recover Baltimore bill text]]
  class BaltimoreReaders
    LOCALE = "baltimore-maryland-united_states"

    def initialize(directory)
      @directory = directory
    end

    def missing
      result = {} #: Hash[String, Integer]
      candidates.each do |bill|
        number = bill.external_id.to_s
        dir = Paths.bill_artifact_dir(number, sway_locale: LOCALE)
        data = Paths.read_bill_metadata(dir)
        next unless data && data[:external_id] == number

        id = data[:matter_id]
        result[number] = id if id.is_a?(Integer) && id.between?(1, Legistar::Client::ID_MAX)
      end
      result
    end

    def import
      results = {} #: Hash[String, String]
      candidates.each do |bill|
        number = bill.external_id.to_s
        pdf = @directory.join("#{number}.pdf")
        next unless pdf.file? && !pdf.symlink?

        results[number] = import_reader(bill, number, pdf)
      end
      results
    end

    private

    def candidates
      locale = SwayLocale.resolve_by_computed_name(LOCALE) || raise("Baltimore locale missing")
      Bill.where(sway_locale_id: locale.id, extracted_text: [nil, ""]).order(:external_id).to_a.select do |bill|
        number = bill.external_id.to_s
        number.match?(/\A\d{2}-\d{4}\z/) && !Paths.preferred_bill_pdf(number, sway_locale: LOCALE) &&
          !Paths.bill_text_file(number, sway_locale: LOCALE).exist?
      end
    end

    def import_reader(bill, number, pdf)
      return "invalid PDF" unless pdf.size <= 32.megabytes && pdf.binread(5) == "%PDF-"

      text = MupdfExtractor.new(pdf.to_s).call
      header = text.first(1500).partition("\f").first.squish
      return "unrecognized reader" unless header.match?(/CITY OF BALTIMORE COUNCIL BILL #{Regexp.escape(number)}\s+\((First|Second|Third) Reader\)/i)
      return "incomplete reader" unless text.match?(/BE\s+IT\s+(?:FURTHER\s+)?ORDAINED/i) && !text.include?(MupdfExtractor::OCR_PAGE_TRUNCATION_NOTICE)

      path = Paths.bill_text_file(number, sway_locale: LOCALE)
      bill.with_lock do
        return "already present" if bill.extracted_text.present? || path.exist? || Paths.preferred_bill_pdf(number, sway_locale: LOCALE)

        bill.update!(extracted_text: text)
        ArtifactWriter.write(path, text, stage: "extract_text")
      end
      "imported"
    rescue MupdfExtractor::ExtractionFailed, BillProcessingError => e
      "failed (#{e.class})"
    end
  end
end
