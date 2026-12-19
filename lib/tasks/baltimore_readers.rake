# frozen_string_literal: true

namespace :legislation do
  namespace :readers do
    desc "List Baltimore ordinances missing text and their Legistar links"
    task missing: :environment do
      dir = Rails.root.join("tmp", "baltimore-readers")
      dir.mkpath
      missing = Legislation::BaltimoreReaders.new(dir).missing
      dir.join("missing.json").write(JSON.pretty_generate(missing))
      missing.each { |number, id| puts "#{number} https://baltimore.legistar.com/Gateway.aspx?M=L&ID=#{id}" }
      puts "#{missing.size} missing readers"
    end

    desc "Import Baltimore reader PDFs from tmp/baltimore-readers"
    task import: :environment do
      results = Legislation::BaltimoreReaders.new(Rails.root.join("tmp", "baltimore-readers")).import
      results.each { |number, result| puts "#{number} #{result}" }
      puts "#{results.size} PDFs checked"
      abort "Some readers need review" unless results.values.all? { |result| ["imported", "already present"].include?(result) }
    end
  end
end
