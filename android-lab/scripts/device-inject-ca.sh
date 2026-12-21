#!/system/bin/sh
# Runs on the Android device as root. Injects the mitmproxy CA into the
# system trust store and into the mount namespace of Zygote and running apps
# (Android 14+ stores system CAs in the Conscrypt APEX).
set -eu

CERT_PATH="$1"
APEX_DIR="/apex/com.android.conscrypt/cacerts"
SYSTEM_DIR="/system/etc/security/cacerts"
TMP_DIR="/data/local/tmp/android-lab-cacerts"

if [ ! -d "$APEX_DIR" ]; then
  echo "[lab] missing $APEX_DIR (requires Android 14+)" >&2
  exit 1
fi

rm -rf "$TMP_DIR"
mkdir -p -m 700 "$TMP_DIR"
cp "$APEX_DIR"/* "$TMP_DIR"/

mount -t tmpfs tmpfs "$SYSTEM_DIR"
chown root:root "$SYSTEM_DIR"
chmod 755 "$SYSTEM_DIR"
chcon u:object_r:system_file:s0 "$SYSTEM_DIR"
mv "$TMP_DIR"/* "$SYSTEM_DIR"/
cp "$CERT_PATH" "$SYSTEM_DIR"/
chown root:root "$SYSTEM_DIR"/*
chmod 644 "$SYSTEM_DIR"/*
chcon u:object_r:system_file:s0 "$SYSTEM_DIR"/*

Z_PIDS=""
for process_name in zygote zygote64 zygote_secondary webview_zygote; do
  Z_PIDS="$Z_PIDS $(pidof "$process_name" 2>/dev/null || true)"
done

if [ -z "$(echo "$Z_PIDS" | tr -d ' ')" ]; then
  echo "[lab] no zygote process found" >&2
  exit 1
fi

# Make future zygotes inherit the CA mount after a soft restart.
nsenter --mount=/proc/1/ns/mnt -- /bin/mount --bind "$SYSTEM_DIR" "$APEX_DIR" ||
  echo "[lab] warning: could not bind-mount CA into init namespace" >&2

for z in $Z_PIDS; do
  nsenter --mount="/proc/$z/ns/mnt" -- /bin/mount --bind "$SYSTEM_DIR" "$APEX_DIR"
done

APP_PIDS=""
for z in $Z_PIDS; do
  CHILDREN="$(ps -o PID,PPID 2>/dev/null | while read -r pid ppid; do
    if [ "$ppid" = "$z" ]; then
      echo "$pid"
    fi
  done)"
  APP_PIDS="$APP_PIDS $CHILDREN"
done

for pid in $APP_PIDS; do
  [ -n "$pid" ] || continue
  (nsenter --mount="/proc/$pid/ns/mnt" -- /bin/mount --bind "$SYSTEM_DIR" "$APEX_DIR" 2>/dev/null || true) &
done
wait || true

CERT_NAME="$(basename "$CERT_PATH")"
for z in $Z_PIDS; do
  if ! nsenter --mount="/proc/$z/ns/mnt" -- ls "$APEX_DIR" | grep -qx "$CERT_NAME"; then
    echo "[lab] CA is not visible in PID $z namespace" >&2
    exit 1
  fi
done

echo "[lab] certificate injected into system store and app namespaces"
