#!/usr/bin/env bash
# Builds the Android app for one server. Without its address, people would have
# to type it, and its invite links would not open in the app.
#   RELAY=https://chat.example.com ./tool/build_apk.sh [android-arm64]
set -euo pipefail
cd "$(dirname "$0")/.."
[[ ${RELAY:-} =~ ^https://[a-z0-9.-]+$ ]] || { echo "Set RELAY to your server, such as https://chat.example.com" >&2; exit 1; }
flutter build apk --release --split-per-abi ${1:+--target-platform "$1"} --dart-define=RELAY="$RELAY"
