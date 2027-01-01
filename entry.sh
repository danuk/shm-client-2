#!/bin/sh
set -eu

fail() {
    echo "SHM Client: $*" >&2
    exit 1
}

work_dir=$(mktemp -d)
trap 'rm -f "$work_dir/response.json" "$work_dir/settings.json"; rmdir "$work_dir"' EXIT
response="$work_dir/response.json"
settings="$work_dir/settings.json"
source=env

if [ "${SHM_CONFIG_URL+x}${SHM_CONFIG_NAME+x}${SHM_CONFIG_KEY+x}" != "" ]; then
    source=shm
    [ -n "${SHM_CONFIG_URL:-}" ] && [ -n "${SHM_CONFIG_NAME:-}" ] && [ -n "${SHM_CONFIG_KEY:-}" ] ||
        fail "set SHM_CONFIG_URL, SHM_CONFIG_NAME and SHM_CONFIG_KEY"
    case "$SHM_CONFIG_URL" in
        *[?#]*) fail "SHM_CONFIG_URL must not contain a query or fragment" ;;
    esac
    case "$SHM_CONFIG_KEY" in
        *[!A-Za-z0-9_-]*) fail "invalid SHM_CONFIG_KEY" ;;
    esac
    config_segment=$(jq -nr --arg name "$SHM_CONFIG_NAME" '$name | @uri') ||
        fail "could not encode SHM_CONFIG_NAME"
    status=$(printf 'Authorization: Bearer %s\n' "$SHM_CONFIG_KEY" |
        curl -q --silent --proto '=http,https' --globoff --connect-timeout 5 --max-time 15 \
            --max-filesize 1048576 --header @- --output "$response" --write-out '%{http_code}' \
            --url "${SHM_CONFIG_URL%/}/$config_segment") || fail "could not fetch configuration from SHM"
    [ "$status" = 200 ] || fail "SHM configuration request returned HTTP $status"
else
    printf '{}\n' > "$response"
fi

jq -cse --arg source "$source" --slurpfile form /integration-form.json \
    -f /runtime-config.jq "$response" > "$settings" || fail "invalid client configuration"

conf=/etc/nginx/conf.d/default.conf
cp /default.conf.template "$conf"

# Development mode proxies frontend assets to Vite, but serves config.js locally.
if [ -n "${VITE_HOST:-}" ]; then
    echo "Development mode: proxying to Vite server at $VITE_HOST:5173"
    sed -i "s|        alias /app/;|        proxy_pass http://$VITE_HOST:5173/;|" "$conf"
    sed -i "s|        try_files \$uri \$uri/ /index.html;|        proxy_http_version 1.1;\\
        proxy_set_header Upgrade \$http_upgrade;\\
        proxy_set_header Connection 'upgrade';\\
        proxy_set_header Host \$host;\\
        proxy_set_header X-Real-IP \$remote_addr;\\
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;\\
        proxy_set_header X-Forwarded-Proto \$scheme;\\
        proxy_cache_bypass \$http_upgrade;|" "$conf"
    sed -i "/location \/ {/i\\
    location ~ ^/@(vite|react-refresh) {\\
        proxy_pass http://$VITE_HOST:5173;\\
        proxy_http_version 1.1;\\
        proxy_set_header Upgrade \$http_upgrade;\\
        proxy_set_header Connection 'upgrade';\\
        proxy_set_header Host \$host;\\
        proxy_cache_bypass \$http_upgrade;\\
    }\\
\\
    location ~ ^/src/ {\\
        proxy_pass http://$VITE_HOST:5173;\\
        proxy_http_version 1.1;\\
        proxy_set_header Host \$host;\\
    }\\
" "$conf"
fi

sed_value() {
    sed 's/[\\&|]/\\&/g'
}

