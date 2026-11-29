---
lat:
  mode: reference
---

# Deploy command runner

[[lib/sway/deploy/command.rb#Command|Sway::Deploy::Command]] runs external deploy commands with an explicit monotonic deadline, merged stdout and stderr capture, live output echoing, and process-group termination in plain Ruby without Rails.

## Command invocation

[[lib/sway/deploy/command.rb#Command#run|Sway::Deploy::Command.run]] executes `argv` via `Kernel.spawn` with `[argv[0], argv[0]]` so even a single-element array bypasses `/bin/sh`.

| Parameter | Type | Default | Contract |
|---|---|---|---|
| `argv` | `Array[String]` | required | Non-empty argument array passed directly to `execve`. |
| `timeout:` | `Numeric` | required | Monotonic deadline in seconds (`>= 0`). |
| `stdin:` | `String?` | `nil` | Bytes streamed non-blockingly over a pipe before closing child stdin; `File::NULL` when empty or `nil`. |
| `env:` | `Hash[String, String?]` | `{}` | Extra environment entries merged for the child only. |
| `chdir:` | `String?` | `nil` | Optional working directory for the child process. |
| `echo_to:` | `_EchoTarget?` | `nil` | Live stream target receiving chunks as they arrive while output accumulates. |
| `terminal:` | `bool` | `false` | Inherits `$stdin`, `$stdout`, and `$stderr` directly without capturing output. |

## Result

[[lib/sway/deploy/command.rb#Result|Sway::Deploy::Command::Result]] carries the exit status, timeout flag, and captured output from one command run.

| Attribute or predicate | Type | Contract |
|---|---|---|
| `exit_status` | `Integer?` | Child exit code (`0..255`), or `nil` when killed by a signal. |
| `timed_out` / `timed_out?` | `bool` | `true` when the monotonic deadline expired before completion. |
| `output` | `String` | Merged stdout and stderr bytes tagged with external encoding; `""` in terminal mode. |
| `success?` | `bool` | `true` only when `!timed_out && exit_status == 0`. |

## Process-group cleanup

On timeout, `Sway::Deploy::Command` drains readable pipe bytes, signals `TERM` to the group (`-pid`), polls up to `TERM_GRACE_SECONDS` (`0.5`s), escalates to `KILL` if members remain, and bounds final reaping to `KILL_REAP_SECONDS` (`1.0`s).

- `reap_group_zombies` calls `Process.waitpid2(-pid, Process::WNOHANG)` after reaping the direct child so reparented grandchild zombies under PID 1 in containers are reaped before checking `Process.kill(0, -pid)`.
- All parent pipe ends (`out_write`, `in_read`, `in_write`, `out_read`) close in `ensure`, so a descendant holding the pipe never blocks capture past the deadline.

## Terminal mode

When `terminal: true`, `stdin:` and `echo_to:` raise `ArgumentError` and output stays `""`.

- When `$stdin.tty?` is `false`, the child spawns with `pgroup: true` and timeouts signal `-pid`.
- When `$stdin.tty?` is `true`, the child stays in the foreground process group so interactive prompts such as `ssh -t` with `sudo` avoid `SIGTTIN` and `SIGTTOU` stops, and timeouts signal `pid` directly.
