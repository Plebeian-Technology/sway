# frozen_string_literal: true

module Legislation
  # @lat: [[legislation-fetch-time-budgets#Verified reuse of bill PDFs#Sharing extracted bill text]]
  module BillTextCache
    MAX_AGE = 365.days
    MAX_BYTES = 16 * 1024 * 1024

    def self.extract(pdf_path, force: false)
      identity = BillPdfCache.public_pdf_identity(pdf_path) if SharedBillAssets.enabled?
      return MupdfExtractor.new(pdf_path.to_s).call unless identity

      provider, digest = identity
      extracted = nil #: String?
      cached = SharedBillAssets.fetch(
        kind: "text", key: key(digest), ttl: MAX_AGE.to_i,
        provider: provider, max_bytes: MAX_BYTES, force: force, validate: ->(bytes) { shareable_text?(bytes) }
      ) do
        extracted = MupdfExtractor.new(pdf_path.to_s).call
        extracted if BillPdfCache.public_pdf_identity(pdf_path) == identity
      end

      return extracted if extracted
      return cached.force_encoding(Encoding::UTF_8) if cached && BillPdfCache.public_pdf_identity(pdf_path) == identity

      MupdfExtractor.new(pdf_path.to_s).call
    end

    def self.key(digest)
      "mupdf/#{MupdfExtractor::TEXT_CACHE_VERSION}/#{digest}"
    end

    def self.shareable_text?(bytes)
      text = bytes.dup.force_encoding(Encoding::UTF_8)
      text.valid_encoding? && text.present? && !text.include?("\0") && !text.include?(MupdfExtractor::OCR_PAGE_TRUNCATION_NOTICE)
    end
  end
end
