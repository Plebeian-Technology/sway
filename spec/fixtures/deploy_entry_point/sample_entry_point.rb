# frozen_string_literal: true

require "json"
require "open3"
require_relative "../../../lib/sway_deploy_config"

command = ARGV.shift

case command
when "invoke-fakes"
  stdout, stderr, status = Open3.capture3(
    "probe",
    "first arg",
    "with spaces",
    "",
    "--flag=1",
    stdin_data: "stdin payload\nline two\n"
  )
  $stdout.print("probe_stdout=#{stdout}")
  $stdout.print("probe_stderr=#{stderr}")
  $stdout.puts("probe_exit=#{status.exitstatus}")
when "invoke-extra"
  fake_name = ARGV.shift || raise("missing fake name")
  stdin_text = $stdin.read
  stdout, stderr, status = Open3.capture3(fake_name, *ARGV, stdin_data: stdin_text)
  $stdout.print(stdout)
  $stderr.print(stderr)
  exit(status.exitstatus || 1)
when "inspect-config"
  payload = {
    "sway_host_env" => ENV["SWAY_HOST"],
    "sway_other_env" => ENV["SWAY_OTHER_PARENT_VAR"],
    "sway_deploy_config_file" => ENV["SWAY_DEPLOY_CONFIG_FILE"],
    "config_host" => SwayDeployConfig["SWAY_HOST"],
    "config_storage_dir" => SwayDeployConfig["SWAY_STORAGE_DIR"],
    "pwd" => Dir.pwd,
    "path" => ENV["PATH"]
  }
  $stdout.puts(JSON.generate(payload))
when "streams-and-exit"
  code = (ARGV.shift || "0").to_i
  $stdout.puts("out-line-1")
  $stdout.puts("out-line-2")
  warn("err-line-1")
  exit(code)
when "echo-stdin"
  $stdout.print($stdin.read)
when "check-command"
  target = ARGV.shift || raise("missing command name")
  _out, _err, status = Open3.capture3("sh", "-c", 'command -v "$1" >/dev/null 2>&1', "sh", target)
  exit(status.exitstatus || 1)
else
  warn("unknown command: #{command}")
  exit(2)
end
