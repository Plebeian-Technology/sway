# frozen_string_literal: true

require "digest"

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
      return "invalid PDF" unless pdf.size <= Legistar::AttachmentFetch::MAX_ATTACHMENT_BYTES && pdf.binread(5) == "%PDF-"

      text = extract_reader_text(number, pdf)
      error = reader_error(text, number)
      return error if error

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

    def extract_reader_text(number, pdf)
      digest = api_pdf_digest(pdf)
      return MupdfExtractor.new(pdf.to_s).call unless digest

      SharedBillAssets.fetch(
        kind: "text",
        key: "baltimore/#{number}/#{digest}",
        ttl: 30.days.to_i,
        provider: "legistar",
        validate: ->(bytes) { reader_error(bytes.dup.force_encoding(Encoding::UTF_8), number).nil? },
        max_bytes: Legistar::AttachmentFetch::MAX_ATTACHMENT_BYTES
      ) { MupdfExtractor.new(pdf.to_s).call }.to_s.dup.force_encoding(Encoding::UTF_8)
    end

    def api_pdf_digest(pdf)
      provenance = pdf.sub_ext(".api.sha256")
      return unless provenance.file? && !provenance.symlink?

      digest = Digest::SHA256.file(pdf.to_s).hexdigest
      digest if provenance.binread(65) == digest
    rescue Errno::ENOENT
      nil
    end

    def reader_error(text, number)
      return "invalid text encoding" unless text.valid_encoding?

      header = text.first(1500).partition("\f").first.squish
      return "unrecognized reader" unless header.match?(/CITY OF BALTIMORE COUNCIL BILL #{Regexp.escape(number)}\s+\((First|Second|Third) Reader\)/i)
      return "incomplete reader" unless text.match?(/BE\s+IT\s+(?:FURTHER\s+)?ORDAINED/i) && !text.include?(MupdfExtractor::OCR_PAGE_TRUNCATION_NOTICE)

      nil
    end
  end
end
