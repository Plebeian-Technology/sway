#!/usr/bin/env bash
# @lat: [[verification-gates#The frontend test bundle a spec run reads]]

set -u

runs_rspec=0
set -f
for arg in "$@"; do
    for word in $arg; do
        case "$word" in
            rspec | */rspec) runs_rspec=1 ;;
        esac
    done
done
set +f

if [ "$runs_rspec" = "1" ]; then
    # @lat: [[verification-gates#The frontend test bundle a spec run reads]]
    if [ -z "${SWAY_VITE_BUILD_DIR:-}" ]; then
        SWAY_VITE_BUILD_DIR="vite-test/run-adhoc-${HOSTNAME:-$$}"
        export SWAY_VITE_BUILD_DIR
    fi
    /app/scripts/dip/vite-test-build.sh ensure || exit $?
fi

if [ "$#" -eq 0 ]; then
    exec /bin/bash
fi

exec "$@"
