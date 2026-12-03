#!/usr/bin/env bash
# @lat: [[run-ios-ui-tests#Running the iOS XCUITest suite]]
# Usage: test-ios-ui.sh [--prebuild] [xcodebuild test args...]
set -euo pipefail

cd "$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"

force_prebuild=0
if [ "${1:-}" = "--prebuild" ]; then
    force_prebuild=1
    shift
fi

if [ "$force_prebuild" = "1" ] || [ ! -d ios/Sway.xcworkspace ]; then
    echo "test-ios-ui: prebuilding mobile/ios/..." >&2
    pnpm run clean:ios
else
    scripts/xcode-node-env.sh
fi

destination="${IOS_SIMULATOR_DESTINATION:-}"
if [ -z "$destination" ]; then
    udid="$(
        node -e '
            const { execFileSync } = require("child_process");
            const raw = execFileSync("xcrun", ["simctl", "list", "devices", "available", "-j"], { encoding: "utf8" });
            const data = JSON.parse(raw);
            const devices = Object.entries(data.devices || {})
                .filter(([runtime]) => runtime.includes("iOS"))
                .sort(([a], [b]) => b.localeCompare(a))
                .flatMap(([, list]) => list)
                .filter((d) => d.isAvailable && /iPhone/.test(d.name));
            const booted = devices.find((d) => d.state === "Booted");
            const picked = booted || devices[0];
            if (picked) process.stdout.write(picked.udid);
        '
    )"
    if [ -z "$udid" ]; then
        echo "test-ios-ui: no available iPhone simulator found. Set IOS_SIMULATOR_DESTINATION." >&2
        exit 1
    fi
    destination="platform=iOS Simulator,id=$udid"
fi

echo "test-ios-ui: running SwayUITests on $destination" >&2
exec env SWAY_UITEST_EMBEDDED_BUNDLE=1 xcodebuild test \
    -workspace ios/Sway.xcworkspace \
    -scheme Sway \
    -configuration Debug \
    -destination "$destination" \
    "$@"
