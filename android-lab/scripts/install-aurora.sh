#!/usr/bin/env bash
set -euo pipefail

: "${ANDROID_LAB_ROOT:?}"
: "${ANDROID_SERIAL:?}"

DIR="$ANDROID_LAB_ROOT/.state/apks"
mkdir -p "$DIR"

APK_PATH="$(curl -fsSL --retry 3 --retry-delay 2 https://auroraoss.com/api/files | jq -r '
  .. | objects
  | select(.name? | test("^AuroraStore-[0-9]+\\.[0-9]+\\.[0-9]+\\.apk$"))
  | .path
' | sort -V | tail -n1)"

if [ -z "$APK_PATH" ]; then
  echo "[lab] could not find an Aurora Store release" >&2
  exit 1
fi

FILE="$DIR/$(basename "$APK_PATH")"
if [ ! -s "$FILE" ]; then
  echo "[lab] downloading $(basename "$APK_PATH")"
  curl -fsSL --retry 3 --retry-delay 2 "https://auroraoss.com${APK_PATH}" -o "${FILE}.tmp"
  mv "${FILE}.tmp" "$FILE"
fi

adb -s "$ANDROID_SERIAL" install -r "$FILE"
