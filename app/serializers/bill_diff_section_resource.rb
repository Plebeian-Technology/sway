# frozen_string_literal: true

class BillDiffSectionResource < ApplicationResource
  attributes :key, :article, :title, :status, :additions, :deletions, :body

  many :lines, resource: BillDiffLineResource
end
