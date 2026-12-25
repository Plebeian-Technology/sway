# frozen_string_literal: true

require "digest"

module Legislation
  # @lat: [[baltimore-readers#Recover Baltimore bill text]]
  class BaltimoreReaders
    LOCALE = "baltimore-maryland-united_states"
    PUBLIC_RECEIPT_PREFIX = "public-v1:"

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

    def self.api_pdf_digest(pdf, public_only: false)
      provenance = pdf.sub_ext(".api.sha256")
      return unless pdf.file? && !pdf.symlink? && pdf.size <= BillPdfCache::MAX_SHARED_PDF_BYTES
      return unless provenance.file? && !provenance.symlink?

      digest = Digest::SHA256.file(pdf.to_s).hexdigest
      receipt = provenance.binread(PUBLIC_RECEIPT_PREFIX.bytesize + 65)
      digest if receipt == "#{PUBLIC_RECEIPT_PREFIX}#{digest}" || (!public_only && receipt == digest)
    rescue Errno::ENOENT, Errno::EISDIR
      nil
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
      digest = self.class.api_pdf_digest(pdf, public_only: true)
      return MupdfExtractor.new(pdf.to_s).call unless digest

      bytes = SharedBillAssets.fetch(
        kind: "text",
        key: BillTextCache.key(digest),
        ttl: 30.days.to_i,
        provider: "legistar",
        validate: ->(bytes) do
          self.class.api_pdf_digest(pdf, public_only: true) == digest && BillTextCache.shareable_text?(bytes) &&
            reader_error(bytes.dup.force_encoding(Encoding::UTF_8), number).nil?
        end,
        max_bytes: Legistar::AttachmentFetch::MAX_ATTACHMENT_BYTES
      ) do
        if self.class.api_pdf_digest(pdf, public_only: true) == digest
          text = MupdfExtractor.new(pdf.to_s).call
          text if self.class.api_pdf_digest(pdf, public_only: true) == digest
        end
      end
      return bytes.dup.force_encoding(Encoding::UTF_8) if bytes && self.class.api_pdf_digest(pdf, public_only: true) == digest

      MupdfExtractor.new(pdf.to_s).call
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
