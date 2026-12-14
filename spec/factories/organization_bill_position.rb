FactoryBot.define do
  factory :organization_bill_position do
    organization { association(:organization, sway_locale: bill.sway_locale) }
    bill do
      # @type self: OrganizationBillPositionFactoryContext
      locale = instance.organization&.sway_locale
      locale ? association(:bill, sway_locale: locale) : association(:bill)
    end
    support { "support" }
    summary { "This is a summary of the organization's position on the bill." }
    active { true }
  end
end
