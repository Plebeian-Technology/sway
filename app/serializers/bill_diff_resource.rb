# frozen_string_literal: true

class BillDiffResource < ApplicationResource
  attributes :target,
    :generated_at,
    :sections_modified,
    :sections_referenced,
    :sections_not_found,
    :sections_failed,
    :total_additions,
    :total_deletions

  many :sections, resource: BillDiffSectionResource
end
