#!/usr/bin/env bash
# Builds the web app so that it loads nothing from other companies' servers.
# RELAY may be set when the app is hosted somewhere other than the relay.
set -euo pipefail
cd "$(dirname "$0")/.."
./tool/fetch_assets.sh

# Emoji and non-Latin fonts. Browsers download only the pieces a page needs.
sdk=$(dirname "$(dirname "$(readlink -f "$(command -v flutter)")")")
list="$sdk/bin/cache/flutter_web_sdk/lib/_engine/engine/font_fallback_data.dart"
[ -f "$list" ] || flutter precache --web
mkdir -p .cache/fonts
grep -oE "'[a-z0-9]+/v[0-9]+/[^']+\.(woff2|ttf|otf)'" "$list" | tr -d "'" | sort -u > .cache/fonts.txt
[ -s .cache/fonts.txt ] || { echo "no fallback fonts found in $list" >&2; exit 1; }
while read -r f; do
  [ -s ".cache/fonts/$f" ] || printf 'url = "https://fonts.gstatic.com/s/%s"\noutput = ".cache/fonts/%s"\n' "$f" "$f"
done < .cache/fonts.txt > .cache/fonts.curl
if [ -s .cache/fonts.curl ]; then
  curl -sSfL --parallel --parallel-max 24 --create-dirs --retry 3 -K .cache/fonts.curl
fi

flutter build web --release --no-web-resources-cdn --no-wasm-dry-run ${RELAY:+--dart-define=RELAY="$RELAY"} "$@"
cp -rT .cache/fonts build/web/fonts
echo "built: $(du -sh build/web | cut -f1) in build/web"
