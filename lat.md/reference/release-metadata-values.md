---
lat:
  mode: reference
---

# Release metadata values

`Sway::Release` exposes four canonical values describing the running deploy:

| Value          | Meaning                                                      |
| -------------- | ------------------------------------------------------------- |
| `version`      | Integer, equal to the `release-N` tag number (auto-increment) |
| `sha`          | Full commit SHA of `HEAD` at build time (this release)        |
| `previous_sha` | Commit SHA the prior `release-N` tag pointed at                |
| `deployed_at`  | UTC build/deploy timestamp                                    |

## Where the values come from

[[lib/sway/deploy/release_metadata.rb#ReleaseMetadata|Sway::Deploy::ReleaseMetadata]] computes all four values and `SWAY_UNCOMMITTED_DIGEST` before the image is built, threading them through `config/deploy.yml` `builder.args` into the Dockerfile as `ENV`.

- The running app reads them from `ENV` without needing `.git` in the final image. After a successful production build deploy, [[lib/sway/deploy/release_tag.rb#ReleaseTag|Sway::Deploy::ReleaseTag]] creates annotated tag `release-<version>` with message `Release <version> — <deployed_at> — <sha>` and pushes it to `origin`, keeping `version` monotonic across deploys.

## Per-environment behavior

Differences in commit SHA resolution and metadata provenance across production, test, and development.

- **Production** — `ENV` is always set by the build pipeline. `sha` never
  falls back to a live `git` read, because there is no `.git` in the image.
- **Development** — `ENV` is unset, so `sha` falls back to a guarded live
  `git rev-parse HEAD` read. The fallback never raises; it returns `nil` if
  `git` or the repository is unavailable.
- **Test** — `SWAY_RELEASE_SHA` is pinned in `config/environments/test.rb`,
  so specs never shell out to `git` and never depend on whatever commit
  happens to be checked out.
