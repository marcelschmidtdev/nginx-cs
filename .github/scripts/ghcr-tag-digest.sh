#!/usr/bin/env bash
set -euo pipefail

tag="$1"
repository="${IMAGE#ghcr.io/}"
reference="${IMAGE}:${tag}"
curl_options=(--silent --show-error --connect-timeout 10 --max-time 30 --retry 3 --retry-max-time 60 --retry-connrefused)

token_response=$(curl "${curl_options[@]}" --fail \
    --user "${GITHUB_ACTOR}:${GHCR_TOKEN}" \
    --get --data-urlencode 'service=ghcr.io' --data-urlencode "scope=repository:${repository}:pull" \
    https://ghcr.io/token)
token=$(jq -er '(.token // .access_token) | strings | select(length > 0)' <<< "$token_response")

body=$(mktemp)
trap 'rm -f "$body"' EXIT
response=$(curl "${curl_options[@]}" \
    --header "Authorization: Bearer $token" \
    --header 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.docker.distribution.manifest.v2+json' \
    --output "$body" --write-out '%{http_code} %header{docker-content-digest}' \
    "https://ghcr.io/v2/${repository}/manifests/${tag}")
read -r status digest <<< "$response"

if [[ "$status" == 200 && "$digest" =~ ^sha256:[0-9a-f]{64}$ ]]; then
    printf '%s\n' "$digest"
elif [[ "$status" == 404 ]] &&
    jq -e '.errors | type == "array" and length > 0 and all(.[]; .code == "MANIFEST_UNKNOWN" or .code == "NAME_UNKNOWN")' "$body" >/dev/null 2>&1; then
    exit 0
else
    printf 'GHCR manifest lookup failed for %s (HTTP %s)\n' "$reference" "$status" >&2
    exit 1
fi
