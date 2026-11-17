# frozen_string_literal: true

require "rails_helper"
require "erb"
require "yaml"

RSpec.describe "Rails Pulse configuration" do
  let(:initializer_path) { Rails.root.join("config", "initializers", "rails_pulse.rb") }

  def database_config_with_env(env_overrides = {})
    with_env(env_overrides) do
      YAML.safe_load(
        ERB.new(Rails.root.join("config", "database.yml").read).result,
        aliases: true
      )
    end
  end

  def reload_rails_pulse_initializer
    original_configuration = RailsPulse.configuration
    RailsPulse.configuration = RailsPulse::Configuration.new
    load initializer_path
    RailsPulse.configuration
  ensure
    RailsPulse.configuration = original_configuration if defined?(original_configuration)
  end

  describe "collection settings" do
    it "is disabled in test and leaves dashboard and sensitive-data capture off" do
      config = RailsPulse.configuration

      expect(config.enabled).to be(false)
      expect(config.mount_dashboard).to be(false)
      expect(config.track_exceptions).to be(false)
      expect(config.capture_actual_sql).to be(false)
      expect(config.capture_job_arguments).to be(false)
      expect(config.capture_exception_params).to be(false)
      expect(config.track_jobs).to be(true)
      expect(config.async).to be(true)
      expect(config.full_retention_period).to eq(7.days)
      expect(config.connects_to).to be_nil
    end

    it "stays disabled in test even when rails_pulse_enabled is true" do
      ops_double = instance_double(Sway::Settings::Ops, rails_pulse_enabled: true)
      allow(Sway::Settings).to receive(:ops).and_return(ops_double)

      reloaded = reload_rails_pulse_initializer
      expect(reloaded.enabled).to be(false)
    end

    it "follows rails_pulse_enabled outside the test environment" do
      allow(Rails.env).to receive(:test?).and_return(false)

      allow(Sway::Settings).to receive(:ops).and_return(
        instance_double(Sway::Settings::Ops, rails_pulse_enabled: false)
      )
      expect(reload_rails_pulse_initializer.enabled).to be(false)

      allow(Sway::Settings).to receive(:ops).and_return(
        instance_double(Sway::Settings::Ops, rails_pulse_enabled: true)
      )
      expect(reload_rails_pulse_initializer.enabled).to be(true)
    end

    it "sets connects_to only when the current environment has a rails_pulse database entry" do
      allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new("development"))

      reloaded = reload_rails_pulse_initializer
      expect(reloaded.connects_to).to eq(database: {writing: :rails_pulse, reading: :rails_pulse})
    end

    it "reads api_token through EnvSecret so whitespace is stripped and blank reads as nil" do
      with_env("RAILS_PULSE_API_TOKEN" => "tok_secret_123\n") do
        expect(reload_rails_pulse_initializer.api_token).to eq("tok_secret_123")
      end

      with_env("RAILS_PULSE_API_TOKEN" => "  \n") do
        expect(reload_rails_pulse_initializer.api_token).to be_nil
      end

      with_env("RAILS_PULSE_API_TOKEN" => nil) do
        expect(reload_rails_pulse_initializer.api_token).to be_nil
      end
    end
  end

  describe "exception_message_filter" do
    it "replaces exception messages with a fixed filtered string" do
      filter = RailsPulse.configuration.exception_message_filter

      expect(filter).to respond_to(:call)
      expect(filter.call("lives at 123 Main St", RuntimeError.new("lives at 123 Main St"))).to eq("[filtered]")
      expect(RailsPulse::ExceptionMessageSanitizer.call("lives at 123 Main St")).to eq("[filtered]")
    end
  end

  describe "config/database.yml" do
    it "declares a separate rails_pulse SQLite database for development and production, and none for test" do
      parsed = database_config_with_env("SWAY_RAILS_PULSE_DATABASE_NAME" => nil)

      %w[development production].each do |env|
        entry = parsed.fetch(env)["rails_pulse"]

        expect(entry).to be_a(Hash), "expected #{env} to declare a rails_pulse database"
        expect(entry["database"]).to eq("storage/rails_pulse/#{env}.sqlite3")
        expect(entry["migrations_paths"]).to eq("db/rails_pulse_migrate")
        expect(entry["schema_dump"]).to be(false)
        expect(entry.dig("pragmas", "mmap_size")).to eq(0)
        expect(entry.dig("pragmas", "journal_mode")).to eq("WAL")
        expect(entry.dig("pragmas", "cache_size")).to eq(2_000)
        expect(entry.dig("pragmas", "temp_store")).to eq("MEMORY")
      end

      expect(parsed.fetch("test")).not_to have_key("rails_pulse")
    end

    it "honours SWAY_RAILS_PULSE_DATABASE_NAME when set" do
      parsed = database_config_with_env("SWAY_RAILS_PULSE_DATABASE_NAME" => "storage/rails_pulse/custom.sqlite3")

      %w[development production].each do |env|
        expect(parsed.fetch(env).dig("rails_pulse", "database")).to eq("storage/rails_pulse/custom.sqlite3")
      end
    end
  end

  describe "routing" do
    it "does not mount RailsPulse::Engine" do
      mounted_apps = Rails.application.routes.routes.map { |route| route.app.app }

      expect(mounted_apps).not_to include(RailsPulse::Engine)
    end
  end
end
