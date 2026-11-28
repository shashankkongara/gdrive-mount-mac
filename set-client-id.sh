#!/bin/bash
# Switch GDriveMount to your own Google OAuth client (your own API quota).
set -e
R="$HOME/Library/Application Support/GDriveMount/bin/rclone"
C="$HOME/Library/Application Support/GDriveMount/rclone.conf"
echo "Paste the values from Google Cloud Console → Clients → your Desktop client."
read -r -p "Client ID: " CID
read -r -p "Client secret: " CSEC
[ -n "$CID" ] && [ -n "$CSEC" ] || { echo "Both values are required."; exit 1; }
"$HOME/.local/bin/gdrivemount" stop >/dev/null 2>&1 || true
"$R" --config "$C" config update gdrive client_id="$CID" client_secret="$CSEC" --non-interactive >/dev/null
echo
echo "A browser will open — sign in again and click Allow."
echo "(If you see 'Google hasn't verified this app': click Advanced → Go to GDriveMount.)"
"$R" --config "$C" config reconnect gdrive: --auto-confirm
chmod 600 "$C"
"$HOME/.local/bin/gdrivemount" start
echo "Done — now using your own Google quota."
