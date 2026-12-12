#!/bin/sh
# @lat: [[legislation-proxy#Route legislation requests through Mullvad]]
set -eu
: "${SWAY_MULLVAD_EXIT_NODE:?missing exit node}"

if [ "${1:-}" = forward ]; then
    status=$(timeout 3 tailscale status --json --peers=false </dev/null)
    printf '%s\n' "$status" | awk -v ip="$SWAY_MULLVAD_EXIT_NODE" '
        /^  "BackendState": "Running",/ { running = 1 }
        /^  "ExitNodeStatus": \{$/ { in_exit = 1 }
        /^  \}/ { in_exit = 0 }
        in_exit && /^    "Online": true,/ { online = 1 }
        in_exit && ($1 == "\"" ip "/32\"" || $1 == "\"" ip "/32\",") { selected = 1 }
        END { exit !(running && online && selected) }
    '
    exec nc 127.0.0.1 8081
fi

(
    until tailscale status >/dev/null 2>&1 && tailscale set --shields-up --exit-node="$SWAY_MULLVAD_EXIT_NODE"; do
        sleep 10
    done
    exec nc -lk -p 8080 -e sh "$0" forward
) &
exec tailscaled --tun=userspace-networking --statedir=/var/lib/tailscale --outbound-http-proxy-listen=127.0.0.1:8081
