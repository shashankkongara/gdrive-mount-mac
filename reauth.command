#!/bin/bash
# Opened by the menu bar app ("Sign in to Google again…").
R="$HOME/Library/Application Support/GDriveMount/bin/rclone"
C="$HOME/Library/Application Support/GDriveMount/rclone.conf"
echo "Signing in to Google again — a browser window will open."
echo "(If Google says the app isn't verified: Advanced → Go to GDriveMount → Allow.)"
echo
if "$R" --config "$C" config reconnect gdrive: --auto-confirm; then
  chmod 600 "$C"
  "$HOME/.local/bin/gdrivemount" restart
  echo; echo "Done — you can close this window."
else
  echo; echo "Sign-in failed. Close this window and try again."
fi
