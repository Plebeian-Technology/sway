# frozen_string_literal: true

require "spec_helper"
require "open3"
require "stringio"
require "tmpdir"
require_relative "../../../../lib/sway/deploy/pipeline_guard"

RSpec.describe Sway::Deploy::PipelineGuard do
  # @type self: PipelineGuardSpecContext
  let(:output) { StringIO.new }
  let(:input) { StringIO.new("yes\n") }
  let(:guard) { described_class.new(input: input, out: output) }
  let(:probe_output) { 'SWAY_PIPELINES=[[88,"summarizing"],[89,"queued"]]'.dup }
  let(:result) { Sway::Deploy::Command::Result.new(exit_status: 0, timed_out: false, output: probe_output) }

  before do
    allow(input).to receive(:tty?).and_return(true)
    allow(SwayDeployConfig).to receive(:fetch).with("SWAY_HOST").and_return("app.test")
    allow(SwayDeployConfig).to receive(:fetch).with("SWAY_DEPLOY_USER").and_return("deploy")
    allow(SwayDeployConfig).to receive(:[]).with("SWAY_SSH_KEY").and_return(nil)
    allow(Sway::Deploy::Command).to receive(:run).and_return(result)
  end

  it "asks about each active run and scopes approval to their IDs" do
    expect(guard.confirm).to eq("88,89")
    expect(output.string).to include("#88 (summarizing)", "#89 (queued)", "[y/N]")
    expect(Sway::Deploy::Command).to have_received(:run).with(
      array_including("deploy@app.test"), timeout: 30, stdin: a_string_including("LegislationPipelineRun.active_any")
    )
  end

  it "requires an explicit yes from a terminal" do
    ["", "\n", "no\n", "maybe\n"].each do |answer|
      input.reopen(answer)
      expect(guard.confirm).to be_nil
    end
    input.reopen("yes\n")
    allow(input).to receive(:tty?).and_return(false)
    expect(guard.confirm).to be_nil
  end

  it "accepts an idle target without prompting" do
    probe_output.replace("SWAY_PIPELINES=[]")
    expect(guard.confirm).to eq("none")
    expect(input.pos).to eq(0)
  end

  it "stops if a different run started during the build" do
    expect(guard.recheck("88")).to be(false)
    expect(guard.recheck("88,89")).to be(true)
    probe_output.replace("SWAY_PIPELINES=[]")
    expect(guard.recheck("88,89")).to be(true)
  end

  it "stops on malformed, missing or failed probes without printing remote output" do
    ["private", "SWAY_PIPELINES={", "SWAY_PIPELINES=[null]", "SWAY_PIPELINES=[[1,null]]"].each do |bad|
      probe_output.replace(bad)
      expect(guard.confirm).to be_nil
    end
    probe_output.replace("SWAY_PIPELINES=[]")
    allow(result).to receive(:success?).and_return(false)
    expect(guard.confirm).to be_nil
    expect(guard.recheck("none")).to be(false)
    expect(output.string).not_to include("private")
  end

  it "rechecks through Kamal's relative hook path before any image scan" do
    Dir.mktmpdir("guard", File.expand_path("../../../../tmp", __dir__.to_s)) do |bin|
      File.write("#{bin}/ssh", %q(#!/bin/sh
cat >/dev/null
echo 'SWAY_PIPELINES=[[89,"running"]]'
))
      File.write("#{bin}/docker", "#!/bin/sh\nexit 1\n")
      File.chmod(0o755, "#{bin}/ssh", "#{bin}/docker")
      env = {
        "PATH" => "#{bin}:#{ENV.fetch("PATH")}", "OPEN_STATES_API_KEY" => "test",
        "SWAY_DEPLOY_CONFIG_FILE" => File.expand_path("../../../../deploy/config/sway.test.env", __dir__.to_s),
        "KAMAL_COMMAND" => "redeploy", "KAMAL_DESTINATION" => nil, "SWAY_APPROVED_PIPELINES" => "88"
      }
      hook = ".kamal/hooks/pre-deploy"
      _, error, status = Open3.capture3(env, "sh", hook)
      expect(status).not_to be_success
      expect(error).to include("#89 (running)")
      _, error, status = Open3.capture3(env.merge("SWAY_APPROVED_PIPELINES" => "89"), "sh", hook)
      expect(status).to be_success, error
    end
  end
end
