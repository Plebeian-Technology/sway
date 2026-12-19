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

    desc "Fetch a batch of missing reader PDFs through the Legistar API"
    task fetch: :environment do
      abort "Legistar is disabled" unless Sway::Settings.legislation.legistar_enabled

      dir = Rails.root.join("tmp", "baltimore-readers")
      dir.mkpath
      missing = Legislation::BaltimoreReaders.new(dir).missing
      pending = missing.reject { |number, _| dir.join("#{number}.pdf").exist? }
      browser = Legislation::BaltimoreReaderApi.new(dir).fetch(pending)
      Legislation::AtomicWrite.write(dir.join("browser.json")) { |path| path.write(JSON.generate(browser)) }
      count = [pending.size, Legislation::BaltimoreReaderApi::BATCH_LIMIT].min
      puts "#{count - browser.size} API downloads, #{browser.size} browser lookups, #{pending.size - count} left for later"
    rescue Legistar::Client::HttpError => e
      abort "Legistar HTTP #{e.status}. Stopping both sources. Check provider access before retrying."
    rescue Legislation::ProviderGate::Deferred => e
      abort e.message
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
