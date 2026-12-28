#!/usr/bin/env bash
# Puts the Android app beside the web app, where "Check for updates" in Settings
# finds it. Run it after build_web.sh and build_apk.sh, then deploy as usual.
#   ./tool/offer_update.sh [notes.txt]
# Each line of the notes is one thing that is new.
set -euo pipefail
notes=${1:+$(realpath "$1")}
cd "$(dirname "$0")/.."
abi=arm64-v8a
apk=build/app/outputs/flutter-apk/app-$abi-release.apk to=build/web/app
[ -f "$apk" ] || { echo "Run tool/build_apk.sh first." >&2; exit 1; }
[ -f build/web/index.html ] || { echo "Run tool/build_web.sh first." >&2; exit 1; }
version=$(sed -n 's/^version: \([0-9.]*\).*/\1/p' pubspec.yaml)
# Phones would download an older one, only to find that it is not newer.
built=$(sed -n 's/.*"versionName": "\([^"]*\)".*/\1/p' build/app/outputs/apk/release/output-metadata.json | head -1)
[ "$built" = "$version" ] || { echo "The app is version $built, but pubspec.yaml says $version. Run tool/build_apk.sh again." >&2; exit 1; }
mkdir -p "$to"
cp "$apk" "$to/tacitly.apk"
VERSION=$version ABI=$abi NOTES=$notes python3 -I - "$to" <<'PY'
import hashlib, json, os, sys
to = sys.argv[1]
app = open(f'{to}/tacitly.apk', 'rb').read()
notes = open(os.environ['NOTES'], encoding='utf-8').read() if os.environ['NOTES'] else ''
json.dump({'version': os.environ['VERSION'], 'abi': os.environ['ABI'], 'size': len(app), 'sha256': hashlib.sha256(app).hexdigest(),
           'notes': [n.strip() for n in notes.splitlines() if n.strip()]}, open(f'{to}/update.json', 'w', encoding='utf-8'), ensure_ascii=False, indent=1)
PY
echo "offering $version for $abi, $(du -h "$to/tacitly.apk" | cut -f1)"
