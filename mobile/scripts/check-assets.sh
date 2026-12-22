#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
required=(
    icon.png
    adaptive-icon.png
    notification-icon.png
    splash-icon.png
    sway-logo.png
    flags/baltimore-maryland-united_states.png
    fonts/MozillaHeadline-SemiBold.ttf
    fonts/MozillaText-Regular.ttf
    fonts/MozillaText-SemiBold.ttf
    fonts/OpenSans-Light.ttf
    fonts/OpenSans-Regular.ttf
    fonts/OpenSans-SemiBold.ttf
)
missing=()
for name in "${required[@]}"; do
    [[ -f "assets/$name" && -s "assets/$name" ]] || missing+=("$name")
done
if ((${#missing[@]})); then
    echo "Restore local artwork under mobile/assets (see mobile/README.md):" >&2
    printf '  %s\n' "${missing[@]}" >&2
    exit 1
fi
