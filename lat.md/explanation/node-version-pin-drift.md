---
lat:
  mode: explanation
---

# Why the Node version pins must agree exactly

Two files in the repo root name the Node version this project runs on (`mise.toml` and `.node-version`), and two live under `mobile/` (`mobile/.node-version` and `mobile/.nvmrc`). The development and production Dockerfiles use the same version.

## Which file answers depends on the tool

`mise` reads `mise.toml` — and so does every `mise exec` and every mise-managed shell.

`nvm`, `fnm`, and GitHub's `setup-node` action read `.node-version`. While `mise.toml` said `"lts"` and `.node-version` said `v24.19.0`, the two named different interpreters, so a test could pass for one person and fail for another with nothing in the code different. `mise which node` resolved to a different version than `.node-version` asked for, and a Vitest run went through the first.

`mobile/.node-version` is a third file, and it went unread by anything at all: it drifted to 24.18.0 while the root moved to 24.19.0, and the mobile CI lane ran a floating major 22. `mobile-test.yml` now reads `mobile/.node-version`. `mobile/.nvmrc` is a fourth file, read by `eas build --local` when `mobile/eas.json` omits a `node` key; when it drifted behind the system Node, local EAS builds warned that the `eas.json` Node version did not match the installed interpreter. Both mobile pin files are checked alongside the root pins.

[[vitest.config.ts]] disables Node 26’s built-in Web Storage in test workers so jsdom supplies the browser storage APIs. Node’s file-backed storage can otherwise leave tests without a working localStorage object. [[.github/workflows/rspec.yml]] also includes [[.node-version]] in the Vite cache key so an older runtime’s bundle cannot survive a change of interpreter.

## Neither may be a moving alias

`"lts"`, `"latest"`, and a bare major all resolve to whatever is current on the day, so the gap between the files widens on its own — and the next widening can cross a major version, where the failure stops being cosmetic.

A version the check accepts is one somebody chose, matched with `\A\d+\.\d+\.\d+\z`.

## Why Ruby and Python are not covered by the same check

The `ruby` and `python` entries in `mise.toml` are deliberately not covered.

Ruby is pinned by `.ruby-version` and read by rbenv, which is a separate arrangement with its own history (the CI runner carries an `RBENV_VERSION` that outranks the file); Python has no second file to disagree with.

## Why every workflow reads a pin file instead of writing the version inline

A workflow that writes the version inline is invisible to a pin-agreement check, which is how the mobile lane sat on major 22 unnoticed.

`spec/config/node_version_pin_spec.rb` also asserts no `.github/workflows/*.yml` file writes `node-version:` inline — every workflow has to read one of the pin files, so there is nothing to keep in step by hand.
