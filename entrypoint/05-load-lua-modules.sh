#!/bin/sh
set -eu

NGINX_CONF="/etc/nginx/nginx.conf"

if ! grep -qF 'load_module modules/ndk_http_module.so;' "$NGINX_CONF"; then
    sed -i '1i load_module modules/ndk_http_module.so;' "$NGINX_CONF"
fi

if ! grep -qF 'load_module modules/ngx_http_lua_module.so;' "$NGINX_CONF"; then
    sed -i '/^load_module modules\/ndk_http_module.so;/a load_module modules/ngx_http_lua_module.so;' "$NGINX_CONF"
fi
