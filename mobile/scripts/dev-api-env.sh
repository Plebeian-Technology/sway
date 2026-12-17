# @lat: [[mobile-expo-config#Deployment identifiers come from the environment#The simulator build uses the dev tunnel when one is configured]]
tunnel_host="${EXPO_PUBLIC_DEV_TUNNEL_HOST:-}"
if [ -z "$tunnel_host" ]; then
    tunnel_host="$(
        . ../deploy/config/load.sh
        sway_load_config
        printf '%s' "${DEV_TUNNEL_HOST:-}"
    )"
fi

if [ -n "$tunnel_host" ] && [ "$tunnel_host" != localhost ]; then
    export EXPO_PUBLIC_DEV_TUNNEL_HOST="$tunnel_host"
    export EXPO_PUBLIC_API_URL="${EXPO_PUBLIC_API_URL:-https://$tunnel_host}"
else
    tunnel_host=""
    export EXPO_PUBLIC_API_URL="${EXPO_PUBLIC_API_URL:-https://localhost:3333}"
fi
