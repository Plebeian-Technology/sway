#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
unset DOCKER_CONTEXT DOCKER_HOST

service=sway-standby-rustfs
defaults=/etc/default/$service
installed=/usr/local/sbin/$service
unit_file=/etc/systemd/system/$service.service
fail() { printf '%s\n' "$*" >&2; exit 1; }

if [[ ${1:-} == install ]]; then
    ((EUID == 0)) || fail "Installation requires root"
    for file in "$installed" "$defaults" "$unit_file"; do
        [[ ! -e $file && ! -L $file ]] || fail "Installation path already occupied"
    done
elif [[ -f $defaults && ! -L $defaults && -r $defaults ]]; then
    while IFS= read -r line || [[ -n $line ]]; do
        key=${line%%=*}
        case "$key" in
            SWAY_STANDBY_UUID|SWAY_STANDBY_MOUNT|SWAY_STANDBY_USER|SWAY_RUSTFS_DATA_DIR|SWAY_RUSTFS_BIND_ADDR|SWAY_RUSTFS_CREDENTIALS_FILE|SWAY_RUSTFS_PORT|SWAY_RUSTFS_IMAGE|SWAY_RUSTFS_TLS_DIR|SWAY_RUSTFS_TLS_CA_FILE)
                [[ -v $key ]] || export "$line" ;;
        esac
    done < "$defaults"
fi

