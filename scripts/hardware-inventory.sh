#!/usr/bin/env bash
set -euo pipefail
umask 077

# @lat: [[pi-inventory#Collect Raspberry Pi hardware reports]]
directory="$(cd "$(dirname "$0")/.." && pwd)/tmp/hardware"
mkdir -p "$directory"
if [[ $# == 0 ]]; then
    if [[ ! -r "$directory/targets" ]]; then
        echo "Supply user@alias arguments or list them in $directory/targets" >&2
        exit 2
    fi
    while IFS= read -r target || [[ -n "$target" ]]; do
        [[ -z "$target" ]] || set -- "$@" "$target"
    done < "$directory/targets"
fi
if [[ $# == 0 ]]; then
    echo "No inventory targets supplied" >&2
    exit 2
fi

collect_report() {
    ssh -T -a -x -o ClearAllForwardings=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=10 \
        -o ServerAliveInterval=10 -o ServerAliveCountMax=2 "$1" bash -s <<'REMOTE'
set -euo pipefail
export LC_ALL=C
date -u
printf 'Model: '
tr -d '\000' < /proc/device-tree/model
printf '\n'
grep '^PRETTY_NAME=' /etc/os-release
printf 'Kernel: '
uname -rm
printf 'Userspace bits: '
getconf LONG_BIT
if command -v dpkg >/dev/null; then
    printf 'Package architecture: '
    dpkg --print-architecture
fi
lscpu | grep -E '^(CPU\(s\)|Model name|CPU (max |min )?MHz):'
free -h
awk '{print "Load (1/5/15 min):", $1, $2, $3}' /proc/loadavg
lsblk -o KNAME,SIZE,TYPE,FSTYPE,ROTA,TRAN
echo 'Root filesystem'
df -h --output=fstype,size,used,avail,pcent /
echo 'Local filesystems'
df -hl --output=fstype,size,used,avail,pcent -x tmpfs -x devtmpfs
if command -v vcgencmd >/dev/null; then
    vcgencmd measure_temp || echo 'Temperature unavailable'
    vcgencmd get_throttled || echo 'Throttling unavailable'
fi
if command -v docker >/dev/null; then docker --version || echo 'Docker version unavailable'; fi
REMOTE
}

status=0
temporary=
trap 'if [[ -n "$temporary" ]]; then rm -f "$temporary"; fi' EXIT
for target in "$@"; do
    if [[ ! "$target" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_-]*@[a-zA-Z0-9][a-zA-Z0-9._-]*$ ]]; then
        echo "Expected user@alias" >&2
        status=1
        continue
    fi
    report="$directory/${target#*@}.txt"
    temporary=$(mktemp "$directory/.inventory.XXXXXX")
    if collect_report "$target" > "$temporary" && [[ -s "$temporary" ]]; then
        mv -f "$temporary" "$report"
        echo "Saved $report"
    else
        rm -f "$temporary"
        echo "Inventory failed for $target" >&2
        status=1
    fi
    temporary=
done
exit "$status"
