#!/usr/bin/env bash
set -euo pipefail

: "${ANDROID_LAB_ROOT:?}"
LAB="$ANDROID_LAB_ROOT"
WEB_PORT="${MITM_WEB_PORT:-8081}"
PROXY_PORT="${MITM_PORT:-8080}"
WEB_URL="http://127.0.0.1:${WEB_PORT}/?token=android-lab"

mitmweb \
  --set "confdir=$LAB/.state/mitmproxy" \
  --set listen_host=127.0.0.1 \
  --set "listen_port=$PROXY_PORT" \
  --set web_open_browser=false \
  --set web_password=android-lab \
  --set "web_port=$WEB_PORT" &
MITM_PID=$!

cleanup() {
  kill "$MITM_PID" 2>/dev/null || true
  wait "$MITM_PID" 2>/dev/null || true
}
trap cleanup TERM INT EXIT

(
  for _ in $(seq 1 100); do
    if curl -fsS -o /dev/null "$WEB_URL" 2>/dev/null; then
      if command -v notify-send >/dev/null 2>&1; then
        notify-send "Android lab mitmweb" "$WEB_URL" || true
      fi
      if command -v xdg-open >/dev/null 2>&1; then
        xdg-open "$WEB_URL" >/dev/null 2>&1 || true
      fi
      exit 0
    fi
    sleep 0.2
  done
) &

wait "$MITM_PID"
