#!/usr/bin/env bash
# Gathers what a release on GitHub needs, so that "Check for updates" in
# Settings finds it. Run it after build_apk.sh.
#   ./tool/offer_update.sh [notes.txt]
#   gh release create v1.2.3 build/release/*
# Each line of the notes is one thing that is new.
set -euo pipefail
notes=${1:+$(realpath "$1")}
cd "$(dirname "$0")/.."
abi=arm64-v8a
apk=build/app/outputs/flutter-apk/app-$abi-release.apk to=build/release
[ -f "$apk" ] || { echo "Run tool/build_apk.sh first." >&2; exit 1; }
version=$(sed -n 's/^version: \([0-9.]*\).*/\1/p' pubspec.yaml)
# Phones would download an older one, only to find that it is not newer.
built=$(sed -n 's/.*"versionName": "\([^"]*\)".*/\1/p' build/app/outputs/apk/release/output-metadata.json | head -1)
[ "$built" = "$version" ] || { echo "The app is version $built, but pubspec.yaml says $version. Run tool/build_apk.sh again." >&2; exit 1; }
name=tacitly-$version.apk
mkdir -p "$to"
rm -f "$to"/tacitly-*.apk "$to"/tacitly-*.apk.sha256 "$to/update.json"
cp "$apk" "$to/$name"
(cd "$to" && sha256sum "$name" > "$name.sha256")
VERSION=$version ABI=$abi NOTES=$notes python3 -I - "$to" "$name" <<'PY'
import hashlib, json, os, sys
to, name = sys.argv[1:]
app = open(f'{to}/{name}', 'rb').read()
notes = open(os.environ['NOTES'], encoding='utf-8').read() if os.environ['NOTES'] else ''
json.dump({'version': os.environ['VERSION'], 'abi': os.environ['ABI'], 'size': len(app), 'sha256': hashlib.sha256(app).hexdigest(),
           'notes': [n.strip() for n in notes.splitlines() if n.strip()]}, open(f'{to}/update.json', 'w', encoding='utf-8'), ensure_ascii=False, indent=1)
PY
echo "ready for the release v$version, in app/$to:"
ls "$to"
