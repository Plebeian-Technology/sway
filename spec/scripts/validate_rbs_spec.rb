# frozen_string_literal: true

require "spec_helper"
require "fileutils"
require "open3"
require "tmpdir"

# @lat: [[rbs-signatures#Collection validation in CI]]
RSpec.describe "scripts/ci/validate-rbs" do
  it "validates both project trees separately from the collection and propagates failure" do
    script = File.expand_path("../../scripts/ci/validate-rbs", __dir__)
    tmp = File.expand_path("../../tmp", __dir__)
    FileUtils.mkdir_p(tmp)
    Dir.mktmpdir("validate-rbs", tmp) do |dir|
      FileUtils.mkdir_p(File.join(dir, ".gem_rbs_collection"))
      %w[rbs_collection.yaml rbs_collection.lock.yaml Gemfile.lock].each { |name| File.write(File.join(dir, name), "") }
      bundle = File.join(dir, "bundle")
      File.write(bundle, <<~SH)
        #!/bin/sh
        case "$*" in
          "show rbs") echo /fake ;;
          "exec rbs subtract "*) exit 0 ;;
          "exec rbs --collection "*) shift 4; echo "$@"; exit 7 ;;
          *) exit 1 ;;
        esac
      SH
      File.chmod(0o700, bundle)
      env = {"PATH" => "#{dir}:/usr/bin:/bin"}
      out, _, status = Open3.capture3(env, script, "project", chdir: dir)
      expect(out.strip).to eq("-I sig -I sig-test validate")
      expect(status.exitstatus).to eq(7)
      out, _, status = Open3.capture3(env, script, chdir: dir)
      expect(out.strip).to eq("-I sig/shims/down_http.rbs validate")
      expect(status.exitstatus).to eq(7)
      expect(Open3.capture3(env, script, "unknown", chdir: dir).last.exitstatus).to eq(2)
    end
  end
end
