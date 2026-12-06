# frozen_string_literal: true

class BillDiffLineResource < ApplicationResource
  attributes :kind, :old_line, :new_line, :text
end
