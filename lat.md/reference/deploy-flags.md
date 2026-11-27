---
lat:
  mode: reference
---

# Deploy flags

[[lib/sway/deploy/arguments.rb#Arguments|Sway::Deploy::Arguments]] parses deploy CLI flags and emits shell-escaped variable assignments through [[scripts/deploy/arguments.rb]] without booting Rails.

## Flags and defaults

[[lib/sway/deploy/arguments.rb#Arguments#parse|Sway::Deploy::Arguments.parse]] walks arguments left to right without mutating `argv` and maps each flag to a [[lib/sway/deploy/arguments.rb#Result|Result]] field.

| Flag | Result attribute | Default | Contract |
|---|---|---|---|
| `--target <name>`, `--target=<name>` | `target` | `""` | Practice deploy target name; missing or empty value raises `ParseError`. |
| `--skip-file-upload`, `--skip-file-uploads` | `skip_file_uploads` (`skip_file_uploads?`) | `false` (`0`) | Skips uploading map and seed files to cloud storage. |
| `--no-build` | `no_build` (`no_build?`) | `false` (`0`) | Deploys the existing image for the current commit without building or tagging. |
| `--initial-deploy`, `--initial-deploy=1\|true\|0\|false` | `initial_deploy` (`initial_deploy?`) | `false` (`0`) | Runs first-time deploy steps; values outside `1`, `true`, `0`, `false` raise `ParseError`. |
| `--preflight-only` | `preflight_only` (`preflight_only?`) | `false` (`0`) | Stops after preflight checks. |
| `--skip-preflight` | `skip_preflight` (`skip_preflight?`) | `false` (`0`) | Skips preflight checks. |
| `-h`, `--help` | `help` (`help?`) | `false` | Returns immediately with `help: true` without validating trailing arguments. |

## Shell assignments

[[lib/sway/deploy/arguments.rb#Result#to_shell_assignments|Result#to_shell_assignments]] formats six shell-safe lines using `Shellwords.escape` on `target` and `1` or `0` for boolean flags.

| Shell variable | Source attribute | Default output |
|---|---|---|
| `TARGET` | `target` | `TARGET=''` |
| `SKIP_FILE_UPLOADS` | `skip_file_uploads` | `SKIP_FILE_UPLOADS=0` |
| `NO_BUILD` | `no_build` | `NO_BUILD=0` |
| `INITIAL_DEPLOY` | `initial_deploy` | `INITIAL_DEPLOY=0` |
| `PREFLIGHT_ONLY` | `preflight_only` | `PREFLIGHT_ONLY=0` |
| `SKIP_PREFLIGHT` | `skip_preflight` | `SKIP_PREFLIGHT=0` |

## Entry point exit codes and errors

[[scripts/deploy/arguments.rb]] routes parsed assignments, usage text, and [[lib/sway/deploy/arguments.rb#ParseError|ParseError]] messages across exit codes `0`, `1`, and `10` (`HELP_EXIT_CODE`).

| Exit code | Condition | `stdout` | `stderr` |
|---|---|---|---|
| `0` | Arguments parsed without `-h` or `--help` | Six `KEY=VALUE` assignment lines | Empty |
| `1` | Missing or empty `--target`, invalid `--initial-deploy=` value | Empty | `deploy.sh:` error line |
| `1` | Any unrecognized argument | Empty | `deploy.sh: unknown argument '<arg>'`, blank line, `USAGE` |
| `10` | `-h` or `--help` (`HELP_EXIT_CODE`) | Full `USAGE` text | Empty |
