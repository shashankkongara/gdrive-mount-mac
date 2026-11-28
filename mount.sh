#!/bin/bash
# Run by launchd at login. Mounts the Shared Drive with the gdstream engine.
# gdstream wipes its block cache every time it starts, so the cache never
# survives a reboot (or a restart of the mount).
set -u
APP="$HOME/Library/Application Support/GDriveMount"
ENGINE="$APP/bin/gdstream"
CONF="$APP/rclone.conf"          # Google sign-in (created by rclone during setup)
CACHE="$HOME/Library/Caches/GDriveMount"
MNT="$HOME/GDrive"
LOG="$HOME/Library/Logs/GDriveMount.log"

# Fresh log after each reboot.
BOOT="$(sysctl -n kern.boottime | sed -E 's/.*sec = ([0-9]+).*/\1/')"
if [ "$(cat "$APP/last_boot" 2>/dev/null)" != "$BOOT" ]; then
  rm -rf "$CACHE"
  : > "$LOG"
  echo "$BOOT" > "$APP/last_boot"
fi
mkdir -p "$CACHE" "$MNT"

# Cache limit: 25% of free disk, between 20 and 150 GB. Cache files are sparse:
# a 90 GB movie only uses disk for the parts actually played.
FREE_G=$(df -g "$HOME" | awk 'NR==2 {print $4}')
MAX_G=$(( FREE_G / 4 )); [ "$MAX_G" -lt 20 ] && MAX_G=20; [ "$MAX_G" -gt 150 ] && MAX_G=150

# Clear a stale mount left from a crash.
if mount | grep -q " on $MNT "; then
  umount "$MNT" 2>/dev/null || diskutil unmount force "$MNT" >/dev/null 2>&1 || true
fi

# Wait for network (up to 60s).
for _ in $(seq 1 30); do
  curl -s --max-time 3 -o /dev/null https://www.googleapis.com && break
  sleep 2
done

exec "$ENGINE" \
  -config "$CONF" \
  -mount "$MNT" \
  -cache "$CACHE/blocks" \
  -cache-max-gb "$MAX_G" \
  -ahead-mb 1024 \
  -workers 8 \
  >> "$LOG" 2>&1
