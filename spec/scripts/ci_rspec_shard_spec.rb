# frozen_string_literal: true

require "rails_helper"
require "open3"
require "tmpdir"

module CiRspecShardSpecHelpers
  def shard(*args)
    path = "#{@dir}:#{ENV.fetch("PATH")}"
    Bundler.with_unbundled_env do
      Open3.capture3({"PATH" => path}, Rails.root.join("scripts", "ci", "rspec-shard").to_s, *args, chdir: @dir)
    end
  end
end

RSpec.describe "scripts/ci/rspec-shard" do
  # @type self: CiRspecShardSpecContext
  include CiRspecShardSpecHelpers

  around do |example|
    Dir.mktmpdir("ci-shard", Rails.root.join("tmp")) do |dir|
      @dir = dir
      FileUtils.mkdir_p("#{dir}/spec/system")
      File.write("#{dir}/bundle", <<~SH)
        #!/bin/sh
        echo "$SWAY_TEST_LANE"
        printf '%s\\n' "$@"
        exit 23
      SH
      File.chmod(0o755, "#{dir}/bundle")
      example.run
    end
  end

  it "partitions files by lane and size, names each coverage worker and forwards failures" do
    {"system/a" => 10, "system/b" => 5, "system/c" => 5, "d" => 4}.each do |path, bytes|
      File.write("#{@dir}/spec/#{path}_spec.rb", "x" * bytes)
    end
    File.write("#{@dir}/spec/system/helper.rb", "")
    {
      %w[browser 1 2] => %w[spec/system/a_spec.rb],
      %w[browser 2 2] => %w[spec/system/b_spec.rb spec/system/c_spec.rb],
      %w[nonbrowser 1 1] => %w[spec/d_spec.rb]
    }.each do |args, files|
      listing, errors, result = shard("--list", *args)
      expect(result).to be_success, errors
      expect(listing.lines.map(&:chomp)).to eq(files)

      stdout, stderr, status = shard(*args)
      expect(status.exitstatus).to eq(23), "#{stdout} #{stderr}"
      expect(stdout.lines.map(&:chomp)).to eq([args.first(2).join("-"), "exec", "parallel_rspec", "-n", "2", "--group-by", "filesize", *files])
    end
  end

  it "distributes specs that seed the registration roster before balancing other files" do
    File.write("#{@dir}/spec/large_spec.rb", "x" * 200)
    %w[a b].each do |name|
      File.write("#{@dir}/spec/#{name}_spec.rb", 'include_context "with the registration roster"')
    end

    %w[1 2].each do |index|
      listing, errors, result = shard("--list", "nonbrowser", index, "2")
      expect(result).to be_success, errors
      expect(listing.lines.grep(%r{spec/[ab]_spec}).size).to eq(1)
    end
  end

  it "refuses malformed arguments and empty shards before launching RSpec" do
    File.write("#{@dir}/spec/system/a_spec.rb", "")
    [%w[browser 0 1], %w[browser 2 1], %w[browser 1x 1], %w[unknown 1 1], %w[browser 1 2]].each do |args|
      stdout, stderr, status = shard(*args)
      expect(status).not_to be_success
      expect(stdout).to be_empty
      expect(stderr).to match(/Usage:|nonempty shards/)
    end
  end
end
