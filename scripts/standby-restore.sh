#!/usr/bin/env bash
#
# Keep a second, up-to-date copy of Sway's production database on the standby host.
# THIS RUNS ON THE STANDBY HOST, not on your workstation.
#
#   ./standby-restore.sh run            # fetch a copy right now
#   ./standby-restore.sh status         # when it last worked, and how long it took
#   ./standby-restore.sh check          # what it would do, and whether the run
#                                       # account can write where it must
#
#   ./standby-restore.sh drill          # isolated private restore
set +x
set -euo pipefail
umask 077
unset DOCKER_CONTEXT DOCKER_TLS_VERIFY DOCKER_CERT_PATH
export DOCKER_HOST=unix:///var/run/docker.sock

SERVICE_NAME="sway-standby-restore"
INSTALLED_AT="/usr/local/sbin/${SERVICE_NAME}"
UNIT_DIR="/etc/systemd/system"
DEFAULTS_FILE="/etc/default/${SERVICE_NAME}"

say()  { printf '%s\n' "$*"; }
step() { printf '\n== %s ==\n' "$*"; }
fail() { printf '%s: %s\n' "$SERVICE_NAME" "$*" >&2; exit 1; }

# The full path to this file, which is the form sudo needs.
# @lat: [[standby-restore#Installing from an account that cannot sudo]]
this_file() { readlink -f "${BASH_SOURCE[0]}" 2>/dev/null || printf '%s' "$0"; }

# The installed writer target takes precedence.
if [[ "${1:-}" != drill && "${1:-}" != install && -r "$DEFAULTS_FILE" ]]; then
    unset SWAY_LITESTREAM_TARGET_ID
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line#"${line%%[![:space:]]*}"}"
        case "$line" in "" | "#"*) continue ;; esac
        name="${line%%=*}"
        [[ "$name" == "$line" ]] && continue
        case "$name" in
            SWAY_STANDBY_DIR|SWAY_STANDBY_MOUNT|SWAY_STANDBY_USER|SWAY_REPLICA_URL|SWAY_LITESTREAM_TARGET_ID|SWAY_S3_ENDPOINT|SWAY_S3_CA_FILE|SWAY_S3_CREDENTIALS_FILE) ;;
            *) fail "unsupported installed settings; preserve the current installation" ;;
        esac
        [[ -z "${!name:-}" ]] && export "$name=${line#*=}"
    done < "$DEFAULTS_FILE"
fi

