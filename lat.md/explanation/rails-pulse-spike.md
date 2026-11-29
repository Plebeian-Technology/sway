---
lat:
  mode: explanation
---
# Rails Pulse spike

Rails Pulse is trialed as a spike to collect in-process request, SQL, and job timings on the Raspberry Pi under strict isolation from the main application. The spike's results determine whether collection remains or is removed.

Rails Pulse instruments requests, Active Record queries, and Active Job runs through subscribers and a background writer thread (`async = true`) in [[config/initializers/rails_pulse.rb]].

## Separate SQLite database

Rails Pulse writes to its own SQLite file under `storage/rails_pulse/` (`SWAY_RAILS_PULSE_DATABASE_NAME`) so a separate dashboard accessory can mount only that folder without touching the primary database.

`connects_to` points `RailsPulse` models at `rails_pulse` only when the current environment declares that entry in [[config/database.yml]], leaving `test` on a single database so test runs never open an extra file. Both `development` and `production` set `mmap_size: 0` alongside [[auxiliary-databases#The four SQLite databases|the other auxiliary databases]], set `migrations_paths: db/rails_pulse_migrate` so `db:migrate` skips `db/migrate`, and set `schema_dump: false` because `db/rails_pulse_schema.rb` loads through the gem's `db:prepare` hook. Because `db/rails_pulse_migrate/` holds only `.keep`, [[spec/config/auxiliary_databases_spec.rb]] explicitly exempts that path from requiring a `.rb` migration file.

## Off by default

Collection defaults to off via `rails_pulse_enabled` in [[lib/sway/settings/ops.rb]], and the test environment never collects regardless of environment variables.

[[config/initializers/rails_pulse.rb]] sets `config.enabled = !Rails.env.test? && Sway::Settings.ops.rails_pulse_enabled`, keeping `RAILS_PULSE_ENABLED` explicit and opt-in for any environment that turns collection on.

## No dashboard served from the app

The Rails web server serves no Rails Pulse routes or assets because `mount_dashboard` is `false` and `RailsPulse::Engine` is absent from [[config/routes.rb]].

Dashboard viewing runs in a separate accessory process outside the Rails web container, keeping dashboard queries, authentication, and assets isolated from user-facing traffic.

## What Rails Pulse does not capture or retain

Sensitive payloads and personal data are disabled or redacted at capture time, and outbound HTTP calls are not recorded at all.

The initializer disables `track_exceptions` (Sentry already reports errors, and Rails Pulse captures exceptions synchronously), `capture_actual_sql`, `capture_job_arguments`, and `capture_exception_params`. Because `track_jobs` is `true`, `job_run_collector.rb` still writes a failed job's `error_message` through `exception_message_sanitizer.rb` regardless of `track_exceptions`, and an error message can carry a resident's address or testimony text; `exception_message_filter` therefore replaces every message with `"[filtered]"`. For web requests, `request_collector.rb` stores only the normalized request path through `RoutePathNormalizer`, never the query string. Outbound HTTP is not recorded because the gem's `OperationSubscriber` subscribes only to `request.net_http` notifications and nothing in Sway emits them; no instrumentation is added for this spike.

## Bounded retention for the spike

`full_retention_period` is capped at `7.days` so telemetry storage stays bounded on the Pi's disk during the trial.

Leaving `async = true` keeps writes off the request thread on a bounded background queue.

## Maintenance jobs

`RailsPulse::SummaryJob` aggregates telemetry hourly for the dashboard, and `RailsPulse::CleanupJob` enforces the `7.days` retention window daily through [[config/recurring.yml]].

The standalone dashboard accessory serves views without running Active Job workers, so the app schedules both jobs on the `background` queue in `development` and `production`. When `rails_pulse_enabled` is `false`, both jobs run against an empty Rails Pulse database without side effects, avoiding environment guards in [[config/recurring.yml]].
