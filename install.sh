#!/bin/bash
# GDriveMount installer — mounts a Google Drive folder / Shared Drive on macOS as
# a read-only streaming filesystem (RaiDrive-style). Cache is wiped on reboot.
#
# Usage:  bash install.sh "<Google Drive folder or Shared Drive link>"
#
# Optional environment variables (skip the prompts):
#   GDM_CLIENT_ID, GDM_CLIENT_SECRET   your Google OAuth "Desktop app" client
#   GDM_SKIP_IINA=1                    don't change IINA settings
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$HOME/Library/Application Support/GDriveMount"
BIN="$APP/bin"
CONF="$APP/rclone.conf"
MNT="$HOME/GDrive"
LABEL="com.gdrivemount.agent"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
REMOTE="gdrive"
GO_VERSION="1.24.7"

say()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
note() { printf '    %s\n' "$*"; }
die()  { printf '\n\033[1;31mError: %s\033[0m\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || die "This installer is for macOS."
ARCH="$(uname -m)"; [ "$ARCH" = "arm64" ] && RARCH="arm64" || RARCH="amd64"
mkdir -p "$BIN" "$MNT" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs" "$HOME/.local/bin"

# ---- 1. Which Drive folder? ---------------------------------------------------
LINK="${1:-}"
if [ -z "$LINK" ]; then
  echo "Paste the Google Drive link of the Shared Drive or folder to mount"
  read -r -p "(e.g. https://drive.google.com/drive/folders/0A...): " LINK
fi
ID="$(printf '%s' "$LINK" | sed -nE 's#.*folders/([A-Za-z0-9_-]+).*#\1#p')"
[ -z "$ID" ] && ID="$(printf '%s' "$LINK" | sed -nE 's#.*[?&]id=([A-Za-z0-9_-]+).*#\1#p')"
[ -z "$ID" ] && printf '%s' "$LINK" | grep -Eq '^[A-Za-z0-9_-]{10,}$' && ID="$LINK"
[ -n "$ID" ] || die "Could not find a folder ID in: $LINK"
# Shared Drive root IDs are 19 chars starting with 0A; anything else is a folder.
if printf '%s' "$ID" | grep -Eq '^0A[A-Za-z0-9_-]{17}$'; then
  DRIVE_OPTS=(team_drive="$ID" root_folder_id=""); say "Target: Shared Drive $ID"
else
  DRIVE_OPTS=(root_folder_id="$ID" team_drive=""); say "Target: folder $ID"
fi

# ---- 2. Apple command-line tools (compiler for the engine and the app) --------
if ! xcode-select -p >/dev/null 2>&1 || ! xcrun --find swiftc >/dev/null 2>&1; then
  say "Installing Apple Command Line Tools"
  xcode-select --install 2>/dev/null || true
  die "Finish the Command Line Tools installer window, then run this script again."
fi

# ---- 3. FUSE-T (filesystem driver, no kernel extension) ----------------------
if [ -e /usr/local/lib/libfuse-t.dylib ]; then
  say "FUSE-T already installed"
else
  say "Installing FUSE-T (you'll be asked for your Mac password)"
  PKG_URL="$(curl -fsSL https://api.github.com/repos/macos-fuse-t/fuse-t/releases/latest \
             | grep -Eo '"browser_download_url": *"[^"]+\.pkg"' | head -1 | sed -E 's/.*"(https[^"]+)"/\1/')"
  [ -n "$PKG_URL" ] || die "Could not find the FUSE-T download. Install it from https://www.fuse-t.org and re-run."
  TMPD="$(mktemp -d)"; curl -fL --progress-bar -o "$TMPD/fuse-t.pkg" "$PKG_URL"
  sudo installer -pkg "$TMPD/fuse-t.pkg" -target /
  rm -rf "$TMPD"
fi

# ---- 4. rclone (only used for the Google sign-in flow) ------------------------
if [ -x "$BIN/rclone" ]; then
  say "rclone already installed"
else
  say "Downloading rclone (used for Google sign-in)"
  TMPD="$(mktemp -d)"
  curl -fL --progress-bar -o "$TMPD/rclone.zip" "https://downloads.rclone.org/rclone-current-osx-$RARCH.zip"
  unzip -q "$TMPD/rclone.zip" -d "$TMPD"
  cp "$TMPD"/rclone-*/rclone "$BIN/rclone"
  chmod +x "$BIN/rclone"; xattr -d com.apple.quarantine "$BIN/rclone" 2>/dev/null || true
  rm -rf "$TMPD"
fi
RCLONE="$BIN/rclone"

# ---- 5. Build the gdstream engine and the menu bar app ------------------------
GO="$(command -v go || true)"
if [ -z "$GO" ]; then
  GO="$APP/toolchain/go/bin/go"
  if [ ! -x "$GO" ]; then
    say "Downloading Go $GO_VERSION (to build the streaming engine; no admin needed)"
    mkdir -p "$APP/toolchain"
    curl -fL --progress-bar "https://go.dev/dl/go$GO_VERSION.darwin-$RARCH.tar.gz" | tar xz -C "$APP/toolchain"
  fi
fi
say "Building streaming engine"
(cd "$HERE/engine" && GOTOOLCHAIN=local CGO_ENABLED=1 "$GO" build -o "$BIN/gdstream" .)
say "Building menu bar app"
APP_PATH="$(bash "$HERE/menubar/build.sh" | tail -1)"
note "Installed $APP_PATH"

