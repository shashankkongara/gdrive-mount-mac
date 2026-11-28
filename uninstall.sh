#!/bin/bash
# Removes GDriveMount (keeps FUSE-T, which other apps may use).
LABEL="com.gdrivemount.agent"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
MNT="$HOME/GDrive"
pkill -x GDriveMount 2>/dev/null
launchctl bootout "gui/$(id -u)" "$PLIST" 2>/dev/null
umount "$MNT" 2>/dev/null || diskutil unmount force "$MNT" >/dev/null 2>&1
rm -f "$PLIST" "$HOME/.local/bin/gdrivemount"
rm -rf /Applications/GDriveMount.app "$HOME/Applications/GDriveMount.app"
rm -rf "$HOME/Library/Caches/GDriveMount" "$HOME/Library/Application Support/GDriveMount" \
       "$HOME/Library/Logs/GDriveMount.log" "$HOME/Library/Logs/GDriveMount.launchd.log"
rmdir "$MNT" 2>/dev/null
echo "GDriveMount removed. (FUSE-T left installed; your Google Cloud project is untouched.)"
