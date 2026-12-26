#!/usr/bin/env bash
# Downloads the prebuilt WebAssembly and test libraries, pinned by checksum.
set -euo pipefail
cd "$(dirname "$0")/.."
VOD=https://github.com/famedly/dart-vodozemac/releases/download/v0.10.0
SQL=https://github.com/simolus3/sqlite3.dart/releases/download/sqlite3-3.9.4
DRIFT=https://github.com/simolus3/drift/releases/download/drift-2.36.0

get() { # url sha256 dest
  if [ -f "$3" ] && echo "$2  $3" | sha256sum -c --status; then return; fi
  mkdir -p "$(dirname "$3")"
  curl -sSfL "$1" -o "$3.part"
  echo "$2  $3.part" | sha256sum -c --quiet
  mv "$3.part" "$3"
}
get $VOD/vodozemac-web.zip de4a8c2973930429caaa0a6920bbca166199f9da681ed01b3ded0bebfb74100d .cache/vodozemac-web.zip &
get $VOD/libvodozemac_bindings_dart-linux-x64.so 64192d1bac134fa0e40cf468a73c4b10dd84f8e218fe5d6b9ed2643e46b60e26 .cache/libvodozemac_bindings_dart.so &
get $SQL/sqlite3.wasm fec1762150ee9d59a31c164b3b045fdf03f21e11420cb23c6ab174170e7918ca web/sqlite3.wasm &
get $DRIFT/drift_worker.js cebb509de894b51b0d3afb424a4c7576de42f0b0929a2f9fa83711fc029ff46d web/drift_worker.js &
get https://registry.npmjs.org/zxing-wasm/-/zxing-wasm-3.1.8.tgz 065e4b2a8130ea520428ca08510ca8ef48acb84d7900a64cfc1cf3909ed3695a .cache/zxing-wasm.tgz &
for j in $(jobs -p); do wait "$j"; done
mkdir -p web/pkg
unzip -qo .cache/vodozemac-web.zip -d web/pkg
rm -f web/pkg/package.json
printf '\nwindow.wasm_bindgen = wasm_bindgen;\n' >> web/pkg/vodozemac_bindings_dart.js
# The QR decoder normally comes from a CDN. Serve it, and the file it fetches, ourselves.
# The version has to match zxingWasmVersion in mobile_scanner.
mkdir -p web/zxing
tar -xzOf .cache/zxing-wasm.tgz package/dist/reader/zxing_reader.wasm > web/zxing/zxing_reader.wasm
tar -xzOf .cache/zxing-wasm.tgz package/dist/iife/reader/index.js |
  sed 's#`https://fastly.jsdelivr.net/npm/zxing-wasm@3.1.8/dist/${n\[1\]}/${e}`#`zxing/${e}`#' > web/zxing/reader.js
if grep -q jsdelivr web/zxing/reader.js; then echo "QR decoder still points at a CDN" >&2; exit 1; fi
echo "assets ready"
