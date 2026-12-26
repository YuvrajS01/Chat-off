#!/usr/bin/env bash
# Sends the relay and the built web app to a server running Coolify, and starts
# them. Secrets are made on the server the first time and never leave it.
#   ./push.sh root@server chat.example.com 203.0.113.10
set -euo pipefail
host=${1:?user@server} domain=${2:?domain} ip=${3:?public IP}
cd "$(dirname "$0")/.."
[ -f app/build/web/main.dart.js ] || { echo "Run app/tool/build_web.sh first." >&2; exit 1; }
[[ $domain =~ ^[a-z0-9.-]+$ && $ip =~ ^[0-9.]+$ ]] || { echo "Check the domain and address." >&2; exit 1; }

# The fallback fonts are most of the size and carry their version in their
# names, so they are sent only when that list changes.
fonts=$(cd app/build/web/fonts && find . -type f | sort | sha256sum | cut -c1-16)
skip=()
[ "$(ssh "$host" 'cat /opt/tacitly/fonts.version 2>/dev/null || true')" = "$fonts" ] && skip=(--exclude='app/build/web/fonts')

tar -cz --exclude='server/data' --exclude='deploy/.env' "${skip[@]}" server deploy app/build/web |
  ssh "$host" 'set -e; umask 022; mkdir -p /opt/tacitly/next; tar -xz -C /opt/tacitly/next --no-same-owner'
ssh "$host" bash -s -- "$domain" "$ip" "$fonts" <<'REMOTE'
set -euo pipefail
cd /opt/tacitly
mkdir -p server deploy app/build/web
# The web app is copied over in place, so its mounted folder stays the same one.
rm -f server/*.go # so that files removed from the project are gone here too
cp -rT next/server server; cp -rT next/deploy deploy; cp -rT next/app/build/web app/build/web
echo "$3" > fonts.version
cd deploy
if [ ! -f .env ]; then
  (umask 077; printf 'DOMAIN=%s\nPUBLIC_IP=%s\nTURN_SECRET=%s\nJOIN_CODE=%s\n' "$1" "$2" "$(openssl rand -hex 32)" "$(openssl rand -hex 6)" > .env)
fi
docker compose -f compose.yaml -f coolify.yaml up -d --build --quiet-pull
docker compose -f compose.yaml -f coolify.yaml ps
REMOTE
