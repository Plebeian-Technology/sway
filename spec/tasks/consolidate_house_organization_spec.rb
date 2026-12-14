# frozen_string_literal: true

require "rails_helper"
require "rake"

RSpec.describe "sway:organizations:consolidate_house" do
  # @type self: ConsolidateHouseOrganizationSpecContext
  let(:task) { Rake::Task["sway:organizations:consolidate_house"] }
  let(:canonical) { create(:organization) }
  let(:source) { create(:organization) }

  before(:all) do
    Rails.application.load_tasks unless Rake::Task.task_defined?("sway:organizations:consolidate_house")
  end

  before { task.reenable }

  it "previews by default and writes only with explicit apply" do
    expect { task.invoke(canonical.id.to_s, source.id.to_s) }.to output(/membership_count/).to_stdout
    expect(source.reload).to be_persisted
    task.reenable
    expect { task.invoke(canonical.id.to_s, source.id.to_s, "apply") }.to output(/applied/).to_stdout
    expect(OrganizationMerge.resolve(source.id)).to eq(canonical.id)
  end

  it "rejects a mistyped mode or incomplete ID" do
    expect { task.invoke("1", "2", "applyy") }.to raise_error(ArgumentError)
    task.reenable
    expect { task.invoke("1", "2:") }.to raise_error(ArgumentError)
  end
end
