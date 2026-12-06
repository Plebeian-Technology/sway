# frozen_string_literal: true

class BillDiffSummaryResource < ApplicationResource
  attributes :target,
    :generated_at,
    :sections_modified,
    :sections_referenced,
    :sections_not_found,
    :sections_failed,
    :total_additions,
    :total_deletions
end