# Stops with every missing name listed, rather than one per attempt.
need() {
    local name missing=()

    for name in "$@"; do
        [[ -z "${!name:-}" ]] && missing+=("$name")
    done
    [[ ${#missing[@]} -eq 0 ]] && return 0

    {
        echo
        echo "${SERVICE_NAME} does not know these values:"
        echo
        printf '  %s\n' "${missing[@]}"
        echo
        echo "They are looked for in the environment, then in ${DEFAULTS_FILE}."
        echo "Nothing is guessed."
        echo
        echo "'install' writes that file from whatever is set when you run it:"
        echo
        echo "    SWAY_STANDBY_DIR=... SWAY_STANDBY_MOUNT=... \\"
        echo "    SWAY_REPLICA_URL=... SWAY_S3_CREDENTIALS_FILE=... SWAY_S3_CA_FILE=... SWAY_S3_ENDPOINT=... SWAY_LITESTREAM_TARGET_ID=... \\"
        echo "    sudo $(this_file) install"
        echo
        echo "Naming the values inline, and giving sudo the full path, works from"
        echo "any account that can sudo — including one that cannot read this file."
        echo
        echo "The matching values live in deploy/config/sway.env in the Sway"
        echo "repository, on the machine you deploy from."
        echo
    } >&2

    exit 1
}

# Usage text must still print for someone who has set nothing at all.
case "${1:-}" in
    run | status | check | install)
        need SWAY_STANDBY_DIR SWAY_STANDBY_MOUNT SWAY_REPLICA_URL SWAY_S3_CREDENTIALS_FILE SWAY_S3_CA_FILE SWAY_S3_ENDPOINT SWAY_LITESTREAM_TARGET_ID
        ;;
    drill)
        need SWAY_DRILL_PARENT SWAY_STANDBY_MOUNT SWAY_REPLICA_URL SWAY_S3_CREDENTIALS_FILE SWAY_S3_CA_FILE SWAY_S3_ENDPOINT SWAY_LITESTREAM_TARGET_ID
        ;;
esac

# @lat: [[standby-restore#Why the standby fetches instead of the live machine sending]]
STANDBY_DIR="${SWAY_STANDBY_DIR:-}"

# @lat: [[standby-restore#Why the fetch refuses to run without its disk]]
STANDBY_MOUNT="${SWAY_STANDBY_MOUNT:-}"

REPLICA_URL="${SWAY_REPLICA_URL:-}"
S3_ENDPOINT="${SWAY_S3_ENDPOINT:-}"
S3_CREDENTIALS_FILE="${SWAY_S3_CREDENTIALS_FILE:-}"
S3_CA_FILE="${SWAY_S3_CA_FILE:-}"
LITESTREAM_IMAGE="litestream/litestream:0.5.15@sha256:f45ca298a567bef6edd23d43429b5f80721473a9a9719e467f11d7888999403e"
STANDBY_USER="${SWAY_STANDBY_USER:-kamal}"

validate_settings() {
    local path
    [[ "$STANDBY_USER" =~ ^[a-z_][a-z0-9_-]*$ ]] || fail "invalid standby account"
    [[ "$S3_ENDPOINT" =~ ^https://100\.([1-9][0-9]{1,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2}):9000$ ]] || fail "invalid private endpoint"
    (( BASH_REMATCH[1] >= 64 && BASH_REMATCH[1] <= 127 && BASH_REMATCH[2] <= 255 && BASH_REMATCH[3] <= 255 )) || fail "outside private address range"
    [[ "$REPLICA_URL" =~ ^s3://([a-z0-9][a-z0-9-]{1,61}[a-z0-9])/(litestream(/[a-zA-Z0-9_-]+)+)$ ]] || fail "invalid replica scope"
    BUCKET="${BASH_REMATCH[1]}"
    PREFIX="${BASH_REMATCH[2]}"
    # @lat: [[litestream-restore#Rehearse standby recovery from RustFS]]
    local target
    target="$(printf '%s\n%s\n%s' "$S3_ENDPOINT" "$BUCKET" "$PREFIX" | sha256sum)"
    [[ "${target%% *}" == "$SWAY_LITESTREAM_TARGET_ID" ]] || fail "replica does not match SWAY_LITESTREAM_TARGET_ID"
    for path in "$STANDBY_MOUNT" "$S3_CREDENTIALS_FILE" "$S3_CA_FILE" "${STANDBY_DIR:-${SWAY_DRILL_PARENT:-}}"; do
        valid_path "$path"
    done
    [[ "$S3_CA_FILE" != "$S3_CREDENTIALS_FILE" ]] || fail "CA and reader must differ"
}

valid_path() {
    [[ "$1" =~ ^(/[A-Za-z0-9_.-]+)+$ && "$1/" != */../* && "$1/" != */./* ]] || fail "invalid absolute path"
}

COUNTED_TABLES=(users user_votes bills)

LIVE="${STANDBY_DIR}/production.sqlite3"
STATUS_FILE="${STANDBY_DIR}/status.json"

# --------------------------------------------------------------------------
# Checks that must pass before anything is written
# --------------------------------------------------------------------------

require_tools() {
    command -v docker >/dev/null 2>&1 \
        || fail "docker is not installed or not on PATH"

    # The copying program ships without a shell inside it, so it cannot run the
    # database checks itself. Those need sqlite3 on the machine.
    command -v sqlite3 >/dev/null 2>&1 \
        || fail "sqlite3 is missing. Install it with: sudo apt-get install -y sqlite3"

    docker info >/dev/null 2>&1 \
        || fail "local Docker unavailable to the service account"
}

require_disk() {
    mountpoint -q "$STANDBY_MOUNT" || fail "standby disk is not mounted"
    [[ "$(realpath "$STANDBY_MOUNT")" == "$STANDBY_MOUNT" ]] || fail "unexpected mount path"
    [[ "$1" == "$STANDBY_MOUNT"/* && -d "$1" && "$(realpath "$1")" == "$1" ]] || fail "require a canonical directory on standby disk"
    [[ "$(stat -c %d "$1")" == "$(stat -c %d "$STANDBY_MOUNT")" ]] || fail "wrong filesystem"
    [[ "$(stat -c %d "$1")" != "$(stat -c %d /)" ]] || fail "boot storage refused"
    [[ "$(findmnt -n -o TARGET -T "$1")" == "$STANDBY_MOUNT" ]] || fail "unexpected nested mount"
    [[ "$(findmnt -n -o FSROOT -T "$1")" == / ]] || fail "unexpected bind mount"
    [[ -w "$1" && "$(stat -c %u "$1")" == "$(id -u "$STANDBY_USER")" ]] || fail "standby directory must belong to run account"
    for file in "$S3_CREDENTIALS_FILE" "$S3_CA_FILE"; do
        [[ "$file" != "$1/"* ]] || fail "protected inputs must be outside the restore directory"
    done
}

require_credential() {
    local file
    for file in "$S3_CREDENTIALS_FILE" "$S3_CA_FILE"; do
        [[ -s "$file" && -f "$file" && -r "$file" && "$(realpath "$file")" == "$file" ]] || fail "invalid protected file"
        [[ "$(stat -c %h "$file")" == 1 ]] || fail "shared protected file"
    done
    [[ "$(stat -c %u "$S3_CREDENTIALS_FILE")" == "$(id -u "$STANDBY_USER")" && "$(stat -c %a "$S3_CREDENTIALS_FILE")" == 600 ]] || fail "reader needs run account and mode 0600"
    [[ "$(stat -c %u "$S3_CA_FILE")" == 0 || "$(stat -c %u "$S3_CA_FILE")" == "$(id -u "$STANDBY_USER")" ]] || fail "invalid CA owner"
    [[ "$(stat -c %a "$S3_CA_FILE")" =~ ^[46][04][04]$ ]] || fail "unsafe CA permissions"
    LC_ALL=C awk '
        /^AWS_ACCESS_KEY_ID=[a-zA-Z0-9_+=.\/-]+$/ { id++; next }
        /^AWS_SECRET_ACCESS_KEY=[a-zA-Z0-9_+=.\/-]+$/ { secret++; next }
        { bad=1 }
        END { exit !(id==1 && secret==1 && !bad) }
    ' "$S3_CREDENTIALS_FILE" || fail "invalid reader fields"
}

check_companions() {
    local companion
    for companion in "$1-wal" "$1-shm" "$1-journal"; do
        [[ ! -e "$companion" && ! -L "$companion" ]] || fail "unexpected SQLite companions"
    done
}

ask_database() {
    sqlite3 -init /dev/null -readonly "file:$1?immutable=1" "$2"
}

count_rows() {
    local db="$1" table="$2"
    ask_database "$db" "SELECT COUNT(*) FROM ${table};" 2>/dev/null || echo "-1"
}

previous_count() {
    # Pulled out of the last written status file. Missing file, missing key or
    # anything unparseable all give -1, which the caller reads as "no previous
    # figure to compare against" rather than as a fall.
    local table="$1"
    [[ -r "$STATUS_FILE" ]] || { echo "-1"; return; }
    sed -n "s/.*\"${table}\"[[:space:]]*:[[:space:]]*\([0-9]\{1,\}\).*/\1/p" "$STATUS_FILE" | head -n1 | grep -E '^[0-9]+$' || echo "-1"
}

# --------------------------------------------------------------------------
# run — fetch a copy, check it, then put it in place
# --------------------------------------------------------------------------

cmd_run() {
    [[ "$(id -un)" == "$STANDBY_USER" ]] || fail "wrong run account"
    require_credential
    require_tools
    if [[ "$1" == drill ]]; then
        valid_path "$SWAY_DRILL_PARENT"
        require_disk "$SWAY_DRILL_PARENT"
        [[ "$(stat -c %a "$SWAY_DRILL_PARENT")" == 700 ]] || fail "drill parent needs mode 0700"
        if [[ -n "$STANDBY_DIR" ]]; then
            [[ "$STANDBY_DIR/" != "$SWAY_DRILL_PARENT/"* && "$SWAY_DRILL_PARENT/" != "$STANDBY_DIR/"* ]] || fail "overlapping directories"
        fi
        STANDBY_DIR="$(mktemp -d "$SWAY_DRILL_PARENT/drill.XXXXXXXX")"
        LIVE="$STANDBY_DIR/production.sqlite3"
        STATUS_FILE="$STANDBY_DIR/status.json"
    fi
    require_disk "$STANDBY_DIR"
    exec 9<"$STANDBY_DIR"
    flock -n 9 || fail "restore already active"
    local work config started elapsed integrity size digest container file
    for file in "$LIVE" "$STATUS_FILE"; do
        [[ ! -L "$file" && ( ! -e "$file" || -f "$file" ) ]] || fail "unsafe prior output"
    done
    work="$(mktemp -d "$STANDBY_DIR/.restore.XXXXXXXX")"
    mkdir "$work/output"
    SCRATCH="$work/output/restore-in-progress.sqlite3"
    config="$work/litestream.yml"
    cat > "$config" <<YAML
dbs:
  - path: /data/production.sqlite3
    replica:
      type: s3
      bucket: "$BUCKET"
      path: "$PREFIX"
      endpoint: "$S3_ENDPOINT"
      force-path-style: true
      region: us-east-1
      access-key-id: "\${AWS_ACCESS_KEY_ID}"
      secret-access-key: "\${AWS_SECRET_ACCESS_KEY}"
YAML
    started="$(date +%s)"
    mkdir "$work/client"
    export DOCKER_CONFIG="$work/client"
    container="sway-restore-${work##*.}"
    if ! timeout -k 10s 1500s docker run --name "$container" --cidfile "$work/container.cid" --rm --pull=never --read-only --cap-drop=ALL --security-opt=no-new-privileges \
        --env AWS_EC2_METADATA_DISABLED=true --env HTTP_PROXY= --env HTTPS_PROXY= --env ALL_PROXY= \
        --env http_proxy= --env https_proxy= --env all_proxy= \
        --user "$(id -u):$(id -g)" \
        --mount "type=bind,src=$work/output,dst=/standby" \
        --mount "type=bind,src=$config,dst=/etc/litestream.yml,readonly" \
        --mount "type=bind,src=$S3_CA_FILE,dst=/etc/litestream/ca.pem,readonly" \
        --env SSL_CERT_FILE=/etc/litestream/ca.pem \
        --env-file "$S3_CREDENTIALS_FILE" \
        "$LITESTREAM_IMAGE" \
        restore -config /etc/litestream.yml -integrity-check full -o "/standby/$(basename "$SCRATCH")" /data/production.sqlite3 >/dev/null 2>&1
    then
        if [[ -s "$work/container.cid" ]]; then
            local cid
            cid="$(cat "$work/container.cid")"
            [[ "$cid" =~ ^[0-9a-f]{64}$ ]] || fail "inspect the isolated restore container before retry"
            timeout -k 5s 20s docker stop --time 10 "$cid" >/dev/null 2>&1 || fail "inspect the isolated restore container before retry"
        fi
        fail "restore failed; previous copy preserved"
    fi
    [[ -s "$SCRATCH" && -f "$SCRATCH" && ! -L "$SCRATCH" ]] || fail "missing restore file"
    check_companions "$SCRATCH"
    integrity="$(ask_database "$SCRATCH" "PRAGMA integrity_check;" 2>/dev/null)" || fail "integrity check failed"
    [[ "$integrity" == ok ]] || fail "corrupt database"
    say "integrity_check: ok"

    local table n prev counts_json="" warned=0
    for table in "${COUNTED_TABLES[@]}"; do
        n="$(count_rows "$SCRATCH" "$table")"
        prev="$(previous_count "$table")"

        if [[ "$n" -lt 0 ]]; then
            fail "could not count ${table} — the copy is readable but does not hold the expected tables"
        fi
        if [[ "$n" -eq 0 ]]; then
            fail "${table} has no rows. A copy that restores cleanly but holds nothing is not a copy of anything. The previous copy at $LIVE is untouched"
        fi

        if [[ "$prev" -ge 0 && "$n" -lt "$prev" ]]; then
            # A warning, not a refusal. These counts only grow in normal use, so
            # a fall is worth a person looking at. It can also be legitimate —
            # somebody deleted rows on purpose — and refusing would then wedge
            # the timer forever with no way through but editing this file.
            say "WARNING: ${table} fell from ${prev} to ${n} since the last copy"
            warned=1
        else
            say "${table}: ${n}"
        fi

        counts_json="${counts_json}${counts_json:+, }\"${table}\": ${n}"
    done

    require_disk "$STANDBY_DIR"
    for file in "$LIVE" "$STATUS_FILE"; do
        [[ ! -L "$file" && ( ! -e "$file" || -f "$file" ) ]] || fail "unsafe promotion target"
    done
    for file in "$LIVE" "$SCRATCH"; do
        check_companions "$file"
    done
    chmod 0600 "$SCRATCH"
    size="$(stat -c %s "$SCRATCH")"
    digest="$(sha256sum "$SCRATCH")"
    digest="${digest%% *}"
    [[ "$digest" =~ ^[0-9a-f]{64}$ ]] || fail "checksum failed"
    elapsed=$(( $(date +%s) - started ))
    (( elapsed >= 0 )) || fail "clock regressed"
    cat > "$work/status.json" <<JSON
{
  "sha256": "${digest}",
  "last_success_utc": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "restore_seconds": ${elapsed},
  "bytes": ${size},
  "counts": { ${counts_json} },
  "counts_fell": $( [[ "$warned" -eq 1 ]] && echo true || echo false ),
  "source": "${REPLICA_URL}",
  "image": "${LITESTREAM_IMAGE}",
  "path": "${LIVE}"
}
JSON

    if [[ -f "$LIVE" ]]; then
        ln "$LIVE" "$work/prior"
    fi
    mv -f "$SCRATCH" "$LIVE"
    if ! mv -f "$work/status.json" "$STATUS_FILE"; then
        mv -f "$LIVE" "$SCRATCH"
        if [[ -f "$work/prior" ]]; then
            mv -f "$work/prior" "$LIVE"
        fi
        fail "status publication failed; previous copy preserved"
    fi
    rm -f "$work/prior" "$config" "$work/container.cid"
    rmdir "$work/client" "$work/output" "$work"
    say "copy is at $LIVE (${size} bytes)"
    say "took ${elapsed}s — that is the real recovery time"
}

# --------------------------------------------------------------------------
# status — what happened last time
# --------------------------------------------------------------------------

cmd_status() {
    if [[ -r "$STATUS_FILE" ]]; then
        local digest
        [[ -f "$LIVE" && ! -L "$LIVE" && -f "$STATUS_FILE" && ! -L "$STATUS_FILE" ]] || fail "missing or unsafe copy"
        digest="$(sha256sum "$LIVE")"
        grep -Fxq "  \"sha256\": \"${digest%% *}\"," "$STATUS_FILE" || fail "status checksum does not match the database"
        cat "$STATUS_FILE"
    else
        say "no copy has been fetched yet (nothing at $STATUS_FILE)"
    fi

    if command -v systemctl >/dev/null 2>&1; then
        step "timer"
        systemctl list-timers "${SERVICE_NAME}.timer" --no-pager 2>/dev/null || true
    fi
}

# --------------------------------------------------------------------------
# check — say what would happen, and try one real write as the run account
#
# @lat: [[standby-restore#What check has to try, and for whom]]
# --------------------------------------------------------------------------

# Runs one command line as $STANDBY_USER. Exit 111 means the question could not
# be put to that account from here.
as_run_user() {
    if [[ "$(id -un)" == "$STANDBY_USER" ]]; then
        sh -c "$1"
    elif command -v sudo >/dev/null 2>&1 && sudo -n -u "$STANDBY_USER" true 2>/dev/null; then
        sudo -n -u "$STANDBY_USER" sh -c "$1"
    else
        return 111
    fi
}

# Prints one readiness line: label, then yes, NO, or unknown.
report_as_run_user() {
    local label="$1" command_line="$2" status=0

    as_run_user "$command_line" >/dev/null 2>&1 || status=$?

    case "$status" in
        0)   say "$(printf '%-18s' "$label")yes" ;;
        111) say "$(printf '%-18s' "$label")unknown" ;;
        *)   say "$(printf '%-18s' "$label")NO" ;;
    esac
}

probe_write() {
    report_as_run_user "can write there:" "
        set -eu
        dir='$STANDBY_DIR'
        mount='$STANDBY_MOUNT'
        case \$dir in \$mount/*) ;; *) exit 1 ;; esac
        mountpoint -q \"\$mount\"
        test \"\$(realpath \"\$dir\")\" = \"\$dir\"
        test \"\$(findmnt -n -o TARGET -T \"\$dir\")\" = \"\$mount\"
        test \"\$(findmnt -n -o FSROOT -T \"\$dir\")\" = /
        test \"\$(stat -c %d \"\$dir\")\" != \"\$(stat -c %d /)\"
        probe=\$(mktemp \"\$dir/.sway-write-probe.XXXXXXXX\")
        rm -f \"\$probe\"
    "
}

cmd_check() {
    local me
    me="$(id -un)"

    say "would fetch:      $REPLICA_URL"

    say "with program:     $LITESTREAM_IMAGE"
    say "into folder:      $STANDBY_DIR"
    say "on disk:          $STANDBY_MOUNT"
    say "final copy at:    $LIVE"
    say "runs as:          $STANDBY_USER"

    step "readiness for $STANDBY_USER"
    if [[ "$me" != "$STANDBY_USER" ]]; then
        say "you are $me. Every line below reports on $STANDBY_USER, not on you."
        say "'unknown' means this account cannot ask $STANDBY_USER anything;"
        say "re-run it as: sudo $(this_file) check"
        say ""
    fi

    report_as_run_user "disk mounted:" "mountpoint -q '$STANDBY_MOUNT'"
    report_as_run_user "reader readable:" "[ -r '$S3_CREDENTIALS_FILE' ] && [ -r '$S3_CA_FILE' ]"
    report_as_run_user "sqlite3 present:" "command -v sqlite3"
    report_as_run_user "docker usable:" "docker info"
    probe_write
}

# --------------------------------------------------------------------------
# install — stage the daily timer without activating it
# --------------------------------------------------------------------------

cmd_install() {
    [[ "$(id -u)" -eq 0 ]] || fail "install needs root: sudo $(this_file) install"

    local run_as="$STANDBY_USER"
    local file
    for file in "$UNIT_DIR/timers.target.wants/$SERVICE_NAME.timer" "$DEFAULTS_FILE" "$INSTALLED_AT" "$UNIT_DIR/$SERVICE_NAME.service" "$UNIT_DIR/$SERVICE_NAME.timer"; do
        [[ ! -e "$file" && ! -L "$file" ]] || fail "refusing to replace incumbent installation"
    done
    require_credential
    require_disk "$STANDBY_DIR"
    install -m 0755 "${BASH_SOURCE[0]}" "$INSTALLED_AT"
    cat > "$DEFAULTS_FILE" <<DEFAULTS
SWAY_STANDBY_DIR=${STANDBY_DIR}
SWAY_STANDBY_MOUNT=${STANDBY_MOUNT}
SWAY_REPLICA_URL=${REPLICA_URL}
SWAY_S3_CREDENTIALS_FILE=${S3_CREDENTIALS_FILE}
SWAY_S3_CA_FILE=${S3_CA_FILE}
SWAY_S3_ENDPOINT=${S3_ENDPOINT}
SWAY_LITESTREAM_TARGET_ID=${SWAY_LITESTREAM_TARGET_ID}
SWAY_STANDBY_USER=${STANDBY_USER}
DEFAULTS
    chmod 0644 "$DEFAULTS_FILE"
    umask 022

    # RequiresMountsFor is the important line. Without it, a run that starts
    # while the removable disk is absent writes the copy to the memory card,
    # reports success, and fills the card. systemd refuses to start the job at
    # all while the disk is missing.
    cat > "${UNIT_DIR}/${SERVICE_NAME}.service" <<UNIT
[Unit]
Description=Fetch a fresh copy of the Sway production database from the cloud copy
Documentation=https://github.com/Plebeian-Technology/sway/blob/HEAD/docs/litestream-restore.md
RequiresMountsFor=${STANDBY_MOUNT}
Wants=network-online.target
After=network-online.target docker.service

[Service]
Type=oneshot
User=${run_as}
EnvironmentFile=${DEFAULTS_FILE}
ExecStart=${INSTALLED_AT} run
TimeoutStartSec=1800
# This machine also runs other people's applications. Take the leftovers:
# never compete with them for the processor or the disk.
Nice=10
IOSchedulingClass=idle
UNIT

    cat > "${UNIT_DIR}/${SERVICE_NAME}.timer" <<UNIT
[Unit]
Description=Daily refresh of the Sway standby database copy

[Timer]
OnCalendar=*-*-* 04:17:00
# Spread the start over a quarter of an hour so it never lands at the same
# second as anything else scheduled on the hour.
RandomizedDelaySec=900
# If the machine was off at 04:17, fetch a copy shortly after it comes back
# rather than waiting a whole day.
Persistent=true

[Install]
WantedBy=timers.target
UNIT

    systemctl daemon-reload
    say "installed; timer left disabled and inactive"
}

# --------------------------------------------------------------------------

case "${1:-}" in
    run|drill) validate_settings; cmd_run "$1" ;;
    status)  validate_settings; cmd_status ;;
    check)   validate_settings; cmd_check ;;
    install) validate_settings; cmd_install ;;
    *)
        say "usage: $0 {install|run|drill|status|check}"
        say ""
        say "  install   put this on a daily timer (needs root)"
        say "  run       fetch a copy now"
        say "  status    when the last copy arrived, and how long it took"
        say "  check     say what would happen, and try one write as the run account"
        exit 64
        ;;
esac
