#!/usr/bin/env bash
# @lat: [[mobile-expo-config#Deployment identifiers come from the environment#The simulator build uses the dev tunnel when one is configured]]
# Usage: run-ios.sh [expo run:ios options...]
set -euo pipefail

cd "$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"

tunnel_host="${EXPO_PUBLIC_DEV_TUNNEL_HOST:-}"
if [ -z "$tunnel_host" ]; then
    tunnel_host="$(
        . ../deploy/config/load.sh
        sway_load_config
        printf '%s' "${DEV_TUNNEL_HOST:-}"
    )"
fi

if [ -n "$tunnel_host" ]; then
    export EXPO_PUBLIC_DEV_TUNNEL_HOST="$tunnel_host"
    export EXPO_PUBLIC_API_URL="${EXPO_PUBLIC_API_URL:-https://$tunnel_host}"
else
    echo "run-ios: no DEV_TUNNEL_HOST in deploy/config/sway.env; using https://localhost:3333, where passkeys cannot work." >&2
    export EXPO_PUBLIC_API_URL="${EXPO_PUBLIC_API_URL:-https://localhost:3333}"
fi

entitlements="ios/Sway/Sway.entitlements"
if [ -n "$tunnel_host" ] && {
    ! grep -Fq -- "<string>webcredentials:${tunnel_host}?mode=developer</string>" "$entitlements" 2>/dev/null ||
    ! grep -Fq -- "<string>applinks:${tunnel_host}?mode=developer</string>" "$entitlements" 2>/dev/null
}; then
    echo "run-ios: refreshing iOS entitlements for $tunnel_host" >&2
    scripts/with-vault-env.sh APPLE_BUNDLE_ID -- expo prebuild --platform ios --no-install
fi

scripts/xcode-node-env.sh
echo "run-ios: API at $EXPO_PUBLIC_API_URL" >&2
exec scripts/with-vault-env.sh APPLE_BUNDLE_ID -- expo run:ios "$@"
