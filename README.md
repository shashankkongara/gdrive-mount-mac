# GDriveMount

Stream a Google **Shared Drive** (or any Drive folder) on macOS as a read-only
folder, like RaiDrive on Windows. Open a 90 GB 4K remux in IINA and seek
anywhere: only the parts you watch are downloaded, and the cache is wiped
after every reboot.

- Mounted at `~/GDrive` with **FUSE-T** (no kernel extension, works on Apple Silicon)
- **gdstream** (Go): a custom streaming engine built for video playback
- **Menu bar app**: status, download speed, what's playing, mount/unmount,
  clear cache, Google sign-in
- Starts automatically at login

## Fresh install on a new Mac

You need: macOS 13+, an admin password (for FUSE-T), and the Google account
that can see the drive.

### 1. Create your own Google client ID (one-time, about 5 minutes)

The engine uses **your own** Google API quota. rclone's built-in shared client
is constantly rate-limited (streaming crawls at 1–4 MB/s) and is being retired,
so the installer won't continue without your own client.

In a browser signed in to the account that can see the drive:

1. Go to <https://console.cloud.google.com>, open the project picker, choose
   **New project**, name it `GDriveMount` and click **Create**. Make sure it's
   selected.
2. Search for **Google Drive API** and click **Enable**.
3. Go to **Google Auth Platform** and click **Get started**:
   - App name: `GDriveMount`, user support email: yours.
   - Audience: **External**, contact email: yours. Click **Create**.
4. Go to **Audience** and click **Publish app**. Otherwise Google makes you sign
   in again every 7 days. If Publish is blocked ("complete branding first"), add
   your Gmail under **Test users** instead. Everything works; you'll just
   re-sign-in weekly from the menu bar app.
5. Go to **Clients → Create client**, choose **Desktop app** and click
   **Create**. Keep the **Client ID** and **Client secret** handy.

### 2. Run the installer

```bash
git clone https://github.com/<you>/gdrive-mount-mac.git
cd gdrive-mount-mac
bash install.sh "https://drive.google.com/drive/folders/<your-shared-drive-or-folder-id>"
```

The installer will:

1. Install Apple's Command Line Tools if they're missing. Finish that installer,
   then run `install.sh` again.
2. Install **FUSE-T**, which asks for your Mac password.
3. Download **rclone**, used only for the Google sign-in flow.
4. Download Go into `~/Library/Application Support/GDriveMount/toolchain` if
   needed (no admin rights), then build the **gdstream** engine and the
   **menu bar app** (`/Applications/GDriveMount.app`).
5. **Ask for your Client ID and Client secret.** You can skip the prompt with
   `GDM_CLIENT_ID=... GDM_CLIENT_SECRET=... bash install.sh "<link>"`.
6. Open a browser for Google sign-in. If Google says the app isn't verified,
   click **Advanced → Go to GDriveMount → Allow**.
7. Install the login item, mount the drive and open the menu bar app.
8. If IINA is installed, turn off three IINA settings that flood a network
   drive with reads: seek-bar thumbnails, auto-adding the rest of the folder to
   the playlist, and playlist metadata. Use `GDM_SKIP_IINA=1` to leave IINA alone.

Re-running `install.sh` is safe. It skips what's already done and rebuilds
the engine and app.

## Daily use

- Open `~/GDrive` in Finder (drag it to the sidebar). Play files with IINA,
  Movist or VLC.
- **Menu bar icon** states:

  | Icon | Meaning |
  |---|---|
  | drive | mounted |
  | drive + cloud | downloading |
  | drive + ✕ | not mounted |
  | drive + ! | Google sign-in expired; click **Sign in to Google again…** |

- Terminal:

  ```bash
  gdrivemount status        # mount state, cache size, live engine stats (JSON)
  gdrivemount restart
  gdrivemount clear-cache
  gdrivemount logs 100
  ```

- To switch to a different Google client later, run
  `bash ~/Library/Application\ Support/GDriveMount/set-client-id.sh`.
- To mount a different drive or folder, re-run `install.sh "<new link>"`.
- To uninstall, run `gdrivemount uninstall` (FUSE-T stays installed).

## How streaming works (gdstream)

Media players don't just read a file from start to finish. When IINA opens an
MKV it reads the header, the index at the end, and scattered points for
thumbnails, chapters and folder playlists. A generic cloud mount (rclone)
starts a large read-ahead download for **every** one of those tiny reads, and
dozens of downloads then fight over the connection while the movie starves.

gdstream:

- Splits files into **4 MB blocks**, cached in a sparse file. A 90 GB movie
  uses disk only for what you've watched.
- **Stream detection:** only a run of sequential reads (actual playback) gets
  read-ahead, growing up to 1 GB. Isolated probes fetch just the 4 MB block
  they touch.
- **Priorities:** blocks the player is waiting for jump the queue. When you
  seek, the old position's queued read-ahead is cancelled.
- **8 parallel HTTP/1.1 connections** (HTTP/2 would put everything on one
  connection).
- **Slow-connection replacement:** Google sometimes hands out a ~1 MB/s
  front-end. A download far below the typical speed is dropped and retried on a
  new connection.
- **Status endpoint:** `http://127.0.0.1:5573/status`.
- **Wipes its cache on every start,** so nothing survives a reboot. The cache
  is capped at 25% of free disk (20–150 GB).

## Layout

| Path | What |
|---|---|
| `install.sh` | installer (fresh install and re-runs) |
| `engine/` | gdstream source (Go). `go test -tags nofuse ./...` runs the engine tests |
| `menubar/` | SwiftUI menu bar app + `build.sh` |
| `mount.sh` | what the login item runs (starts gdstream) |
| `gdrivemount` | control CLI |
| `set-client-id.sh`, `reauth.command` | change Google client / sign in again |
| `uninstall.sh` | remove everything except FUSE-T |

Installed files live in `~/Library/Application Support/GDriveMount` (binaries,
`rclone.conf` with your Google token, mode 600), `~/Library/Caches/GDriveMount`
(block cache), `~/Library/Logs/GDriveMount.log`, and
`~/Library/LaunchAgents/com.gdrivemount.agent.plist`.

## Known issues / next steps

- Occasional short buffering pauses during very high bitrate remuxes. Next
  ideas: a larger first read-ahead window, hedged duplicate requests for the
  block the player is waiting on, and a bigger FUSE-T read size (default is
  32 KB per read).
- Google Docs/Sheets/Slides and shortcuts to files are hidden; folder
  shortcuts work.
- Read-only by design.
