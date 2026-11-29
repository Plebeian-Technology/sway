# frozen_string_literal: true

require "fileutils"
require "open3"
require "rbconfig"
require "shellwords"
require "tmpdir"
require_relative "../../lib/sway_deploy_config"

# @lat: [[testing-the-toolchain#Proving the tooling rather than a copy of it#A script is proved by running it]]
module DeployEntryPointHelper
  class FakeCall
    attr_reader :args, :stdin

    def initialize(args:, stdin:)
      @args = args
      @stdin = stdin
    end

    def ==(other)
      other.is_a?(FakeCall) && args == other.args && stdin == other.stdin
    end
  end

  class RunResult
    attr_reader :stdout, :stderr, :status

    def initialize(stdout:, stderr:, status:)
      @stdout = stdout
      @stderr = stderr
      @status = status
    end

    def exit_status
      code = status.exitstatus
      return code unless code.nil?

      sig = status.termsig
      sig ? 128 + sig : 1
    end

    def success?
      status.success? == true
    end
  end

  def deploy_tmp_dir
    # @lat: [[verification-gates#Known traps]]
    deploy_repo_root.join("tmp").tap(&:mkpath).to_s
  end

  def deploy_fake_bin_dir
    dir = File.join(deploy_entry_point_root, "bin")
    FileUtils.mkdir_p(dir)
    dir
  end

  def write_fake(name, body = "")
    raise ArgumentError, "fake command name must be a bare executable name" if name.empty? || name.include?("/")

    log_dir = File.join(deploy_entry_point_logs_dir, name)
    path = File.join(deploy_fake_bin_dir, name)
    File.write(path, fake_wrapper_script(log_dir, body))
    File.chmod(0o755, path)
    path
  end

  def calls_to(name)
    root = @_deploy_entry_point_root
    return [] if root.nil?

    log_dir = File.join(root, "logs", name)
    return [] unless Dir.exist?(log_dir)

    call_dirs = Dir.children(log_dir)
      .select { |entry| entry.match?(/\A\d+\z/) }
      .sort_by(&:to_i)

    call_dirs.map do |entry|
      call_dir = File.join(log_dir, entry)
      raw_args = File.binread(File.join(call_dir, "args"))
      args =
        if raw_args.empty?
          []
        else
          parts = raw_args.split("\0", -1)
          parts.pop
          parts.each { |arg| arg.force_encoding(Encoding::UTF_8) }
        end
      stdin = File.binread(File.join(call_dir, "stdin")).force_encoding(Encoding::UTF_8)
      FakeCall.new(args: args, stdin: stdin)
    end
  end

  def run_deploy_entry_point(script, *args, env: {}, stdin: nil, settings: {}, chdir: deploy_repo_root.to_s, path: nil)
    script_path = File.expand_path(script, deploy_repo_root.to_s)
    config_file = write_deploy_settings_file(settings)
    child_env = build_deploy_child_env(env: env, config_file: config_file, path: path)

    stdout, stderr, status = without_deploy_bundler_env do
      Open3.capture3(
        child_env,
        RbConfig.ruby,
        script_path,
        *args,
        chdir: chdir,
        stdin_data: stdin || ""
      )
    end

    RunResult.new(stdout: stdout, stderr: stderr, status: status)
  end

  def cleanup_deploy_entry_point_helper!
    root = @_deploy_entry_point_root
    return if root.nil?

    @_deploy_entry_point_root = nil
    @_deploy_settings_seq = nil
    FileUtils.remove_entry(root) if File.exist?(root)
  end

  private

  def deploy_repo_root
    Pathname.new(File.expand_path("../..", __dir__.to_s))
  end

  def deploy_entry_point_root
    @_deploy_entry_point_root ||= Dir.mktmpdir("sway-deploy-entry-point", deploy_tmp_dir)
  end

  def without_deploy_bundler_env(&block)
    if defined?(Bundler)
      Bundler.with_unbundled_env(&block)
    else
      yield
    end
  end

  def deploy_entry_point_logs_dir
    dir = File.join(deploy_entry_point_root, "logs")
    FileUtils.mkdir_p(dir)
    dir
  end

  def fake_wrapper_script(log_dir, body)
    escaped_log_dir = Shellwords.escape(log_dir)
    script_body = body.empty? ? "" : "#{body.chomp}\n"

    <<~BASH
      #!/usr/bin/env bash
      _sway_fake_record() {
        local PATH="/bin:/usr/bin:$PATH"
        local log_dir=#{escaped_log_dir}
        local lock_dir="$log_dir/.lock"
        mkdir -p "$log_dir"
        trap 'rmdir "$lock_dir" 2>/dev/null || true' EXIT
        while ! mkdir "$lock_dir" 2>/dev/null; do
          sleep 0.01
        done
        local seq_file="$log_dir/.seq"
        local seq=1
        if [ -f "$seq_file" ]; then
          seq=$(( $(cat "$seq_file") + 1 ))
        fi
        printf '%s' "$seq" > "$seq_file"
        rmdir "$lock_dir"
        trap - EXIT
        local call_dir
        printf -v call_dir '%s/%06d' "$log_dir" "$seq"
        mkdir -p "$call_dir"
        if [ "$#" -gt 0 ]; then
          printf '%s\\0' "$@" > "$call_dir/args"
        else
          : > "$call_dir/args"
        fi
        if [ ! -t 0 ]; then
          cat > "$call_dir/stdin"
        else
          : > "$call_dir/stdin"
        fi
        printf '%s' "$call_dir/stdin"
      }
      _sway_fake_stdin="$(_sway_fake_record "$@")"
      exec < "$_sway_fake_stdin"
      unset -f _sway_fake_record
      unset _sway_fake_stdin
      #{script_body}
    BASH
  end

  def build_deploy_child_env(env:, config_file:, path:)
    child_env = {} #: Hash[String, String?]
    ENV.each_key do |key|
      child_env[key] = nil if key.start_with?("SWAY_")
    end

    base_path = path.nil? ? ENV.fetch("PATH", "") : path
    path_entries = base_path.split(File::PATH_SEPARATOR).reject(&:empty?)
    path_entries.unshift(deploy_fake_bin_dir) unless path_entries.include?(deploy_fake_bin_dir)

    child_env["PATH"] = path_entries.join(File::PATH_SEPARATOR)
    child_env[SwayDeployConfig::FILE_VARIABLE] = config_file
    env.each { |key, value| child_env[key] = value }
    child_env
  end

  def write_deploy_settings_file(settings)
    config_dir = File.join(deploy_entry_point_root, "config")
    FileUtils.mkdir_p(config_dir)
    @_deploy_settings_seq = (@_deploy_settings_seq || 0) + 1
    config_path = File.join(config_dir, "sway-#{@_deploy_settings_seq}.env")
    lines = settings.map do |key, value|
      raise ArgumentError, "deploy setting key cannot be blank or contain = or newline" if key.empty? || key.include?("=") || key.include?("\n")

      "#{key}=#{format_deploy_env_value(value)}"
    end
    File.write(config_path, lines.empty? ? "" : "#{lines.join("\n")}\n")
    config_path
  end

  def format_deploy_env_value(value)
    raise ArgumentError, "deploy setting value cannot contain a newline" if value.include?("\n")

    wrapped_double = value.length >= 2 && value.start_with?('"') && value.end_with?('"')
    wrapped_single = value.length >= 2 && value.start_with?("'") && value.end_with?("'")

    if wrapped_double
      "'#{value}'"
    elsif wrapped_single
      "\"#{value}\""
    elsif value.match?(/\A\s|\s\z/)
      "\"#{value}\""
    else
      value
    end
  end
end

RSpec.configure do |config|
  config.include DeployEntryPointHelper, type: :deploy_entry_point
  config.include DeployEntryPointHelper, file_path: %r{spec/lib/sway/deploy/}
  config.after do
    cleanup_deploy_entry_point_helper! if is_a?(DeployEntryPointHelper)
  end
end
