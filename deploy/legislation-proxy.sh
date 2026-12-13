#!/bin/sh
# @lat: [[legislation-proxy#Route legislation requests through Tailscale]]
set -eu
: "${SWAY_MULLVAD_EXIT_NODE:?missing exit node}"

rm -f /tmp/verified-exit /tmp/verified-exit.metrics
SWAY_PROXY_STARTED_AT=$(date +%s)
export SWAY_PROXY_STARTED_AT
(
    until tailscale status >/dev/null 2>&1 && tailscale set --shields-up --accept-routes=false --exit-node="$SWAY_MULLVAD_EXIT_NODE"; do
        sleep 10
    done
    exec nc -lk -p 8080 -e ruby /usr/local/bin/guard.rb
) &
exec tailscaled --tun=userspace-networking --statedir=/var/lib/tailscale --outbound-http-proxy-listen=127.0.0.1:8081
