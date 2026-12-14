# frozen_string_literal: true

namespace :sway do
  namespace :organizations do
    desc "Preview a reviewed house consolidation by canonical ID and colon-separated source IDs. Pass apply to write."
    task :consolidate_house, [:canonical_id, :source_ids, :mode] => :environment do |_task, args|
      unless args.extras.empty? && [nil, "preview", "apply"].include?(args[:mode])
        raise ArgumentError, "Expected canonical ID, colon-separated source IDs and optional preview or apply"
      end

      service = HouseOrganizationConsolidation.new(
        canonical_id: Integer(args[:canonical_id].to_s, 10),
        source_ids: args[:source_ids].to_s.split(":", -1).map { |id| Integer(id, 10) }
      )
      if args[:mode] == "apply"
        service.apply!
        puts "House consolidation applied"
      end
      puts JSON.pretty_generate(service.inventory)
    end
  end
end
