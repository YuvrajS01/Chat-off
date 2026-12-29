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

base=/v-$(date +%s)/
flutter build web --release --no-web-resources-cdn --no-wasm-dry-run ${RELAY:+--dart-define=RELAY="$RELAY"} --dart-define=WEB_BASE="$base" "$@"
cp -rT .cache/fonts build/web/fonts
sed -i "s#@BASE@#$base#g" build/web/flutter_bootstrap.js
# Asked for up front, so they arrive together instead of one after another.
preload=
for f in pkg/vodozemac_bindings_dart_bg.wasm sqlite3.wasm drift_worker.js assets/assets/words.txt assets/assets/fonts/Geist.ttf assets/packages/lucide_icons_flutter/assets/lucide.ttf; do
  [ -f "build/web/$f" ] || { echo "missing $f" >&2; exit 1; }
  preload+="<link rel=\"preload\" as=\"fetch\" crossorigin=\"anonymous\" href=\"$base$f\">"
done
sed -i "s#<!--PRELOAD-->#$preload#" build/web/index.html
find build/web -name '*.br' -delete # An old one would hide the new file.
if command -v node >/dev/null; then node tool/compress.mjs build/web; else echo "node not found: skipping compression, first visits will be slower" >&2; fi
echo "built: $(du -sh build/web | cut -f1) in build/web"
