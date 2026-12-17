#!/usr/bin/env bash
set -euo pipefail

cd "$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
. scripts/dev-api-env.sh

exec scripts/with-vault-env.sh APPLE_BUNDLE_ID -- expo "$@"
