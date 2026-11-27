# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"
require "stringio"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/bundle_install"

RSpec.describe Sway::Deploy::BundleInstall do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  describe "scripts/deploy/bundle_install.rb" do
    it "prints the banner, runs bundle install with RAILS_ENV=production, and exits 0" do
      write_fake("bundle", <<~SH)
        printf 'fake-bundle rails_env=%s\\n' "${RAILS_ENV:-}"
      SH

      result = run_deploy_entry_point(
        "scripts/deploy/bundle_install.rb",
        env: {"RAILS_ENV" => "development"}
      )

      expected_banner = "\n" \
        "#############################################################################\n" \
        "deploy.sh -> RAILS_ENV=production bundle install\n" \
        "#############################################################################\n\n"

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq("#{expected_banner}fake-bundle rails_env=production\n")
      expect(calls_to("bundle").map(&:args)).to eq([["install"]])
    end

    it "exits with the bundle exit status when bundle install fails" do
      write_fake("bundle", <<~SH)
        printf 'Could not find gem\\n' >&2
        exit 2
      SH

      result = run_deploy_entry_point("scripts/deploy/bundle_install.rb")

      expect(result.exit_status).to eq(2)
      expect(result.stdout).to include("deploy.sh -> RAILS_ENV=production bundle install")
      expect(result.stdout).to include("Could not find gem")
      expect(calls_to("bundle").map(&:args)).to eq([["install"]])
    end
  end

  describe ".run" do
    it "defaults timeout to 900s" do
      expect(described_class::DEFAULT_TIMEOUT).to eq(900)
    end

    it "returns 1 when Command.run fails without an exit status" do
      out = StringIO.new
      timed_out = Sway::Deploy::Command::Result.new(exit_status: nil, timed_out: true, output: "")
      allow(Sway::Deploy::Command).to receive(:run)
        .with(["bundle", "install"], timeout: 42, env: {"RAILS_ENV" => "production"}, echo_to: out)
        .and_return(timed_out)

      exit_code = described_class.run(out: out, timeout: 42)

      expect(exit_code).to eq(1)
      expect(out.string).to include("deploy.sh -> RAILS_ENV=production bundle install")
    end

    it "loads and runs under bare ruby without Rails" do
      bundle_install_rb = File.expand_path("../../../../lib/sway/deploy/bundle_install.rb", __dir__.to_s)
      write_fake("bundle", <<~SH)
        printf 'bare-rails-env=%s\\n' "${RAILS_ENV:-}"
      SH

      bare_script = <<~RUBY
        require "stringio"
        require_relative #{bundle_install_rb.inspect}
        abort "Rails unexpectedly defined" if defined?(Rails)
        out = StringIO.new
        status = Sway::Deploy::BundleInstall.run(out: out)
        abort "unexpected status: \#{status}" unless status == 0
        abort "missing env output: \#{out.string}" unless out.string.include?("bare-rails-env=production")
      RUBY

      env = {"PATH" => "#{deploy_fake_bin_dir}:#{ENV.fetch("PATH", "")}", "RAILS_ENV" => nil}
      _stdout, stderr, status = Bundler.with_unbundled_env { Open3.capture3(env, RbConfig.ruby, "-e", bare_script) }
      expect(status.exitstatus).to eq(0), "bare ruby failed: #{stderr}"
    end
  end
end