private_address() {
    [[ $1 =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || return 1
    local octet
    for octet in "${BASH_REMATCH[@]:1}"; do
        [[ $octet == 0 || $octet != 0* ]] && ((10#$octet <= 255)) || return 1
    done
    local a=${BASH_REMATCH[1]} b=${BASH_REMATCH[2]}
    ((a == 100 && b >= 64 && b <= 127))
}

uuid=${SWAY_STANDBY_UUID:?}
[[ $uuid =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] || fail "Invalid filesystem UUID"
mount=${SWAY_STANDBY_MOUNT:?}
data=${SWAY_RUSTFS_DATA_DIR:?}
address=${SWAY_RUSTFS_BIND_ADDR:?}
keys=${SWAY_RUSTFS_CREDENTIALS_FILE:?}
port=${SWAY_RUSTFS_PORT:-9000}
user=${SWAY_STANDBY_USER:-kamal}
approved=rustfs/rustfs:1.1.0@sha256:2b7ab5b97481d4670de29826b09999ec809ad94e1825cec39642023477742620
image=${SWAY_RUSTFS_IMAGE-$approved}
for path in "$mount" "$data" "$keys"; do
    [[ $path =~ ^/[a-zA-Z0-9_./-]+$ && $(realpath -m "$path") == "$path" ]] || fail "Invalid path"
done
[[ $mount != / && $data == "$mount/"* && $keys != "$data/"* ]] || fail "Unsafe storage layout"
private_address "$address" || fail "Expected Tailscale IPv4"
[[ $port =~ ^[1-9][0-9]{0,4}$ ]] && ((port <= 65535)) || fail "Invalid port"
[[ $user =~ ^[a-z_][a-z0-9_-]*$ ]] || fail "Invalid service user"
[[ $image == "$approved" ]] || fail "Invalid RustFS image"

tls_options=
if [[ -v SWAY_RUSTFS_TLS_DIR || -v SWAY_RUSTFS_TLS_CA_FILE ]]; then
    tls_dir=${SWAY_RUSTFS_TLS_DIR:?}
    tls_ca=${SWAY_RUSTFS_TLS_CA_FILE:?}
    for path in "$tls_dir" "$tls_ca"; do
        [[ $path =~ ^/[a-zA-Z0-9_./-]+$ && $(realpath -m "$path") == "$path" ]] || fail "Invalid TLS path"
    done
    tls_parent=${tls_dir%/*}
    config_dir=${keys%/*}
    [[ ${tls_ca%/*} == "$tls_parent" && ( $tls_parent == "$config_dir" || ${tls_parent%/*} == "$config_dir" ) ]] ||
        fail "TLS material must share a private configuration directory"
    [[ $tls_dir != / && "$tls_dir/" != "$data/"* && "$data/" != "$tls_dir/"* &&
        "$tls_ca/" != "$data/"* && "$tls_ca/" != "$tls_dir/"* && "$keys/" != "$tls_dir/"* &&
        $tls_ca != "$keys" ]] || fail "TLS material overlaps protected storage"
    tls_options=" -e RUSTFS_TLS_PATH=/certs --mount type=bind,src=$tls_dir,dst=/certs,readonly"
fi

as_user() {
    if [[ $(id -un) == "$user" ]]; then "$@"; else sudo -n -u "$user" -- "$@"; fi
}

docker_local() {
    as_user docker --host unix:///var/run/docker.sock "$@"
}

# @lat: [[standby-restore#RustFS mount guard]]
on_disk() {
    local disk boot source fs actual root targets target group link=/dev/disk/by-uuid/$uuid
    mountpoint -q "$mount" && [[ -d $data && -L $link ]] || return 1
    [[ $(realpath -e "$mount") == "$mount" && $(realpath -e "$data") == "$data" ]] || return 1
    disk=$(stat -c %d "$mount") && boot=$(stat -c %d /) && group=$(id -g "$user") || return 1
    [[ -n $disk && -n $boot && $disk != "$boot" && $disk == "$(stat -c %d "$data")" ]] || return 1
    [[ $(stat -c '%u:%g:%a' "$data") == "10001:$group:770" ]] || return 1
    local record
    record=$(findmnt -rn -M "$mount" -o SOURCE,FSTYPE,UUID,FSROOT) || return 1
    [[ $record != *$'\n'* ]] || return 1
    read -r source fs actual root <<< "$record" || return 1
    [[ $fs == ext4 && $actual == "$uuid" && $root == / && $source == /dev/* ]] || return 1
    [[ $(realpath -e "$link") == "$source" && $(stat -Lc %F "$source") == "block special file" ]] || return 1
    [[ $(lsblk -dnro TRAN "$source") == usb ]] || return 1
    [[ $(findmnt -rn -T "$data" -o TARGET) == "$mount" ]] || return 1
    targets=$(findmnt -rn -o TARGET) || return 1
    while IFS= read -r target; do
        [[ $target != "$data/"* ]] || return 1
    done <<< "$targets"
}

credentials() {
    [[ -f $keys && $(realpath -e "$keys") == "$keys" ]] || return 1
    [[ $(stat -c '%u:%g:%a:%h' "$keys") == "$(id -u "$user"):$(id -g "$user"):600:1" ]] || return 1
    as_user awk -F= '
        /^RUSTFS_ACCESS_KEY=[A-Za-z0-9_-]+$/ && length($2)>=3 && length($2)<=20 && $2!="rustfsadmin" {access++; next}
        /^RUSTFS_SECRET_KEY=[A-Za-z0-9_+-]+$/ && length($2)>=20 && length($2)<=40 {secret++; next}
        {exit 1}
        END {if (access!=1 || secret!=1) exit 1}
    ' "$keys"
}

tls_material_valid() (
    local group path owner mode cert_key leaf_key target targets
    local cert=$tls_dir/rustfs_cert.pem key=$tls_dir/rustfs_key.pem
    group=$(id -g "$user") || return 1
    path=$tls_parent
    until [[ -z $path ]]; do
        IFS=: read -r owner mode < <(stat -c '%u:%a' "$path") || return 1
        [[ -d $path && $owner == 0 && $mode =~ ^[0-7]{3,4}$ ]] && (( (8#$mode & 022) == 0 )) || return 1
        path=${path%/*}
    done
    [[ -d $tls_dir && $(realpath -e "$tls_dir") == "$tls_dir" &&
        $(stat -c '%u:%g:%a' "$tls_dir") == "10001:$group:550" ]] || return 1
    shopt -s dotglob nullglob
    local entries=("$tls_dir"/*)
    ((${#entries[@]} == 2)) || return 1
    for path in "$cert" "$key" "$tls_ca"; do
        [[ -f $path && $(realpath -e "$path") == "$path" ]] || return 1
    done
    [[ $(stat -c '%u:%g:%a:%h' "$cert") == "10001:$group:440:1" &&
        $(stat -c '%u:%g:%a:%h' "$key") == "10001:$group:440:1" &&
        $(stat -c '%u:%g:%a:%h' "$tls_ca") == "0:$group:640:1" ]] || return 1
    targets=$(findmnt -rn -o TARGET) || return 1
    while IFS= read -r target; do
        [[ $target != "$config_dir" && $target != "$tls_parent" &&
            $target != "$tls_ca" && $target != "$tls_dir" && $target != "$tls_dir/"* ]] || return 1
    done <<< "$targets"
    as_user openssl verify -purpose sslserver -verify_ip "$address" -CAfile "$tls_ca" \
        -no-CApath -no-CAstore -untrusted "$cert" "$cert" >/dev/null 2>&1 || return 1
    cert_key=$(as_user openssl x509 -in "$cert" -noout -pubkey 2>/dev/null) || return 1
    leaf_key=$(as_user openssl pkey -in "$key" -passin pass: -pubout 2>/dev/null) || return 1
    [[ -n $cert_key && $cert_key == "$leaf_key" ]]
)

probe() (
    cd "$data" && on_disk && [[ $(stat -c %d .) == "$(stat -c %d "$mount")" ]] || exit 1
    as_user bash -ec 'file=$(mktemp .rustfs-check.XXXXXXXX); trap '\''rm -f -- "$file"'\'' EXIT; printf x > "$file"'
)

check() {
    local mounted=NO readable=NO usable=NO writable=NO tls_ok=yes
    on_disk && mounted=yes
    credentials && readable=yes
    if [[ -n $tls_options ]]; then
        tls_material_valid || tls_ok=NO
        printf 'TLS material valid: %s\n' "$tls_ok"
    fi
    if docker_local info >/dev/null 2>&1 &&
        [[ $(docker_local image inspect --format '{{.Os}}/{{.Architecture}}' "$image") == linux/arm64 ]] &&
        [[ $(docker_local version --format '{{.Server.Os}}/{{.Server.Arch}}') == linux/arm64 ]]; then
        usable=yes
    fi
    if [[ $mounted == yes && $readable == yes && $usable == yes && $tls_ok == yes ]] &&
        ip -4 -o addr show dev tailscale0 | awk -v ip="$address" 'index($4,ip "/")==1 {ok=1} END {exit !ok}'; then
        probe && writable=yes
    fi
    printf 'disk mounted: %s\ncredentials readable: %s\ndocker usable: %s\ncan write there: %s\n' "$mounted" "$readable" "$usable" "$writable"
    [[ $mounted == yes && $readable == yes && $usable == yes && $writable == yes && $tls_ok == yes ]]
}

unit() {
    cat <<UNIT
[Unit]
Description=Standby RustFS object storage
RequiresMountsFor=$mount
AssertPathIsMountPoint=$mount
AssertPathExists=/dev/disk/by-uuid/$uuid
Requires=docker.service tailscaled.service
After=docker.service tailscaled.service network-online.target
Wants=network-online.target

[Service]
User=$user
WorkingDirectory=$data
UMask=0077
EnvironmentFile=$defaults
ExecStartPre=$installed check startup
ExecStart=docker --host unix:///var/run/docker.sock run --pull=never --rm --name $service --env-file $keys -e RUSTFS_CONSOLE_ENABLE=false --mount type=bind,src=$data,dst=/data$tls_options -p $address:$port:9000 $image
ExecStop=docker --host unix:///var/run/docker.sock stop $service
Restart=on-failure
RestartSec=30

[Install]
WantedBy=multi-user.target
UNIT
}

settings() {
    cat <<SETTINGS
SWAY_STANDBY_UUID=$uuid
SWAY_STANDBY_MOUNT=$mount
SWAY_RUSTFS_DATA_DIR=$data
SWAY_RUSTFS_BIND_ADDR=$address
SWAY_RUSTFS_CREDENTIALS_FILE=$keys
SWAY_RUSTFS_PORT=$port
SWAY_STANDBY_USER=$user
SWAY_RUSTFS_IMAGE=$image
SETTINGS
    if [[ -n $tls_options ]]; then
        printf 'SWAY_RUSTFS_TLS_DIR=%s\nSWAY_RUSTFS_TLS_CA_FILE=%s\n' "$tls_dir" "$tls_ca"
    fi
}

metadata() {
    [[ -f $1 && ! -L $1 && -r $1 && $(stat -c '%u:%g:%a:%h' "$1") == "0:$2:$3:1" ]] ||
        fail "Unsafe installation metadata"
}

state() {
    systemctl show "$service.service" -p "$1" --value
}

publish() (
    local destination=$1 group=$2 mode=$3
    on_disk || fail "Storage changed"
    local staging
    staging=$(mktemp "$destination.XXXXXXXX")
    trap 'rm -f -- "$staging"' EXIT
    cat > "$staging"
    chown "root:$group" "$staging"
    chmod "$mode" "$staging"
    ln -T "$staging" "$destination"
)

case ${1:-} in
    check)
        if [[ ${2:-} == startup ]]; then
            [[ $(id -un) == "$user" && $(id -u) != 0 && $(id -g) != 0 ]] || fail "Invalid service account"
            metadata "$installed" 0 755
            metadata "$unit_file" 0 644
            metadata "$defaults" "$(id -g)" 640
            settings | cmp -s - "$defaults" || fail "Defaults changed"
            unit | cmp -s - "$unit_file" || fail "Service configuration changed"
        fi
        check ;;
    unit) unit ;;
    settings) settings ;;
    status) systemctl --no-pager status "$service.service" ;;
    install)
        umask 077
        group=$(id -g "$user")
        [[ $(id -u "$user") != 0 && $group != 0 ]] || fail "Use a non-root service account"
        [[ $(state LoadState) == not-found ]] || fail "Unit already registered"
        dropins=$(state DropInPaths)
        names=$(docker_local ps -aq --filter "name=^/$service$")
        [[ -z $dropins && -z $names ]] || fail "Existing override or container"
        check
        publish "$installed" root 0755 < "$0"
        settings | publish "$defaults" "$group" 0640
        unit | publish "$unit_file" root 0644
        systemctl daemon-reload
        [[ $(state ActiveState) == inactive && $(state UnitFileState) == disabled ]] || fail "Unexpected unit state" ;;
    *) fail "Usage: $0 check [startup]|unit|settings|status|install" ;;
esac
