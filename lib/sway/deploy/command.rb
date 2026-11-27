# frozen_string_literal: true

module Sway
  module Deploy
    # @lat: [[deploy-command-runner]]
    class Command
      CHUNK_BYTES = 65_536
      TERM_GRACE_SECONDS = 0.5
      KILL_REAP_SECONDS = 1.0
      POLL_INTERVAL_SECONDS = 0.01

      # @lat: [[deploy-command-runner#Result]]
      class Result
        attr_reader :exit_status, :timed_out, :output

        def initialize(exit_status:, timed_out:, output:)
          @exit_status = exit_status
          @timed_out = timed_out
          @output = output
        end

        def timed_out?
          @timed_out
        end

        def success?
          !@timed_out && @exit_status == 0
        end
      end

      def self.run(
        argv,
        timeout:,
        stdin: nil,
        env: {},
        chdir: nil,
        echo_to: nil,
        terminal: false
      )
        new(
          argv,
          timeout: timeout,
          stdin: stdin,
          env: env,
          chdir: chdir,
          echo_to: echo_to,
          terminal: terminal
        ).run
      end

      def initialize(argv, timeout:, stdin:, env:, chdir:, echo_to:, terminal:)
        raise ArgumentError, "argv must be an Array" unless argv.is_a?(Array)
        raise ArgumentError, "argv must not be empty" if argv.empty?
        raise ArgumentError, "timeout must be a non-negative Numeric" unless timeout.is_a?(Numeric) && timeout >= 0
        raise ArgumentError, "stdin cannot be used with terminal: true" if terminal && !stdin.nil?
        raise ArgumentError, "echo_to cannot be used with terminal: true" if terminal && !echo_to.nil?

        @argv = argv.map(&:to_s)
        @timeout = timeout
        @stdin = stdin
        @env = env
        @chdir = chdir
        @echo_to = echo_to
        @terminal = terminal
      end

      def run
        @terminal ? run_terminal : run_captured
      end

      private_class_method :new

      private

      def run_terminal
        # @lat: [[deploy-command-runner#Terminal mode]]
        use_pgroup = !$stdin.tty?
        pid = spawn_child(in_fd: $stdin, out_fd: $stdout, err_fd: $stderr, pgroup: use_pgroup)
        deadline = monotonic_now + @timeout
        status = await_child_exit(pid, deadline)

        if status
          reap_group_zombies(pid, status) if use_pgroup
          return Result.new(exit_status: status.exitstatus, timed_out: false, output: "")
        end

        final_status = terminate_process(pid, use_pgroup: use_pgroup, out_read: nil, buffer: nil)
        Result.new(exit_status: final_status&.exitstatus, timed_out: true, output: "")
      end

      def run_captured
        out_read = nil #: IO?
        out_write = nil #: IO?
        in_read = nil #: IO?
        in_write = nil #: IO?

        begin
          out_read, out_write = IO.pipe
          out_encoding = out_read.external_encoding || Encoding.default_external
          stdin_bytes = (@stdin || "").b
          in_read, in_write = IO.pipe unless stdin_bytes.empty?

          pid = spawn_child(
            in_fd: in_read || File::NULL,
            out_fd: out_write,
            err_fd: out_write,
            pgroup: true
          )
          out_write.close
          in_read&.close

          drain_and_wait(pid, out_read, out_encoding, in_write, stdin_bytes)
        ensure
          close_if_open(out_write)
          close_if_open(in_read)
          close_if_open(in_write)
          close_if_open(out_read)
        end
      end

      def drain_and_wait(pid, out_read, out_encoding, in_write, stdin_bytes)
        deadline = monotonic_now + @timeout
        buffer = +"".b
        out_eof = false
        stdin_offset = 0

        while !out_eof || open_io?(in_write)
          wait = remaining(deadline)
          break if wait <= 0.0

          read_ios = out_eof ? [] : [out_read] #: Array[IO]
          write_ios = (in_write && !in_write.closed?) ? [in_write] : [] #: Array[IO]
          ready = IO.select(read_ios, write_ios, nil, wait)
          break if ready.nil?

          ready_read, ready_write = ready
          if in_write && ready_write.include?(in_write)
            stdin_offset = write_stdin_chunk(in_write, stdin_bytes, stdin_offset)
          end
          if ready_read.include?(out_read)
            out_eof = read_output_chunk(out_read, buffer)
          end
        end

        if out_eof
          status = await_child_exit(pid, deadline)
          if status
            reap_group_zombies(pid, status)
            return Result.new(
              exit_status: status.exitstatus,
              timed_out: false,
              output: buffer.force_encoding(out_encoding)
            )
          end
        end

        drain_nonblock(out_read, buffer) unless out_eof
        final_status = terminate_process(pid, use_pgroup: true, out_read: out_read, buffer: buffer)
        Result.new(
          exit_status: final_status&.exitstatus,
          timed_out: true,
          output: buffer.force_encoding(out_encoding)
        )
      end

      def spawn_child(in_fd:, out_fd:, err_fd:, pgroup:)
        executable = @argv.fetch(0)
        command_pair = [executable, executable] #: [String, String]
        args = @argv.drop(1)
        chdir = @chdir

        if pgroup && chdir
          Kernel.spawn(@env, command_pair, *args, pgroup: true, in: in_fd, out: out_fd, err: err_fd, chdir: chdir)
        elsif pgroup
          Kernel.spawn(@env, command_pair, *args, pgroup: true, in: in_fd, out: out_fd, err: err_fd)
        elsif chdir
          Kernel.spawn(@env, command_pair, *args, in: in_fd, out: out_fd, err: err_fd, chdir: chdir)
        else
          Kernel.spawn(@env, command_pair, *args, in: in_fd, out: out_fd, err: err_fd)
        end
      end

      def write_stdin_chunk(in_write, stdin_bytes, offset)
        if offset >= stdin_bytes.bytesize
          close_if_open(in_write)
          return offset
        end

        slice = stdin_bytes.byteslice(offset, CHUNK_BYTES)
        unless slice
          close_if_open(in_write)
          return offset
        end

        written = in_write.write_nonblock(slice, exception: false)
        return offset unless written.is_a?(Integer)

        next_offset = offset + written
        close_if_open(in_write) if next_offset >= stdin_bytes.bytesize
        next_offset
      rescue Errno::EPIPE, IOError
        close_if_open(in_write)
        offset
      end

      def read_output_chunk(out_read, buffer)
        chunk = out_read.read_nonblock(CHUNK_BYTES, exception: false)
        case chunk
        when :wait_readable
          false
        when nil
          close_if_open(out_read)
          true
        else
          buffer << chunk
          write_echo(chunk)
          false
        end
      rescue IOError, Errno::ECONNRESET
        close_if_open(out_read)
        true
      end

      def drain_nonblock(out_read, buffer)
        return if out_read.closed?

        loop do
          chunk = out_read.read_nonblock(CHUNK_BYTES, exception: false)
          case chunk
          when :wait_readable
            break
          when nil
            close_if_open(out_read)
            break
          else
            buffer << chunk
            write_echo(chunk)
          end
        end
      rescue IOError, Errno::ECONNRESET
        close_if_open(out_read)
      end

      def write_echo(chunk)
        target = @echo_to
        return unless target

        if target.is_a?(IO)
          encoding = target.external_encoding || Encoding.default_external
          target.write(chunk.dup.force_encoding(encoding))
          target.flush
        else
          target.write(chunk)
        end
      end

      def await_child_exit(pid, deadline)
        loop do
          status = reap_direct_child(pid)
          return status if status

          wait = remaining(deadline)
          return nil if wait <= 0.0

          sleep([POLL_INTERVAL_SECONDS, wait].min)
        end
      end

      def terminate_process(pid, use_pgroup:, out_read:, buffer:)
        status = reap_direct_child(pid)
        status = reap_group_zombies(pid, status) if use_pgroup

        if target_alive?(pid, use_pgroup: use_pgroup, status: status)
          signal_target("TERM", pid, use_pgroup: use_pgroup)
          status = wait_for_termination(
            pid,
            grace_seconds: TERM_GRACE_SECONDS,
            use_pgroup: use_pgroup,
            out_read: out_read,
            buffer: buffer,
            status: status
          )
        end

        if target_alive?(pid, use_pgroup: use_pgroup, status: status)
          signal_target("KILL", pid, use_pgroup: use_pgroup)
          status = wait_for_termination(
            pid,
            grace_seconds: KILL_REAP_SECONDS,
            use_pgroup: use_pgroup,
            out_read: out_read,
            buffer: buffer,
            status: status
          )
        end

        drain_nonblock(out_read, buffer) if out_read && buffer
        status
      end

      def wait_for_termination(pid, grace_seconds:, use_pgroup:, out_read:, buffer:, status:)
        grace_deadline = monotonic_now + grace_seconds
        loop do
          drain_nonblock(out_read, buffer) if out_read && buffer
          status ||= reap_direct_child(pid)
          status = reap_group_zombies(pid, status) if use_pgroup
          break unless target_alive?(pid, use_pgroup: use_pgroup, status: status)

          wait = remaining(grace_deadline)
          break if wait <= 0.0

          sleep([POLL_INTERVAL_SECONDS, wait].min)
        end
        status
      end

      def target_alive?(pid, use_pgroup:, status:)
        if use_pgroup
          group_alive?(pid)
        else
          status.nil? && process_alive?(pid)
        end
      end

      def group_alive?(pid)
        Process.kill(0, -pid)
        true
      rescue Errno::ESRCH
        false
      rescue Errno::EPERM
        true
      end

      def process_alive?(pid)
        Process.kill(0, pid)
        true
      rescue Errno::ESRCH
        false
      rescue Errno::EPERM
        true
      end

      def signal_target(signal, pid, use_pgroup:)
        target = use_pgroup ? -pid : pid
        Process.kill(signal, target)
      rescue Errno::ESRCH, Errno::EPERM
        nil
      end

      def reap_direct_child(pid)
        result = Process.waitpid2(pid, Process::WNOHANG) #: [Integer, Process::Status]?
        result&.last
      rescue Errno::ECHILD
        nil
      end

      # @lat: [[deploy-command-runner#Process-group cleanup]]
      def reap_group_zombies(pid, status)
        loop do
          result = Process.waitpid2(-pid, Process::WNOHANG) #: [Integer, Process::Status]?
          break unless result

          reaped_pid, reaped_status = result
          status ||= reaped_status if reaped_pid == pid
        end
        status
      rescue Errno::ECHILD
        status
      end

      def monotonic_now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end

      def remaining(deadline)
        rem = deadline - monotonic_now
        rem.positive? ? rem : 0.0
      end

      def open_io?(io)
        !io.nil? && !io.closed?
      end

      def close_if_open(io)
        io.close if io && !io.closed?
      rescue IOError
        nil
      end
    end
  end
end