proxy_url=$(jq -r .SHM_URL "$settings")
[ -n "$proxy_url" ] || fail "set SHM_URL or SHM_HOST for the SHM upstream"
proxy_replacement=$(printf '%s' "$proxy_url" | sed_value)
sed -i "s|#SHM_URL|$proxy_replacement|" "$conf"
base_path=$(jq -r .SHM_BASE_PATH "$settings" | sed_value)
if [ -n "$base_path" ] && [ "$base_path" != "/" ]; then
    sed -i "s|#BASE_LOCATION|location $base_path/ {\n        alias /app/;\n        try_files \$uri \$uri/ /index.html;\n    }|" "$conf"
    sed -i "s|#proxy_cookie_path;|proxy_cookie_path / $base_path;|" "$conf"
fi

html_value() {
    jq -r "$1 | @html | gsub(\"\\r\"; \"&#13;\") | gsub(\"\\n\"; \"&#10;\")" "$settings" | sed_value
}

if [ -f /index.html.template ]; then
    cp /index.html.template /app/index.html
    if [ -n "$base_path" ] && [ "$base_path" != "/" ]; then
        html_base_path=$(html_value .SHM_BASE_PATH)
        sed -i "s|<head>|<head><base href=\"$html_base_path/\" />|" /app/index.html
    fi
    logo=$(html_value .LOGO_URL)
    if [ -n "$logo" ]; then
        sed -i "s|\(<link rel=\"icon\"[^>]* href=\"\)[^\"]*|\1$logo|" /app/index.html
        sed -i "s|<meta property=\"og:image\" content=\".*\" />|<meta property=\"og:image\" content=\"$logo\" />|" /app/index.html
    fi
    name=$(html_value .APP_NAME)
    if [ -n "$name" ]; then
        sed -i "s|<title>.*</title>|<title>$name</title>|" /app/index.html
        sed -i "s|<meta property=\"og:title\" content=\".*\" />|<meta property=\"og:title\" content=\"$name\" />|" /app/index.html
    fi
    description=$(html_value .APP_DESCRIPTION)
    if [ -n "$description" ]; then
        sed -i "s|<meta name=\"description\" content=\".*\" />|<meta name=\"description\" content=\"$description\" />|" /app/index.html
        sed -i "s|<meta property=\"og:description\" content=\".*\" />|<meta property=\"og:description\" content=\"$description\" />|" /app/index.html
    fi
fi

jq -r --arg source "$source" '
    del(.SHM_URL, .PWA_THEME_COLOR, .PWA_BG_COLOR) |
    if .APP_NAME == "" then .APP_NAME = "SHM Client" else . end |
    .source = $source |
    "window.__APP_CONFIG__ = " + tojson + ";"
' "$settings" > /app/config.js

jq '
    def fallback($value): if . == "" then $value else . end;
    {
        name: (.APP_NAME | fallback("SHM Client")),
        short_name: (.APP_NAME | fallback("SHM")),
        description: (.APP_DESCRIPTION | fallback("Powerful and flexible client")),
        theme_color: (.PWA_THEME_COLOR | fallback("#1971c2")),
        background_color: (.PWA_BG_COLOR | fallback("#1a1b1e")),
        display: "standalone",
        id: "/",
        scope: "/",
        start_url: "/",
        icons: [
            { src: "icon-192.png", sizes: "192x192", type: "image/png", purpose: "any" },
            { src: "icon-512.png", sizes: "512x512", type: "image/png", purpose: "any" }
        ],
        screenshots: [
            { src: "screenshot-desktop.png", sizes: "3410x1872", type: "image/png", form_factor: "wide", label: "App" },
            { src: "screenshot-mobile.png", sizes: "1154x1868", type: "image/png", form_factor: "narrow", label: "App" }
        ]
    }
' "$settings" > /app/manifest.webmanifest

chmod 644 /app/locales/*.json 2>/dev/null || true

rm -f "$response" "$settings"
rmdir "$work_dir"
trap - EXIT
unset SHM_CONFIG_KEY SHM_CONFIG_NAME SHM_CONFIG_URL
exec nginx -g "daemon off;"
