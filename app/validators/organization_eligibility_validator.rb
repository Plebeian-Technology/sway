# frozen_string_literal: true

# @lat: [[domain-entities#Organizations and campaigns]]
class OrganizationEligibilityValidator < ActiveModel::EachValidator
  def validate_each(record, attribute, organization)
    bill = record.bill
    return if bill.nil? || organization.eligible_for_locale?(bill.sway_locale_id)

    record.errors.add(attribute, "must be global or belong to the bill's locale")
  end
end
