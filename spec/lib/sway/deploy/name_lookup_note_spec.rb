# frozen_string_literal: true

require "spec_helper"
require "stringio"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/name_lookup_note"

RSpec.describe Sway::Deploy::NameLookupNote do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  describe "scripts/deploy/name_lookup_note.rb" do
    it "prints the ok line and exits 0 when the lookup answers quickly" do
      resolver = write_fake("fake_resolver", "exit 0")

      result = run_deploy_entry_point(
        "scripts/deploy/name_lookup_note.rb",
        "--resolver-cmd",
        resolver,
        settings: {"SWAY_REGISTRY" => "registry.example"}
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq("  ok    registry.example resolves\n")
      expect(calls_to("fake_resolver").map(&:args)).to eq([["registry.example"]])
    end

    it "prints the slow-lookup note and exits 0 when the lookup exceeds slow_threshold" do
      resolver = write_fake("fake_resolver", "sleep 0.15")

      result = run_deploy_entry_point(
        "scripts/deploy/name_lookup_note.rb",
        "--resolver-cmd",
        resolver,
        "--slow-threshold",
        "0.05",
        settings: {"SWAY_REGISTRY" => "registry.example"}
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to match(/\A  note  looking up registry\.example took \d+\.\ds; Docker can give up before it answers\n\z/)
    end

    it "prints the failure note with 4s default and exits 0 when the lookup fails" do
      resolver = write_fake("fake_resolver", "exit 1")

      result = run_deploy_entry_point(
        "scripts/deploy/name_lookup_note.rb",
        "--resolver-cmd",
        resolver,
        settings: {"SWAY_REGISTRY" => "registry.example"}
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(
        "  note  looking up registry.example failed or took more than 4s; Docker can give up before it answers\n"
      )
    end

    it "prints the failure note and exits 0 when the lookup times out" do
      resolver = write_fake("fake_resolver", "sleep 2")

      result = run_deploy_entry_point(
        "scripts/deploy/name_lookup_note.rb",
        "--resolver-cmd",
        resolver,
        "--timeout",
        "0.2",
        settings: {"SWAY_REGISTRY" => "registry.example"}
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(
        "  note  looking up registry.example failed or took more than 0.2s; Docker can give up before it answers\n"
      )
    end

    it "strips the port from SWAY_REGISTRY and appends the multicast DNS hint for a slow .local host" do
      resolver = write_fake("fake_resolver", "sleep 0.15")

      result = run_deploy_entry_point(
        "scripts/deploy/name_lookup_note.rb",
        "--resolver-cmd",
        resolver,
        "--slow-threshold",
        "0.05",
        settings: {"SWAY_REGISTRY" => "pi.local:5000"}
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(calls_to("fake_resolver").map(&:args)).to eq([["pi.local"]])
      lines = result.stdout.lines
      expect(lines.length).to eq(2)
      expect(lines[0]).to match(/\A  note  looking up pi\.local took \d+\.\ds; Docker can give up before it answers\n\z/)
      expect(lines[1]).to eq("        a .local name goes to multicast DNS; see lat.md/how-to/troubleshoot-deploys.md\n")
    end

    it "appends the multicast DNS hint for a failing .local host" do
      resolver = write_fake("fake_resolver", "exit 1")

      result = run_deploy_entry_point(
        "scripts/deploy/name_lookup_note.rb",
        "--resolver-cmd",
        resolver,
        settings: {"SWAY_REGISTRY" => "pi.local:5000"}
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(
        "  note  looking up pi.local failed or took more than 4s; Docker can give up before it answers\n" \
        "        a .local name goes to multicast DNS; see lat.md/how-to/troubleshoot-deploys.md\n"
      )
    end

    it "does not append the multicast DNS hint when a .local host answers quickly" do
      resolver = write_fake("fake_resolver", "exit 0")

      result = run_deploy_entry_point(
        "scripts/deploy/name_lookup_note.rb",
        "--resolver-cmd",
        resolver,
        settings: {"SWAY_REGISTRY" => "pi.local:5000"}
      )

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(calls_to("fake_resolver").map(&:args)).to eq([["pi.local"]])
      expect(result.stdout).to eq("  ok    pi.local resolves\n")
    end
  end

  describe ".run" do
    it "reports exact elapsed seconds to one decimal place when the resolver is slower than slow_threshold" do
      ticks = [10.0, 12.44]
      clock = -> { ticks.shift || 12.44 }
      seen_hosts = [] #: Array[String]
      seen_timeouts = [] #: Array[Numeric]
      resolver = lambda do |host, timeout:|
        seen_hosts << host
        seen_timeouts << timeout
        true
      end
      out = StringIO.new

      status = described_class.run(
        registry: "pi.local:5000",
        out: out,
        resolver: resolver,
        clock: clock
      )

      expect(status).to eq(0)
      expect(seen_hosts).to eq(["pi.local"])
      expect(seen_timeouts).to eq([4])
      expect(out.string).to eq(
        "  note  looking up pi.local took 2.4s; Docker can give up before it answers\n" \
        "        a .local name goes to multicast DNS; see lat.md/how-to/troubleshoot-deploys.md\n"
      )
    end

    it "treats elapsed equal to slow_threshold as ok" do
      ticks = [10.0, 12.0]
      clock = -> { ticks.shift || 12.0 }
      resolver = ->(_host, timeout:) { true }
      out = StringIO.new

      status = described_class.run(
        registry: "pi.local:5000",
        out: out,
        resolver: resolver,
        clock: clock
      )

      expect(status).to eq(0)
      expect(out.string).to eq("  ok    pi.local resolves\n")
    end

    it "prints the failure note and always returns 0 when the injected resolver returns false" do
      ticks = [10.0, 10.1]
      clock = -> { ticks.shift || 10.1 }
      resolver = ->(_host, timeout:) { false }
      out = StringIO.new

      status = described_class.run(
        registry: "registry.example:443",
        out: out,
        resolver: resolver,
        clock: clock
      )

      expect(status).to eq(0)
      expect(out.string).to eq(
        "  note  looking up registry.example failed or took more than 4s; Docker can give up before it answers\n"
      )
    end
  end
end
