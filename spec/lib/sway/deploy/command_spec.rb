# frozen_string_literal: true

require "spec_helper"
require "fileutils"
require "open3"
require "rbconfig"
require "stringio"
require "tmpdir"

require_relative "../../../../lib/sway/deploy/command"

RSpec.describe Sway::Deploy::Command do
  describe ".run" do
    it "captures merged stdout and stderr in order and reports exit status 0" do
      script = <<~RUBY
        $stdout.sync = true
        $stderr.sync = true
        $stdout.write("out-1\\n")
        $stderr.write("err-1\\n")
        $stdout.write("out-2\\n")
      RUBY

      result = described_class.run([RbConfig.ruby, "-e", script], timeout: 5)

      expect(result).to be_a(Sway::Deploy::Command::Result)
      expect(result.exit_status).to eq(0)
      expect(result.timed_out).to be(false)
      expect(result.timed_out?).to be(false)
      expect(result.success?).to be(true)
      expect(result.output).to eq("out-1\nerr-1\nout-2\n")
    end

    it "reports a non-zero exit status such as 3 as unsuccessful" do
      result = described_class.run([RbConfig.ruby, "-e", "exit 3"], timeout: 5)

      expect(result.exit_status).to eq(3)
      expect(result.timed_out?).to be(false)
      expect(result.success?).to be(false)
    end

    it "never routes a single-element argv through a shell" do
      expect {
        described_class.run(["echo ; rm -rf /nonexistent"], timeout: 5)
      }.to raise_error(Errno::ENOENT)
    end

    it "rejects an empty argv" do
      expect {
        described_class.run([], timeout: 5)
      }.to raise_error(ArgumentError)
    end

    it "delivers stdin text to the child" do
      result = described_class.run(
        [RbConfig.ruby, "-e", "$stdout.write($stdin.read.upcase)"],
        timeout: 5,
        stdin: "hello deploy\n"
      )

      expect(result.success?).to be(true)
      expect(result.output).to eq("HELLO DEPLOY\n")
    end

    it "delivers large stdin payloads without pipe deadlock" do
      payload = "x" * 200_000
      result = described_class.run(
        [RbConfig.ruby, "-e", "puts $stdin.read.bytesize"],
        timeout: 5,
        stdin: payload
      )

      expect(result.success?).to be(true)
      expect(result.output).to eq("200000\n")
    end

    it "does not fail when a child exits without reading stdin" do
      result = described_class.run(
        [RbConfig.ruby, "-e", "exit 0"],
        timeout: 5,
        stdin: "ignored\n"
      )

      expect(result.success?).to be(true)
      expect(result.exit_status).to eq(0)
    end

    it "passes extra environment variables and applies chdir without mutating the parent" do
      Dir.mktmpdir("sway-deploy-cmd-chdir") do |dir|
        parent_pwd = Dir.pwd
        result = described_class.run(
          [RbConfig.ruby, "-e", 'puts [ENV["SWAY_CMD_EXTRA"], Dir.pwd].join("|")'],
          timeout: 5,
          env: {"SWAY_CMD_EXTRA" => "from-env"},
          chdir: dir
        )

        expect(result.success?).to be(true)
        expect(result.output).to eq("from-env|#{File.realpath(dir)}\n")
        expect(ENV["SWAY_CMD_EXTRA"]).to be_nil
        expect(Dir.pwd).to eq(parent_pwd)
      end
    end

    it "kills the process group on timeout, kills grandchildren, and returns output read so far" do
      Dir.mktmpdir("sway-deploy-cmd-timeout") do |dir|
        child_pid_file = File.join(dir, "child.pid")
        grandchild_pid_file = File.join(dir, "grandchild.pid")

        child_script = <<~RUBY
          $stdout.sync = true
          File.write(ARGV[0], Process.pid.to_s)
          gc = Kernel.spawn(RbConfig.ruby, "-e", "sleep 30")
          File.write(ARGV[1], gc.to_s)
          puts "before-deadline"
          sleep 30
        RUBY

        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        result = described_class.run(
          [RbConfig.ruby, "-e", child_script, child_pid_file, grandchild_pid_file],
          timeout: 1
        )
        elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

        expect(result.timed_out).to be(true)
        expect(result.timed_out?).to be(true)
        expect(result.success?).to be(false)
        expect(result.output).to include("before-deadline\n")
        expect(elapsed).to be < 5.0

        child_pid = File.read(child_pid_file).to_i
        grandchild_pid = File.read(grandchild_pid_file).to_i
        expect(child_pid).to be > 0
        expect(grandchild_pid).to be > 0
        expect { Process.kill(0, child_pid) }.to raise_error(Errno::ESRCH)
        grandchild_dead = begin
          Process.kill(0, grandchild_pid)
          stat_path = "/proc/#{grandchild_pid}/stat"
          File.readable?(stat_path) && File.read(stat_path).match?(/\)\s+Z\b/)
        rescue Errno::ESRCH
          true
        end
        expect(grandchild_dead).to be(true)
      end
    end

    it "escalates to KILL when the process group ignores TERM" do
      Dir.mktmpdir("sway-deploy-cmd-kill") do |dir|
        pid_file = File.join(dir, "child.pid")
        child_script = <<~RUBY
          Signal.trap("TERM", "IGNORE")
          $stdout.sync = true
          File.write(ARGV[0], Process.pid.to_s)
          puts "stubborn"
          sleep 30
        RUBY

        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        result = described_class.run(
          [RbConfig.ruby, "-e", child_script, pid_file],
          timeout: 0.4
        )
        elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

        expect(result.timed_out?).to be(true)
        expect(result.success?).to be(false)
        expect(result.output).to include("stubborn\n")
        expect(elapsed).to be < 5.0

        child_pid = File.read(pid_file).to_i
        expect { Process.kill(0, child_pid) }.to raise_error(Errno::ESRCH)
      end
    end

    it "echoes output live to echo_to as chunks arrive while returning full output" do
      Dir.mktmpdir("sway-deploy-cmd-echo") do |dir|
        gate_file = File.join(dir, "proceed")
        echo_read, echo_write = IO.pipe

        child_script = <<~RUBY
          $stdout.sync = true
          puts "chunk-1"
          sleep 0.01 until File.exist?(ARGV[0])
          puts "chunk-2"
        RUBY

        runner_thread = Thread.new do
          described_class.run(
            [RbConfig.ruby, "-e", child_script, gate_file],
            timeout: 5,
            echo_to: echo_write
          )
        end

        first_line = nil #: String?
        if IO.select([echo_read], nil, nil, 3)
          first_line = echo_read.gets
        end
        expect(first_line).to eq("chunk-1\n")
        expect(runner_thread.alive?).to be(true)

        File.write(gate_file, "go")
        result = runner_thread.value #: Sway::Deploy::Command::Result
        echo_write.close
        rest = echo_read.read
        echo_read.close

        expect(result.success?).to be(true)
        expect(result.output).to eq("chunk-1\nchunk-2\n")
        expect("#{first_line}#{rest}").to eq("chunk-1\nchunk-2\n")
      end
    end

    it "echoes UTF-8 output to a StringIO while returning full output" do
      sink = StringIO.new
      result = described_class.run(
        [RbConfig.ruby, "-e", "$stdout.write(\"café\\n\")"],
        timeout: 5,
        echo_to: sink
      )

      expect(result.success?).to be(true)
      expect(result.output.force_encoding(Encoding::UTF_8)).to eq("café\n")
      expect(sink.string.dup.force_encoding(Encoding::UTF_8)).to eq("café\n")
    end

    it "supports terminal: true for exit status, timeout, and inherited streams" do
      exit_result = described_class.run(
        [RbConfig.ruby, "-e", "exit 3"],
        timeout: 5,
        terminal: true
      )
      expect(exit_result.exit_status).to eq(3)
      expect(exit_result.timed_out?).to be(false)
      expect(exit_result.success?).to be(false)
      expect(exit_result.output).to eq("")

      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      timeout_result = described_class.run(
        [RbConfig.ruby, "-e", "sleep 30"],
        timeout: 0.3,
        terminal: true
      )
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

      expect(timeout_result.timed_out?).to be(true)
      expect(timeout_result.success?).to be(false)
      expect(timeout_result.output).to eq("")
      expect(elapsed).to be < 4.0

      command_rb = File.expand_path("../../../../lib/sway/deploy/command.rb", __dir__.to_s)
      harness = <<~RUBY
        require_relative #{command_rb.inspect}
        res = Sway::Deploy::Command.run(
          [RbConfig.ruby, "-e", '$stdout.write("via-tty:" + $stdin.read)'],
          timeout: 5,
          terminal: true
        )
        exit(res.success? && res.output == "" ? 0 : 1)
      RUBY

      stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-e", harness, stdin_data: "prompt-input")
      expect(status.exitstatus).to eq(0), "stderr: #{stderr}"
      expect(stdout).to eq("via-tty:prompt-input")
    end

    it "supports terminal: true on an interactive PTY without stopping on SIGTTIN" do
      command_rb = File.expand_path("../../../../lib/sway/deploy/command.rb", __dir__.to_s)
      pty_driver = <<~RUBY
        require "pty"
        require_relative #{command_rb.inspect}

        master, slave = PTY.open
        pid = Process.fork do
          master.close
          Process.setsid
          File.open(slave.path, "r+") do |tty|
            $stdin.reopen(tty)
            $stdout.reopen(tty)
            $stderr.reopen(tty)
          end
          res = Sway::Deploy::Command.run(
            ["sh", "-c", "read line; echo GOT:$line"],
            timeout: 3,
            terminal: true
          )
          exit!(res.success? ? 0 : 1)
        end
        slave.close
        sleep 0.1
        master.write("secret\\n")
        out = +""
        begin
          loop do
            IO.select([master], nil, nil, 2) or break
            out << master.read_nonblock(1024)
          end
        rescue EOFError, Errno::EIO
          nil
        end
        master.close
        _, st = Process.waitpid2(pid)
        abort("child status \#{st.inspect}, out=\#{out.inspect}") unless st.success? && out.include?("GOT:secret")
      RUBY

      _stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-e", pty_driver)
      expect(status.exitstatus).to eq(0), "PTY driver failed: #{stderr}"
    end

    it "loads and runs under bare ruby without Rails" do
      command_rb = File.expand_path("../../../../lib/sway/deploy/command.rb", __dir__.to_s)
      bare_script = <<~RUBY
        require_relative #{command_rb.inspect}
        abort "Rails unexpectedly defined" if defined?(Rails)
        result = Sway::Deploy::Command.run(
          [RbConfig.ruby, "-e", 'puts "bare-ok"'],
          timeout: 5
        )
        abort "command failed: \#{result.inspect}" unless result.success? && result.output == "bare-ok\\n"
      RUBY

      _stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-e", bare_script)
      expect(status.exitstatus).to eq(0), "bare ruby failed: #{stderr}"
    end
  end
end
