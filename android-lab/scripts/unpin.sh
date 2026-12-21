#!/usr/bin/env bash
set -euo pipefail

: "${ANDROID_LAB_ROOT:?}"

if [ $# -lt 1 ]; then
  echo "usage: lab-unpin <package-id> [extra frida args...]" >&2
  exit 2
fi

PACKAGE="$1"
shift
SCRIPT="$ANDROID_LAB_ROOT/frida/ssl-unpin.js"

[ -f "$SCRIPT" ] || { echo "[lab] missing $SCRIPT" >&2; exit 1; }

exec frida -U -f "$PACKAGE" -l "$SCRIPT" "$@"
