#!/bin/sh
set +x
set -eu

CONF="/etc/crowdsec/bouncers/crowdsec-nginx-bouncer.conf.local"

if [ -e "$CONF" ]; then
    echo "crowdsec-nginx-bouncer.conf.local already exists. Skipping..."
    exit 0
fi

if [ -z "${CROWDSEC_NGINX_API_KEY:-}" ]; then
    exit 0
fi

umask 077

printf 'API_KEY=%s\n' "$CROWDSEC_NGINX_API_KEY" > "$CONF"