# ---- 6. Your own Google client ID + sign-in -----------------------------------
conf_get() { "$RCLONE" --config "$CONF" config show "$REMOTE" 2>/dev/null | sed -nE "s/^$1 = (.*)$/\1/p"; }
HAVE_REMOTE=0; "$RCLONE" --config "$CONF" listremotes 2>/dev/null | grep -qx "$REMOTE:" && HAVE_REMOTE=1
CID="${GDM_CLIENT_ID:-}"; CSEC="${GDM_CLIENT_SECRET:-}"
[ -z "$CID" ] && [ "$HAVE_REMOTE" = 1 ] && CID="$(conf_get client_id)" && CSEC="$(conf_get client_secret)"

if [ -z "$CID" ]; then
  say "Google client ID needed (one-time, ~5 minutes)"
  cat <<'EOF'
    SET UP ON ANOTHER MAC BEFORE? Skip the steps below. Paste your saved Client
    ID and secret, or create a new "Desktop app" client in the same project.

    The engine uses your own Google API quota. rclone's shared one is rate-limited
    and is being retired. In a browser signed in to the account that can see the drive:

     1. console.cloud.google.com → project picker → New project "GDriveMount" → Create
     2. Search "Google Drive API" → Enable
     3. Google Auth Platform → Get started: app name GDriveMount, your email,
        Audience: External, contact email → Create
     4. Branding → add a home page, a privacy policy link and the authorised
        domain (public pages on a domain you own) → Save
     5. Audience → Publish app → status "In production"
        (in Testing, Google makes you sign in again every 7 days)
     6. Clients → Create client → Application type "Desktop app" → Create
EOF
  echo
  read -r -p "    Client ID: " CID
  read -r -p "    Client secret: " CSEC
  [ -n "$CID" ] && [ -n "$CSEC" ] || die "Both the client ID and secret are required."
fi

if [ "$HAVE_REMOTE" = 1 ] && [ "$(conf_get client_id)" = "$CID" ] && [ -n "$(conf_get token)" ]; then
  say "Google sign-in already set up"
  "$RCLONE" --config "$CONF" config update "$REMOTE" "${DRIVE_OPTS[@]}" --non-interactive >/dev/null
else
  say "Sign in to Google — a browser window will open"
  note "Pick the account that can see the drive. If Google says the app isn't verified:"
  note "Advanced → Go to GDriveMount → Allow."
  [ "$HAVE_REMOTE" = 1 ] && "$RCLONE" --config "$CONF" config delete "$REMOTE"
  "$RCLONE" --config "$CONF" config create "$REMOTE" drive \
      client_id="$CID" client_secret="$CSEC" scope=drive.readonly \
      skip_gdocs=true "${DRIVE_OPTS[@]}" >/dev/null
fi
chmod 600 "$CONF"

say "Checking access to the drive"
LISTING="$("$RCLONE" --config "$CONF" lsf "$REMOTE:" --max-depth 1 2>&1)" \
  || die "Could not list the drive. Make sure you signed in with an account that can see it.
$LISTING"
printf '%s\n' "$LISTING" | grep -v NOTICE | sed -n '1,5p' | sed 's/^/    /'

# ---- 7. Install scripts + auto-start at login --------------------------------
for f in mount.sh uninstall.sh set-client-id.sh reauth.command; do
  cp "$HERE/$f" "$APP/$f"; chmod +x "$APP/$f"
done
cp "$HERE/gdrivemount" "$HOME/.local/bin/gdrivemount"; chmod +x "$HOME/.local/bin/gdrivemount"

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>/bin/bash</string><string>$APP/mount.sh</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>15</integer>
  <key>ProcessType</key><string>Interactive</string>
  <key>StandardOutPath</key><string>$HOME/Library/Logs/GDriveMount.launchd.log</string>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/GDriveMount.launchd.log</string>
</dict>
</plist>
EOF
launchctl bootout "gui/$(id -u)" "$PLIST" 2>/dev/null || true
sleep 1
mount | grep -q " on $MNT " && { umount "$MNT" 2>/dev/null || diskutil unmount force "$MNT" >/dev/null 2>&1 || true; }
launchctl bootstrap "gui/$(id -u)" "$PLIST"

# ---- 8. Player settings that fight with network streaming ---------------------
if [ -d /Applications/IINA.app ] && [ -z "${GDM_SKIP_IINA:-}" ]; then
  say "Tuning IINA for streaming (thumbnails + folder auto-playlist off)"
  defaults write com.colliderli.iina enableThumbnailPreview -bool false
  defaults write com.colliderli.iina playlistAutoAdd -bool false
  defaults write com.colliderli.iina playlistShowMetadata -bool false
fi

say "Mounting…"
for _ in $(seq 1 60); do mount | grep -q " on $MNT " && break; sleep 1; done
mount | grep -q " on $MNT " || die "Mount did not appear. Check: tail -50 ~/Library/Logs/GDriveMount.log"
open "$APP_PATH"
say "Done! Your drive is at: $MNT"
note "• Mounts automatically at login; the menu bar icon shows status and controls."
note "• Cache is cleared after every reboot."
note "• Terminal commands: gdrivemount status | stop | start | restart | clear-cache | logs"
