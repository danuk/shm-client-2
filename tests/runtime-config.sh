#!/bin/sh
# Run with: docker run --rm -i --network none --entrypoint sh IMAGE -s < tests/runtime-config.sh
set -eu

fixture=$(mktemp -d)
chmod 755 "$fixture"
trap 'if [ -n "${client_pid:-}" ]; then kill "$client_pid"; fi
      if [ -n "${fixture_pid:-}" ]; then kill "$fixture_pid"; fi' EXIT

cat > "$fixture/nginx.conf" <<EOF
pid $fixture/nginx.pid;
error_log stderr warn;
events {}
http {
    server {
        listen 127.0.0.1:18080;
        access_log $fixture/requests.log combined;
        location = /ready { access_log off; return 204; }
        location = /shm/ping { access_log off; return 200 "via SHM"; }
        location = "/shm/v1/integration/config/SHM Клиент 2 + 100%" {
            if (\$http_authorization != "Bearer fixture-key") { return 401; }
            alias $fixture/response.json;
        }
    }
}
EOF

wait_for() {
    for attempt in $(seq 1 30); do
        if curl -fs "$1" > /dev/null; then return; fi
        sleep 0.1
    done
    echo "Server did not respond: $1" >&2
    return 1
}

get_config() {
    curl -fs "http://127.0.0.1$1/config.js" | sed -e 's/^window.__APP_CONFIG__ = //' -e 's/;$//'
}

stop_client() {
    kill "$client_pid"
    wait "$client_pid"
    unset client_pid
}

nginx -c "$fixture/nginx.conf" -g 'daemon off;' &
fixture_pid=$!
wait_for http://127.0.0.1:18080/ready

config_url=http://127.0.0.1:18080/shm/v1/integration/config
config_name='SHM Клиент 2 + 100%'
cat > "$fixture/response.json" <<'EOF'
{"SHM_URL":"http://127.0.0.1:18080/","SHM_BASE_PATH":"/cabinet","APP_NAME":"\"Remote\" & <brand> | test","APP_DESCRIPTION":"first\nsecond","DEFAULT_LANGUAGE":"de","SINGLE_LANGUAGE":true,"CUSTOM_LANGS":"cn,kk","OTP_ENABLE":false,"TELEGRAM_BOT_NAME":"remote_bot","TELEGRAM_BOT_AUTH_ENABLE":true,"TELEGRAM_OIDC_AUTH_ENABLE":false,"SHM_CONFIG_KEY":"do-not-publish","SHM_CONFIG_NAME":"do-not-publish"}
EOF
SHM_CONFIG_URL="$config_url" SHM_CONFIG_NAME="$config_name" SHM_CONFIG_KEY=fixture-key SHM_URL=http://127.0.0.1:1 \
    SUPPORT_LINK=legacy OTP_ENABLE=true TELEGRAM_BOT_NAME=legacy_bot TELEGRAM_OIDC_AUTH_ENABLE=true /entry.sh &
client_pid=$!
wait_for http://127.0.0.1/cabinet/config.js
get_config /cabinet | jq -e '.source == "shm" and .OTP_ENABLE == "false" and .SUPPORT_LINK == "" and
    .APP_NAME == "\"Remote\" & <brand> | test" and .SHM_BASE_PATH == "/cabinet" and
    .DEFAULT_LANGUAGE == "de" and .SINGLE_LANGUAGE == "true" and .CUSTOM_LANGS == "cn,kk" and
    .TELEGRAM_BOT_NAME == "remote_bot" and .TELEGRAM_BOT_AUTH_ENABLE == "true" and .TELEGRAM_OIDC_AUTH_ENABLE == "false" and
    ([has("SHM_URL"), has("SHM_CONFIG_KEY"), has("SHM_CONFIG_NAME"), has("SHM_CONFIG_URL")] | any | not)'
curl -fs http://127.0.0.1/cabinet/index.html | grep -F '<title>&quot;Remote&quot; &amp; &lt;brand&gt; | test</title>'
curl -fs http://127.0.0.1/cabinet/manifest.webmanifest | jq -e '.description == "first\nsecond"'
[ "$(curl -fs http://127.0.0.1/shm/ping)" = "via SHM" ]
[ "$(wc -l < "$fixture/requests.log")" -eq 1 ]
stop_client

printf '%s\n' '{"SHM_URL":"http://127.0.0.1:18080"}' > "$fixture/response.json"
SHM_CONFIG_URL="$config_url/" SHM_CONFIG_NAME="$config_name" SHM_CONFIG_KEY=fixture-key APP_NAME=legacy /entry.sh &
client_pid=$!
wait_for http://127.0.0.1/config.js
get_config '' | jq -e '.source == "shm" and .APP_NAME == "SHM Client" and .DEFAULT_LANGUAGE == "ru"'
curl -fs http://127.0.0.1/ | grep -F '<title>SHM Client</title>'
[ "$(wc -l < "$fixture/requests.log")" -eq 2 ]
stop_client

SHM_HOST=http://127.0.0.1:18080 APP_NAME=legacy TELEGRAM_BOT_NAME=legacy_bot TELEGRAM_BOT_AUTH_ENABLE=true \
    TELEGRAM_OIDC_AUTH_ENABLE=true /entry.sh &
client_pid=$!
wait_for http://127.0.0.1/config.js
get_config '' | jq -e '.source == "env" and .APP_NAME == "legacy" and .TELEGRAM_BOT_NAME == "legacy_bot" and
    .TELEGRAM_BOT_AUTH_ENABLE == "true" and .TELEGRAM_OIDC_AUTH_ENABLE == "true"'
[ "$(curl -fs http://127.0.0.1/shm/ping)" = "via SHM" ]
[ "$(wc -l < "$fixture/requests.log")" -eq 2 ]
stop_client

if SHM_CONFIG_URL="$config_url" SHM_CONFIG_KEY=fixture-key /entry.sh; then exit 1; fi
if SHM_CONFIG_NAME="$config_name" SHM_URL=http://127.0.0.1:18080 /entry.sh; then exit 1; fi
if SHM_CONFIG_URL="$config_url" SHM_CONFIG_NAME="$config_name" /entry.sh; then exit 1; fi
if SHM_CONFIG_URL="$config_url?fixture=1" SHM_CONFIG_NAME="$config_name" SHM_CONFIG_KEY=fixture-key /entry.sh; then exit 1; fi
[ "$(wc -l < "$fixture/requests.log")" -eq 2 ]
if SHM_CONFIG_URL="$config_url" SHM_CONFIG_NAME="$config_name" SHM_CONFIG_KEY=wrong SHM_URL=http://127.0.0.1:18080 /entry.sh; then exit 1; fi
printf '%s\n' '{"SHM_URL":"http://127.0.0.1:18080","OTP_ENABLE":[]}' > "$fixture/response.json"
if SHM_CONFIG_URL="$config_url" SHM_CONFIG_NAME="$config_name" SHM_CONFIG_KEY=fixture-key /entry.sh; then exit 1; fi
