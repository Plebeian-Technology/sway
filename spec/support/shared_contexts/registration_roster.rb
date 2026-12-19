# frozen_string_literal: true

# @lat: [[representative-resolution#Checking that seeded locales can register]]
RSpec.shared_context "with the registration roster" do
  before do
    allow(SeedLegislator).to receive(:read_legislators).and_wrap_original do |reader, locale|
      rows = reader.call(locale)
      if locale.congress?
        rows.select { |row| %w[US Maryland Ohio Virginia].include?(row.fetch("state")) }
      elsif locale.name == "maryland-maryland-united_states"
        rows.select do |row|
          role = row.fetch("current_role")
          role.fetch("org_classification") == "executive" || %w[30 30A 42 42A].include?(role.fetch("district"))
        end
      else
        rows
      end
    end
  end
end
