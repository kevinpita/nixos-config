#!/usr/bin/env bash
set -euo pipefail

: "${ANDROID_LAB_ROOT:?}"
: "${ANDROID_SERIAL:?}"
: "${MITM_PORT:=8080}"

LAB="$ANDROID_LAB_ROOT"
CERT="$LAB/.state/mitmproxy/mitmproxy-ca-cert.pem"

echo "[lab] waiting for mitmproxy CA certificate"
for _ in $(seq 1 60); do
  [ -f "$CERT" ] && break
  sleep 2
done
if [ ! -f "$CERT" ]; then
  echo "[lab] mitmproxy CA certificate not found at $CERT" >&2
  exit 1
fi

echo "[lab] enabling root adb"
adb -s "$ANDROID_SERIAL" root >/dev/null 2>&1 || true
adb -s "$ANDROID_SERIAL" wait-for-device
if [ "$(adb -s "$ANDROID_SERIAL" shell id -u | tr -d '\r')" != "0" ]; then
  echo "[lab] adb root failed; use an image that allows adb root (google_apis)" >&2
  exit 1
fi

echo "[lab] setting system proxy to 10.0.2.2:${MITM_PORT}"
adb -s "$ANDROID_SERIAL" shell settings put global http_proxy "10.0.2.2:${MITM_PORT}"

HASH="$(openssl x509 -inform PEM -subject_hash_old -in "$CERT" | head -n1)"
DEVICE_CERT="/data/local/tmp/${HASH}.0"
echo "[lab] installing mitmproxy CA as system CA (${HASH}.0)"
adb -s "$ANDROID_SERIAL" push "$CERT" "$DEVICE_CERT" >/dev/null
adb -s "$ANDROID_SERIAL" push "$LAB/scripts/device-inject-ca.sh" /data/local/tmp/android-lab-inject-ca.sh >/dev/null
adb -s "$ANDROID_SERIAL" shell "chmod 644 '$DEVICE_CERT' && sh /data/local/tmp/android-lab-inject-ca.sh '$DEVICE_CERT'"

# Chrome enforces Certificate Transparency for system CAs on Android. Trust the
# mitmproxy CA explicitly so Custom Tabs and WebViews accept intercepted HTTPS.
echo "[lab] configuring Chromium to trust the mitmproxy CA"
SPKI="$(openssl x509 -in "$CERT" -pubkey -noout |
  openssl pkey -pubin -outform der |
  openssl dgst -sha256 -binary |
  openssl enc -base64 | tr -d '\r\n')"
CHROME_FLAGS="chrome --ignore-certificate-errors-spki-list=${SPKI}"
for path in \
  /data/local/chrome-command-line \
  /data/local/android-webview-command-line \
  /data/local/webview-command-line \
  /data/local/content-shell-command-line \
  /data/local/tmp/chrome-command-line \
  /data/local/tmp/android-webview-command-line \
  /data/local/tmp/webview-command-line \
  /data/local/tmp/content-shell-command-line; do
  printf '%s\n' "$CHROME_FLAGS" |
    adb -s "$ANDROID_SERIAL" shell "cat > '$path' && chmod 555 '$path'"
done
adb -s "$ANDROID_SERIAL" shell am force-stop com.android.chrome >/dev/null 2>&1 || true

FRIDA_VERSION="$(frida --version | tr -d '\r')"
FRIDA_DIR="$LAB/.state/frida"
FRIDA_BIN="$FRIDA_DIR/frida-server-${FRIDA_VERSION}-android-x86_64"
if [ ! -x "$FRIDA_BIN" ]; then
  echo "[lab] downloading frida-server ${FRIDA_VERSION}"
  mkdir -p "$FRIDA_DIR"
  curl -fsSL --retry 3 \
    -o "${FRIDA_BIN}.xz" \
    "https://github.com/frida/frida/releases/download/${FRIDA_VERSION}/frida-server-${FRIDA_VERSION}-android-x86_64.xz"
  xz -df "${FRIDA_BIN}.xz"
  chmod +x "$FRIDA_BIN"
fi

echo "[lab] starting frida-server ${FRIDA_VERSION}"
if adb -s "$ANDROID_SERIAL" shell pidof frida-server >/dev/null 2>&1; then
  adb -s "$ANDROID_SERIAL" shell 'kill $(pidof frida-server)' >/dev/null 2>&1 || true
fi
adb -s "$ANDROID_SERIAL" push "$FRIDA_BIN" /data/local/tmp/frida-server >/dev/null
adb -s "$ANDROID_SERIAL" shell 'chmod 755 /data/local/tmp/frida-server'
adb -s "$ANDROID_SERIAL" shell '/data/local/tmp/frida-server >/dev/null 2>&1 &'
sleep 1
if ! adb -s "$ANDROID_SERIAL" shell pidof frida-server >/dev/null 2>&1; then
  echo "[lab] frida-server failed to start" >&2
  exit 1
fi

adb -s "$ANDROID_SERIAL" shell svc power stayon true >/dev/null 2>&1 || true
adb -s "$ANDROID_SERIAL" shell settings put system screen_off_timeout 2147483647 >/dev/null 2>&1 || true

if ! adb -s "$ANDROID_SERIAL" shell pm list packages 2>/dev/null | tr -d '\r' | grep -qx 'package:com.aurora.store'; then
  echo "[lab] installing Aurora Store"
  bash "$LAB/scripts/install-aurora.sh" || echo "[lab] Aurora Store install failed; run lab-aurora later" >&2
fi

echo "[lab] proxy, system CA, frida-server and Aurora Store are ready"
