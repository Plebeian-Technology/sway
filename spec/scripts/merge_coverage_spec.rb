# frozen_string_literal: true

require "rails_helper"
require "open3"
require "tmpdir"

module MergeCoverageSpecHelpers
  def write_shard(name, worker:, lines:)
    directory = File.join(@checkout, "artifacts", name, "coverage")
    FileUtils.mkdir_p(directory)
    root = "/runner/#{name}"
    File.write(File.join(directory, "checkout-root"), "#{root}\n")
    coverage = {"#{root}/app/example.rb" => {"lines" => lines, "branches" => {}}}
    File.write(File.join(directory, ".resultset.json"), JSON.generate(worker => {"coverage" => coverage, "timestamp" => 1}))
  end

  def merge
    Open3.capture2e(Rails.root.join("scripts", "ci", "merge-coverage").to_s, "artifacts", "2", chdir: @checkout)
  end
end

RSpec.describe "CI coverage collation" do
  # @type self: MergeCoverageSpecContext
  include MergeCoverageSpecHelpers

  around do |example|
    Dir.mktmpdir do |dir|
      @checkout = File.realpath(dir)
      example.run
    end
  end

  it "combines hits across different checkout paths with the onboarding gate's merger" do
    write_shard("one", worker: "browser", lines: [1, 0])
    write_shard("two", worker: "nonbrowser", lines: [0, 1])
    output, status = merge
    expect(status).to be_success, output

    reports = JSON.parse(File.read(File.join(@checkout, "coverage/.resultset.json")))
    _, files = SimpleCov::ResultMerger.merge_valid_results(reports, ignore_timeout: true)

    expect(files&.dig("#{@checkout}/app/example.rb", "lines")).to eq([1, 1])
  end

  it "keeps subprocess results in the same shard" do
    write_shard("one", worker: "browser", lines: [1])
    write_shard("two", worker: "nonbrowser", lines: [0])
    path = File.join(@checkout, "artifacts/one/coverage/.resultset.json")
    data = JSON.parse(File.read(path))
    data["browser (subprocess: 1)"] = data.fetch("browser")
    File.write(path, JSON.generate(data))

    output, status = merge
    expect(status).to be_success, output
    reports = JSON.parse(File.read(File.join(@checkout, "coverage/.resultset.json")))
    expect(reports.keys).to contain_exactly("browser", "browser (subprocess: 1)", "nonbrowser")
  end

  it "rejects missing reports" do
    write_shard("one", worker: "browser", lines: [1])
    output, status = merge
    expect(status).not_to be_success
    expect(output).to include("Expected 2 coverage reports, found 1")
  end

  it "rejects duplicate workers" do
    %w[one two].each { |name| write_shard(name, worker: "browser", lines: [1]) }
    output, status = merge
    expect(status).not_to be_success
    expect(output).to include("Duplicate coverage worker")
  end
end
