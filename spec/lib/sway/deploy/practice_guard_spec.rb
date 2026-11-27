# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"
require "stringio"
require_relative "../../../support/deploy_entry_point_helper"
require_relative "../../../../lib/sway/deploy/practice_guard"

RSpec.describe Sway::Deploy::PracticeGuard do
  # @type self: DeployEntryPointSpecContext
  include DeployEntryPointHelper

  describe "scripts/deploy/practice_guard.rb" do
    it "exits 0 silently without calling kamal when no target is given" do
      write_fake("kamal", "exit 99")

      result = run_deploy_entry_point("scripts/deploy/practice_guard.rb")

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to eq("")
      expect(result.stderr).to eq("")
      expect(calls_to("kamal")).to eq([])
    end

    it "exits 0 silently without calling kamal when target is empty" do
      write_fake("kamal", "exit 99")

      result = run_deploy_entry_point("scripts/deploy/practice_guard.rb", "")

      expect(result.exit_status).to eq(0)
      expect(result.stdout).to eq("")
      expect(result.stderr).to eq("")
      expect(calls_to("kamal")).to eq([])
    end

    it "stops with STOPPED and exit 1 naming the machine when a host is shared" do
      write_fake("kamal", <<~SH)
        if [ "$1" = "config" ] && [ "$2" = "-d" ] && [ "$3" = "spare" ]; then
          cat <<'YAML'
        ---
        :hosts:
        - 100.64.0.10
        :volume_args:
        - /mnt/spare/sway/storage:/rails/storage
        YAML
        elif [ "$1" = "config" ] && [ "$#" -eq 1 ]; then
          cat <<'YAML'
        ---
        :hosts:
        - 100.64.0.10
        :volume_args:
        - /mnt/ssd/sway/storage:/rails/storage
        YAML
        else
          exit 99
        fi
      SH

      result = run_deploy_entry_point("scripts/deploy/practice_guard.rb", "spare")

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to eq("deploy.sh -> Checking that 'spare' is not the machine serving the public\n")
      expect(result.stderr).to eq(<<~ERR)

        #############################################################################
        deploy.sh -> STOPPED. 'spare' is not a separate machine.
        #############################################################################

          It shares the machine 100.64.0.10 with the deploy that serves the public.

          Going on would start a second app beside the live one, on the same
          database file. A container runs migrations and seeds as it starts, so
          the live database would be written by two programs at once.

          Point the practice settings at a different machine with its own disk,
          then run this again. See deploy/config/sway.env.example.

      ERR
      expect(calls_to("kamal").map(&:args)).to eq([["config"], ["config", "-d", "spare"]])
    end

    it "stops with STOPPED and exit 1 naming the storage folder when :/rails/storage is shared" do
      write_fake("kamal", <<~SH)
        if [ "$1" = "config" ] && [ "$2" = "-d" ] && [ "$3" = "spare" ]; then
          cat <<'YAML'
        ---
        :hosts:
        - 100.64.0.20
        :volume_args:
        - /mnt/ssd/sway/storage:/rails/storage
        - /mnt/shared/cache:/other
        YAML
        elif [ "$1" = "config" ] && [ "$#" -eq 1 ]; then
          cat <<'YAML'
        ---
        :hosts:
        - 100.64.0.10
        :volume_args:
        - /mnt/ssd/sway/storage:/rails/storage
        - /mnt/shared/cache:/other
        YAML
        else
          exit 99
        fi
      SH

      result = run_deploy_entry_point("scripts/deploy/practice_guard.rb", "spare")

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to eq("deploy.sh -> Checking that 'spare' is not the machine serving the public\n")
      expect(result.stderr).to eq(<<~ERR)

        #############################################################################
        deploy.sh -> STOPPED. 'spare' is not a separate machine.
        #############################################################################

          It shares the storage folder /mnt/ssd/sway/storage with the deploy that serves the public.

          Going on would start a second app beside the live one, on the same
          database file. A container runs migrations and seeds as it starts, so
          the live database would be written by two programs at once.

          Point the practice settings at a different machine with its own disk,
          then run this again. See deploy/config/sway.env.example.

      ERR
      expect(calls_to("kamal").map(&:args)).to eq([["config"], ["config", "-d", "spare"]])
    end

    it "stops with STOPPED and exit 1 naming both machine and storage folder when both are shared" do
      write_fake("kamal", <<~SH)
        if [ "$1" = "config" ] && [ "$2" = "-d" ] && [ "$3" = "spare" ]; then
          cat <<'YAML'
        ---
        :hosts:
        - 100.64.0.10
        :volume_args:
        - /mnt/ssd/sway/storage:/rails/storage
        YAML
        elif [ "$1" = "config" ] && [ "$#" -eq 1 ]; then
          cat <<'YAML'
        ---
        :hosts:
        - 100.64.0.10
        - 100.64.0.11
        :volume_args:
        - /mnt/ssd/sway/storage:/rails/storage
        YAML
        else
          exit 99
        fi
      SH

      result = run_deploy_entry_point("scripts/deploy/practice_guard.rb", "spare")

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to eq("deploy.sh -> Checking that 'spare' is not the machine serving the public\n")
      expect(result.stderr).to eq(<<~ERR)

        #############################################################################
        deploy.sh -> STOPPED. 'spare' is not a separate machine.
        #############################################################################

          It shares the machine 100.64.0.10 and the storage folder /mnt/ssd/sway/storage with the deploy that serves the public.

          Going on would start a second app beside the live one, on the same
          database file. A container runs migrations and seeds as it starts, so
          the live database would be written by two programs at once.

          Point the practice settings at a different machine with its own disk,
          then run this again. See deploy/config/sway.env.example.

      ERR
      expect(calls_to("kamal").map(&:args)).to eq([["config"], ["config", "-d", "spare"]])
    end

    it "prints the ok line and PRACTICE RUN banner on stdout and exits 0 when machine and storage differ" do
      write_fake("kamal", <<~SH)
        if [ "$1" = "config" ] && [ "$2" = "-d" ] && [ "$3" = "spare" ]; then
          cat <<'YAML'
        ---
        :hosts:
        - 100.64.0.20
        :volume_args:
        - /mnt/spare/sway/storage:/rails/storage
        YAML
        elif [ "$1" = "config" ] && [ "$#" -eq 1 ]; then
          cat <<'YAML'
        ---
        :hosts:
        - 100.64.0.10
        :volume_args:
        - /mnt/ssd/sway/storage:/rails/storage
        YAML
        else
          exit 99
        fi
      SH

      result = run_deploy_entry_point("scripts/deploy/practice_guard.rb", "spare")

      expect(result.exit_status).to eq(0)
      expect(result.stderr).to eq("")
      expect(result.stdout).to eq(<<~OUT)
        deploy.sh -> Checking that 'spare' is not the machine serving the public
          ok: a different machine and a different storage folder

        #############################################################################
        deploy.sh -> PRACTICE RUN on 'spare' — production is not touched
        #############################################################################
          Skipping the release tag, the accessory restarts, and the Litestream
          keyfile push. All three act on production.
      OUT
      expect(calls_to("kamal").map(&:args)).to eq([["config"], ["config", "-d", "spare"]])
    end

    it "prints the production settings error and indented output to stderr and exits 1 when kamal config fails" do
      write_fake("kamal", <<~SH)
        echo "missing SWAY_HOST in deploy/config/sway.env"
        echo "cannot load config/deploy.yml" >&2
        exit 1
      SH

      result = run_deploy_entry_point("scripts/deploy/practice_guard.rb", "spare")

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to eq("deploy.sh -> Checking that 'spare' is not the machine serving the public\n")
      expect(result.stderr).to eq(<<~ERR)
        deploy.sh: could not read the production settings, so the check below
                   cannot be made. Stopping rather than guessing.
            missing SWAY_HOST in deploy/config/sway.env
            cannot load config/deploy.yml
      ERR
      expect(calls_to("kamal").map(&:args)).to eq([["config"]])
    end

    it "prints the target settings error and indented output to stderr and exits 1 when kamal config -d NAME fails" do
      write_fake("kamal", <<~SH)
        if [ "$1" = "config" ] && [ "$2" = "-d" ] && [ "$3" = "spare" ]; then
          echo "could not find config/deploy.spare.yml" >&2
          echo "kamal exited with status 1"
          exit 1
        elif [ "$1" = "config" ] && [ "$#" -eq 1 ]; then
          cat <<'YAML'
        ---
        :hosts:
        - 100.64.0.10
        :volume_args:
        - /mnt/ssd/sway/storage:/rails/storage
        YAML
        else
          exit 99
        fi
      SH

      result = run_deploy_entry_point("scripts/deploy/practice_guard.rb", "spare")

      expect(result.exit_status).to eq(1)
      expect(result.stdout).to eq("deploy.sh -> Checking that 'spare' is not the machine serving the public\n")
      expect(result.stderr).to eq(<<~ERR)
        deploy.sh: could not read the settings for 'spare'.
            could not find config/deploy.spare.yml
            kamal exited with status 1
      ERR
      expect(calls_to("kamal").map(&:args)).to eq([["config"], ["config", "-d", "spare"]])
    end
  end

  describe ".run" do
    it "defaults timeout to 60 seconds and passes it to Command.run" do
      expect(Sway::Deploy::PracticeGuard::DEFAULT_TIMEOUT).to eq(60)

      live_yaml = "---\n:hosts:\n- 100.64.0.10\n:volume_args:\n- /mnt/ssd/sway/storage:/rails/storage\n"
      practice_yaml = "---\n:hosts:\n- 100.64.0.20\n:volume_args:\n- /mnt/spare/sway/storage:/rails/storage\n"

      allow(Sway::Deploy::Command).to receive(:run)
        .with(["kamal", "config"], timeout: 60)
        .and_return(Sway::Deploy::Command::Result.new(exit_status: 0, timed_out: false, output: live_yaml))
      allow(Sway::Deploy::Command).to receive(:run)
        .with(["kamal", "config", "-d", "spare"], timeout: 60)
        .and_return(Sway::Deploy::Command::Result.new(exit_status: 0, timed_out: false, output: practice_yaml))

      out = StringIO.new
      err = StringIO.new
      status = Sway::Deploy::PracticeGuard.run("spare", out: out, err: err)

      expect(status).to eq(0)
      expect(err.string).to eq("")
      expect(out.string).to include("  ok: a different machine and a different storage folder\n")
      expect(Sway::Deploy::Command).to have_received(:run).with(["kamal", "config"], timeout: 60)
      expect(Sway::Deploy::Command).to have_received(:run).with(["kamal", "config", "-d", "spare"], timeout: 60)
    end

    it "stops with exit 1 when kamal config times out" do
      timed_out = Sway::Deploy::Command::Result.new(
        exit_status: nil,
        timed_out: true,
        output: "still waiting on kamal\n"
      )
      allow(Sway::Deploy::Command).to receive(:run)
        .with(["kamal", "config"], timeout: 0.5)
        .and_return(timed_out)

      out = StringIO.new
      err = StringIO.new
      status = Sway::Deploy::PracticeGuard.run("spare", out: out, err: err, timeout: 0.5)

      expect(status).to eq(1)
      expect(out.string).to eq("deploy.sh -> Checking that 'spare' is not the machine serving the public\n")
      expect(err.string).to eq(<<~ERR)
        deploy.sh: could not read the production settings, so the check below
                   cannot be made. Stopping rather than guessing.
            still waiting on kamal
      ERR
    end

    it "supports string keys, YAML aliases, and nil/empty YAML payloads safely" do
      live_yaml = <<~YAML
        ---
        shared_host: &live_host 100.64.0.10
        hosts:
        - *live_host
        volume_args:
        - /mnt/ssd/sway/storage:/rails/storage
      YAML
      empty_yaml = "---\n"

      allow(Sway::Deploy::Command).to receive(:run)
        .with(["kamal", "config"], timeout: 60)
        .and_return(Sway::Deploy::Command::Result.new(exit_status: 0, timed_out: false, output: live_yaml))
      allow(Sway::Deploy::Command).to receive(:run)
        .with(["kamal", "config", "-d", "spare"], timeout: 60)
        .and_return(Sway::Deploy::Command::Result.new(exit_status: 0, timed_out: false, output: empty_yaml))

      out = StringIO.new
      err = StringIO.new
      status = Sway::Deploy::PracticeGuard.run("spare", out: out, err: err)

      expect(status).to eq(0)
      expect(err.string).to eq("")
      expect(out.string).to include("PRACTICE RUN on 'spare' — production is not touched")
    end

    it "detects clashes with string-keyed YAML hashes too" do
      live_yaml = "---\nhosts:\n- 100.64.0.10\n- 100.64.0.11\nvolume_args:\n- /mnt/ssd/sway/storage:/rails/storage\n"
      practice_yaml = "---\nhosts:\n- 100.64.0.10\n- 100.64.0.11\nvolume_args:\n- /mnt/ssd/sway/storage:/rails/storage\n"

      allow(Sway::Deploy::Command).to receive(:run)
        .with(["kamal", "config"], timeout: 60)
        .and_return(Sway::Deploy::Command::Result.new(exit_status: 0, timed_out: false, output: live_yaml))
      allow(Sway::Deploy::Command).to receive(:run)
        .with(["kamal", "config", "-d", "spare"], timeout: 60)
        .and_return(Sway::Deploy::Command::Result.new(exit_status: 0, timed_out: false, output: practice_yaml))

      out = StringIO.new
      err = StringIO.new
      status = Sway::Deploy::PracticeGuard.run("spare", out: out, err: err)

      expect(status).to eq(1)
      expect(err.string).to include(
        "  It shares the machine 100.64.0.10, 100.64.0.11 and the storage folder /mnt/ssd/sway/storage with the deploy that serves the public.\n"
      )
    end

    it "loads and runs under bare ruby without Rails" do
      guard_rb = File.expand_path("../../../../lib/sway/deploy/practice_guard.rb", __dir__.to_s)
      write_fake("kamal", <<~SH)
        if [ "$1" = "config" ] && [ "$2" = "-d" ] && [ "$3" = "spare" ]; then
          cat <<'YAML'
        ---
        :hosts:
        - 100.64.0.20
        :volume_args:
        - /mnt/spare/sway/storage:/rails/storage
        YAML
        elif [ "$1" = "config" ] && [ "$#" -eq 1 ]; then
          cat <<'YAML'
        ---
        :hosts:
        - 100.64.0.10
        :volume_args:
        - /mnt/ssd/sway/storage:/rails/storage
        YAML
        else
          exit 99
        fi
      SH

      bare_script = <<~RUBY
        require "stringio"
        require_relative #{guard_rb.inspect}
        abort "Rails unexpectedly defined" if defined?(Rails)
        out = StringIO.new
        err = StringIO.new
        status = Sway::Deploy::PracticeGuard.run("spare", out: out, err: err)
        abort "unexpected: status=\#{status} err=\#{err.string.inspect}" unless status == 0 && err.string.empty?
        abort "missing banner: \#{out.string.inspect}" unless out.string.include?("PRACTICE RUN on 'spare'")
      RUBY

      env = {"PATH" => "#{deploy_fake_bin_dir}:#{ENV.fetch("PATH", "")}"}
      _stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, "-e", bare_script)
      expect(status.exitstatus).to eq(0), "bare ruby failed: #{stderr}"
    end
  end
end
