# frozen_string_literal: true

abort "No arguments accepted" unless ARGV.empty?
require "tmpdir"

Dir.chdir(File.expand_path("../..", __dir__))
File.umask(0o077)
home = Dir.mktmpdir("backup-faults-", "/tmp")
ENV.replace("HOME" => home, "TMPDIR" => home, "RAILS_ENV" => "test", "LANG" => "en_US.UTF-8",
  "AWS_EC2_METADATA_DISABLED" => "true", "SWAY_DEPLOY_CONFIG_FILE" => File.expand_path("deploy/config/sway.test.env"))
require "rspec/core"
require "active_job"
require "active_record"
require "active_support/core_ext"
require "active_support/testing/time_helpers"
require "sqlite3"
require "sentry-ruby"
require "net/http"
require "yaml"
require "digest/md5"
require "rake"

Time.zone = "UTC"
ActiveJob::Base.logger = Logger.new(nil)
$LOAD_PATH.unshift(File.expand_path("spec"))
$LOADED_FEATURES << File.expand_path("spec/rails_helper.rb")
require "spec_helper"

require_relative "fixture_runtime"
Rails.root = Pathname.pwd
Legislation::ArtifactFloor.bills_text_floor = 0

module RehearsalSettings
  attr_reader :legislation

  def with_legislation(settings)
    previous = @legislation
    @legislation = settings
    yield
  ensure
    @legislation = previous
  end
end

module Sway
  module Settings
    extend RehearsalSettings
  end
end

module FixtureSettings
  def with_env(values)
    previous = ENV.to_h
    ENV.update(values)
    yield
  ensure
    ENV.replace(previous)
  end

  def with_app_config(group, **options)
    raise unless group == :legislation

    settings = Struct.new(*options.keys).new(*options.values)
    Sway::Settings.with_legislation(settings) { yield }
  end
end

class ApplicationRecord < ActiveRecord::Base
  self.abstract_class = true
end

require "./app/models/replication_heartbeat"

def fresh_heartbeat
  ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
  ActiveRecord::Base.connection_pool.with_connection do |connection|
    connection.create_table(:replication_heartbeats) do |t|
      t.datetime :checked_at, null: false
      t.integer :last_replica_txid
      t.integer :consecutive_stalls, :consecutive_read_failures, :consecutive_empty_listings, default: 0, null: false
      t.datetime :stalled_since
      t.string :replica_generation
      t.timestamps
      t.check_constraint "id = 1"
    end
  end
end

require "./app/lib/env_secret"
require "./lib/sway_backup_storage"
require "./app/services/database_backup_service"
require "./app/jobs/application_job"
require "./app/jobs/backup_legislation_artifacts_job"
%w[lag_decision replica_reading replication_lag_check replica_position].each { |name| require "./app/services/litestream/#{name}" }
require "./app/jobs/replication_lag_check_job"
%w[paths artifact_bucket artifact_backup_report artifact_backup_service].each { |name| require "./app/services/legislation/#{name}" }

SwayLogging.singleton_class.prepend(FixtureLogging)

selection = [
  "an upload that fails",
  "backup shrank past the floor",
  "ReplicationLagCheckJob",
  "the Sentry cron monitor",
  "idle application uses",
  "issues an UPDATE",
  "missing objects trigger",
  "denied listings alert",
  "stalled writer alert",
  "missed scheduled run"
]
passed = []
RSpec.configure do |config|
  config.include FixtureSettings
  config.before do |example|
    fresh_heartbeat
    allow(ReplicationHeartbeat).to receive(:delete_all)
    allow(File).to receive(:delete)
    allow(FileUtils).to receive(:remove_entry)
    allow(EnvSecret).to receive(:fetch!) { raise "Credential lookup refused" }
    allow(SwayBackupStorage).to receive(:client) { raise "Live client refused" }
    if example.full_description.include?("backup shrank")
      root = Pathname.new(home)
      %w[storage tmp].each { |sub| root.join(sub).mkdir }
      allow(Rails).to receive(:root).and_return(root)
    end
  end
  config.after { |example| passed << example.full_description unless example.exception || example.pending? }
end

RSpec.describe "Synthetic scheduler" do
  it "raises a missed scheduled run after one minute of grace" do
    cron = ReplicationLagCheckJob.sentry_monitor_config
    expect(cron.schedule.value).to eq("* * * * *")
    last = Time.utc(2030, 1, 1)
    deadline = last + 60 + cron.checkin_margin * 60
    alerts = []
    receiver = ->(now) { alerts << :missing if now > deadline }
    receiver.call(last + 119)
    expect(alerts).to be_empty
    receiver.call(last + 121)
    expect(alerts).to eq([:missing])
  end
end

files = %w[services/legislation/artifact_backup_service services/database_backup_service jobs/replication_lag_check_job jobs/replication_freshness]
result = RSpec::Core::Runner.run(["--options", "/dev/null", *selection.flat_map { |pattern| ["-e", pattern] },
  *files.map { |name| "spec/#{name}_spec.rb" }])
abort "STOP fixture failures" unless result.zero?
required = selection + [
  "records and logs exhaustion once",
  "two transient connection failures",
  "after the SDK exhausts",
  "sends an in-progress check-in",
  "sends an error check-in",
  "same schedule as config/recurring.yml"
]
required.each { |pattern| abort "STOP missing coverage" unless passed.any? { |name| name.include?(pattern) } }
puts "PASS upload faults", "PASS size regression", "PASS scheduled check-ins", "PASS missed run (simulated)", "PASS monitor"
