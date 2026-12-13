#!/bin/sh
set +x
set -eu

CONF="/etc/crowdsec/bouncers/crowdsec-nginx-bouncer.conf.local"

if [ -e "$CONF" ]; then
    echo "crowdsec-nginx-bouncer.conf.local already exists. Skipping..."
    exit 0
fi

: "${CROWDSEC_NGINX_API_KEY:?API key required}"

umask 077

printf 'API_KEY=%s\n' "$CROWDSEC_NGINX_API_KEY" > "$CONF"