# frozen_string_literal: true

require "rails_helper"
require "open3"
require "tmpdir"

RSpec.describe "Raspberry Pi hardware inventory" do
  it "keeps the last good reports and continues after invalid, failed or empty targets" do
    Dir.mktmpdir("inventory", Rails.root.join("tmp").to_s) do |root|
      scripts = File.join(root, "scripts")
      reports = File.join(root, "tmp/hardware")
      FileUtils.mkdir_p([scripts, reports])
      FileUtils.cp(Rails.root.join("scripts", "hardware-inventory.sh"), scripts)
      File.write(File.join(reports, "targets"), "-oBad@bad\nuser@down\nuser@empty\nuser@healthy")
      File.chmod(0o700, File.join(scripts, "hardware-inventory.sh"))
      previous = File.join(reports, "down.txt")
      File.write(previous, "previous")
      ssh = File.join(root, "ssh")
      File.write(ssh, <<~BASH)
        #!/usr/bin/env bash
        set -eu
        bash -n
        case " $* " in
            *" user@down "*) echo partial; exit 1 ;;
            *" user@empty "*) exit 0 ;;
            *" user@healthy "*) echo healthy ;;
            *) echo unexpected ;;
        esac
      BASH
      File.chmod(0o700, ssh)
      env = {"PATH" => "#{root}:/usr/bin:/bin"}
      command = "./hardware-inventory.sh"
      _, _, status = Open3.capture3(env, command, chdir: scripts)
      expect(status.exitstatus).to eq(1)
      expect(File.read(previous)).to eq("previous")
      expect(Dir.children(reports)).to contain_exactly("targets", "down.txt", "healthy.txt")
      report = File.join(reports, "healthy.txt")
      expect(File.read(report)).to eq("healthy\n")
      expect(File.stat(report).mode & 0o777).to eq(0o600)
      _, _, status = Open3.capture3(env, command, "user@healthy", chdir: scripts)
      expect(status).to be_success
    end
  end
end
