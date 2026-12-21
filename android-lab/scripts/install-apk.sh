#!/usr/bin/env bash
set -euo pipefail

: "${ANDROID_SERIAL:?}"

if [ $# -lt 1 ]; then
  echo "usage: lab-install <app.apk> [more.apk ...]" >&2
  exit 2
fi

for apk in "$@"; do
  [ -f "$apk" ] || { echo "[lab] no such file: $apk" >&2; exit 1; }
  adb -s "$ANDROID_SERIAL" install -r "$apk"
done
