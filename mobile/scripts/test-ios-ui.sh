#!/usr/bin/env bash
# @lat: [[run-ios-ui-tests#Running the iOS XCUITest suite]]
# Usage: test-ios-ui.sh [--prebuild] [xcodebuild test args...]
set -euo pipefail

cd "$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"

unset SENTRY_DSN_MOBILE SENTRY_AUTH_TOKEN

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
            const parseIosVersion = (runtime) => {
                const match = /(?:^|\.)iOS-(\d+)(?:-(\d+))?(?:-(\d+))?/.exec(runtime);
                if (!match) return null;
                return {
                    major: Number(match[1]),
                    minor: Number(match[2] ?? 0),
                    patch: Number(match[3] ?? 0),
                };
            };
            const candidates = Object.entries(data.devices || {}).flatMap(([runtime, list]) => {
                const version = parseIosVersion(runtime);
                if (!version || !Array.isArray(list)) return [];
                return list
                    .filter((d) => d.isAvailable && /iPhone/.test(d.name))
                    .map((device) => ({
                        device,
                        version,
                        isDuo: /iPhone Duo/i.test(device.name),
                    }));
            });
            const nonDuo = candidates.filter((c) => !c.isDuo);
            const pool = nonDuo.length > 0 ? nonDuo : candidates;
            const under27 = pool.filter((c) => c.version.major < 27);
            const tier = (under27.length > 0 ? under27 : pool).sort(
                (a, b) =>
                    b.version.major - a.version.major ||
                    b.version.minor - a.version.minor ||
                    b.version.patch - a.version.patch,
            );
            const booted = tier.find((c) => c.device.state === "Booted");
            const picked = booted || tier[0];
            if (picked) process.stdout.write(picked.device.udid);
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
