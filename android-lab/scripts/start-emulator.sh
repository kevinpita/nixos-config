#!/usr/bin/env bash
set -euo pipefail

: "${ANDROID_LAB_ROOT:?}"
: "${ANDROID_AVD_HOME:?}"
: "${ANDROID_SERIAL:?}"

LAB="$ANDROID_LAB_ROOT"
AVD_NAME="${LAB_AVD_NAME:-android-lab}"

mkdir -p "$ANDROID_AVD_HOME" "$LAB/.state/android" "$LAB/.state/mitmproxy"

set_config() {
  local key="$1" value="$2" file="$3"
  if grep -q "^${key}[[:space:]]*=" "$file"; then
    sed -i "s|^${key}[[:space:]]*=.*|${key} = ${value}|" "$file"
  else
    echo "${key} = ${value}" >> "$file"
  fi
}

if ! avdmanager list avd 2>/dev/null | grep -q "Name: ${AVD_NAME}"; then
  echo "[lab] creating AVD ${AVD_NAME}"
  echo "no" | avdmanager create avd \
    --name "$AVD_NAME" \
    --package "system-images;android-35;google_apis;x86_64" \
    --device pixel_7 \
    --path "$ANDROID_AVD_HOME/$AVD_NAME.avd" \
    --force
fi

config="$ANDROID_AVD_HOME/$AVD_NAME.avd/config.ini"
set_config hw.keyboard yes "$config"
set_config hw.gpu.enabled yes "$config"
set_config hw.gpu.mode auto "$config"
set_config hw.ramSize 4096 "$config"

adb -s "$ANDROID_SERIAL" start-server >/dev/null 2>&1 || true

EMULATOR_LOG="$LAB/.state/emulator.log"

echo "[lab] starting emulator on $ANDROID_SERIAL"
emulator -avd "$AVD_NAME" \
  -port 5554 \
  -no-boot-anim \
  -no-snapshot \
  -writable-system \
  -http-proxy "http://127.0.0.1:${MITM_PORT:-8080}" >"$EMULATOR_LOG" 2>&1 &
EMU_PID=$!

cleanup() {
  adb -s "$ANDROID_SERIAL" emu kill >/dev/null 2>&1 || true
  for _ in $(seq 1 10); do
    kill -0 "$EMU_PID" 2>/dev/null || break
    sleep 1
  done
  kill "$EMU_PID" 2>/dev/null || true
}
trap cleanup TERM INT EXIT

echo "[lab] waiting for Android boot to complete"
until [ "$(adb -s "$ANDROID_SERIAL" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ] &&
  adb -s "$ANDROID_SERIAL" shell service check activity 2>/dev/null | grep -q ': found'; do
  if ! kill -0 "$EMU_PID" 2>/dev/null; then
    echo "[lab] emulator exited before boot completed; last log lines:" >&2
    tail -n 30 "$EMULATOR_LOG" >&2
    exit 1
  fi
  sleep 2
done

# First boots can restart SystemServer once; wait for a stable PID before
# applying root/proxy/CA changes and installing packages.
echo "[lab] waiting for Android system services to settle"
for _ in 1 2 3 4 5; do
  first_pid="$(adb -s "$ANDROID_SERIAL" shell pidof system_server 2>/dev/null | tr -d '\r' || true)"
  sleep 2
  second_pid="$(adb -s "$ANDROID_SERIAL" shell pidof system_server 2>/dev/null | tr -d '\r' || true)"
  if [ -n "$first_pid" ] && [ "$first_pid" = "$second_pid" ] &&
    adb -s "$ANDROID_SERIAL" shell service check activity 2>/dev/null | grep -q ': found'; then
    break
  fi
done

bash "$LAB/scripts/configure-device.sh"

echo "[lab] ready: mitmweb http://127.0.0.1:${MITM_WEB_PORT:-8081}/?token=android-lab (proxy 127.0.0.1:${MITM_PORT:-8080})"

wait "$EMU_PID"
