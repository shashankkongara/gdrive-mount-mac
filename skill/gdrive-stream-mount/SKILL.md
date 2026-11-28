---
name: gdrive-stream-mount
description: Build, install, debug, or improve GDriveMount, the RaiDrive-style macOS app that mounts a Google Shared Drive/folder read-only at ~/GDrive and streams huge 4K video files (gdstream Go engine on FUSE-T plus a SwiftUI menu bar app). Use when the user mentions GDriveMount, gdstream, ~/GDrive, streaming Google Drive videos on a Mac, buffering or stuck seeking in IINA/Movist/Infuse from Google Drive, rclone mount performance, FUSE-T, the Google client ID/sign-in for the mount, or reinstalling the mount on a new Mac.
---

# GDriveMount: Google Drive video streaming mount for macOS

Everything learned building this project with the user. Read it fully before
changing anything: most "obvious" fixes were tried and failed for the reasons
below.

## What exists

Repo (private GitHub, `gdrive-mount-mac`), also on the user's Mac at
`~/Documents/Projects/GDrive_Mount/GDriveMount/`:

| Path | Role |
|---|---|
| `install.sh` | Fresh install and idempotent re-run. Args: Drive link. Env: `GDM_CLIENT_ID`, `GDM_CLIENT_SECRET`, `GDM_SKIP_IINA=1` |
| `engine/` | **gdstream** (Go 1.24, cgofuse v1.6.0, oauth2 v0.30.0): `drive.go` (API + rclone.conf parsing), `tree.go` (listing cache), `engine.go` (block cache/scheduler), `fs.go` (FUSE ops), `main.go` (flags, status HTTP), `engine_test.go` (fake-Drive tests, `-tags nofuse`) |
| `menubar/` | SwiftUI `MenuBarExtra` app (`GDriveMountApp.swift`, `Info.plist`, `build.sh` → `/Applications/GDriveMount.app`, built with `xcrun swiftc`, no Xcode project) |
| `mount.sh` | What launchd runs at login: wait for network, then `exec gdstream ...` |
| `gdrivemount` | CLI: `status / start / stop / restart / clear-cache / logs [n] / open / uninstall` |
| `set-client-id.sh`, `reauth.command` | Change Google client / sign in again (menu bar button opens `reauth.command`) |
| `skill/gdrive-stream-mount/` | This skill + test scripts |

Installed state on the Mac:
- `~/Library/Application Support/GDriveMount/`: `bin/{gdstream,rclone}`, `rclone.conf` (Google token, mode 600, **never commit or print it**), `toolchain/go` (Go downloaded without sudo), copies of the scripts.
- `~/Library/LaunchAgents/com.gdrivemount.agent.plist`: RunAtLoad + KeepAlive, runs `mount.sh`.
- `~/Library/Caches/GDriveMount/blocks`: sparse block cache, wiped on every engine start.
- `~/Library/Logs/GDriveMount.log`: engine log.
- Status JSON: `curl -s 127.0.0.1:5573/status` (downloaded_mb, typical_connection_mb_s, slow_connection_retries, errors, queued_blocks, cache_mb, open_files[]).

## User context and preferences (feedback received)

- MacBook **M5 Pro, Apple Silicon, macOS 27**, about 600 GB free. Players: **IINA** (main), Movist Pro, Infuse. Content: 4K HEVC MKVs, 5–90+ GB remuxes (around 8–20 MB/s bitrate) in one Shared Drive (ID is in `rclone.conf` → `team_drive`). The root folder holds about 170 files.
- The user wants Claude to **do everything**: attach their Mac (Remote Control folder `GDrive_Mount`) and run, build and test there rather than hand over steps. Only hand over what truly needs them: their Mac password (sudo for FUSE-T), clicking through Google sign-in, and Google Cloud Console setup.
- They are not technical with the Terminal (ran a script from the wrong folder and an unzipped path). When they must run something, give one copy-paste command with absolute paths.
- They **interrupted when Claude flailed**: tweaking flags without measuring. Always measure first (logs, traces, scripted player tests) and state the root cause with numbers.
- They suggested reverse-engineering Infuse and other apps' binaries. Declined (license terms); used public information instead. Infuse simply does direct HTTP range requests.
- They asked for the project on GitHub, private, with fresh-install instructions.
- Their Google Cloud project was published (**In production**) on 2026-11-28. Branding needed a home page, privacy policy and authorised domain: `https://shashankkongara.com/gdrivemount/` and `/gdrivemount/privacy/` (in the website repo; keep them online and accurate). It had been stuck in Testing, where refresh tokens expire every 7 days. The menu bar app still detects `invalid_grant` and offers "Sign in again". For another Mac, reuse the project; don't create a new one.
- Check `curl -s 127.0.0.1:5573/status` → `open_files` before anything that remounts: the user may be watching. Ask them to stop playback first.

## Root causes found (in order). Don't repeat these mistakes

1. **rclone's shared OAuth client** (`project_number:202264815644`) is globally rate-limited: `403 rateLimitExceeded`, streams at 1–4 MB/s, and it's being retired. **Fix: the user's own Desktop OAuth client.** The installer now refuses to continue without one.
2. **Homebrew rclone has `mount` disabled on macOS.** Use the official zip from downloads.rclone.org. (rclone is now only used for the OAuth flow and to store the token in `rclone.conf`.)
3. **Google's per-connection speed is a lottery**: most connections run 12–33 MB/s, some about 1.2 MB/s. Plain curl on one connection reached 33 MB/s, so the network and Drive are fine. Parallel connections average this out. Use **HTTP/1.1** (HTTP/2 multiplexes everything onto one connection, so one slow front-end throttles all).
4. **`rclone --vfs-read-chunk-streams` jammed seeks** (36 s for 20 MB, timeouts) once background reads were also happening. Don't use it.
5. **Spotlight crawled new mounts** (opened about 100 files alphabetically within 15 s of mounting). gdstream serves a virtual `/.metadata_never_index`. `mdutil -s ~/GDrive` then says indexing is disabled.
6. **The real killer: players' scattered probe reads.** IINA/mpv reads the header, the MKV index at the end, and scattered points. Its **seek-bar thumbnail preview** and **playlist auto-add of every file in the folder (+ playlist metadata)** read dozens of files and spots. Movist builds thumbnails too (about 25 evenly spaced reads). rclone's VFS cache starts `--vfs-read-ahead` worth of download for **every** read, so 20–30 parallel downloads starved playback to about 1 MB/s. No rclone flag fixes this. That's why gdstream exists.
7. IINA settings applied by the installer (`defaults write com.colliderli.iina`): `enableThumbnailPreview false`, `playlistAutoAdd false`, `playlistShowMetadata false`. With these off, only the playing file is read.
8. Under FUSE-T (NFS), **lsof can't show who reads the mount** and all readers share one file handle (one `Open`). Attribute readers by elimination (close the app, then watch reads drop to 0) or with `GDS_TRACE=1` grouped by file ID.

## gdstream design (engine.go)

- 4 MiB blocks; a sparse cache file per Drive file ID; an in-memory bitmap. The cache dir is wiped on start.
- **Streams:** a read joins a stream if `off ∈ [next−2MB, next+16MB]`. Read-ahead only once `seq ≥ 1 MB`. Window `= min(seq×4, ahead-mb=1024 MB)`. A stream becomes "playing" at 16 MB sequential; then queued read-ahead of other streams in that file that have been quiet for more than 2 s is cancelled (handles seeks). Streams idle more than 8 s have their queued jobs cancelled by the janitor. At most 8 streams per file.
- **Scheduler:** a heap. Priority 0 means a reader is blocked (urgent); read-ahead uses `1e6 + distance`. `request()` bumps a queued read-ahead job to urgent.
- **Workers:** 8, each `Range: bytes=` GET on `/drive/v3/files/{id}?alt=media&supportsAllDrives=true`. Slow-connection watchdog: after 2 s, if the rate is below `clamp(0.25×EWMA, 256 KB/s, 2 MB/s)`, cancel and retry (body not drained, so it gets a new connection). The first 5 attempts are strict; then slow is accepted. Up to 10 attempts; rate limits back off from 1 s.
- **Tree:** listing cache with a 60 s TTL, stale-while-revalidate, single-flight. Google Docs and file shortcuts are hidden, folder shortcuts kept, duplicate names get " (2)". Junk macOS names (`._*`, `.DS_Store`, …) return ENOENT without API calls.
- **FUSE:** read-only. Opendir/Releasedir must return 0 (the cgofuse base returns ENOSYS). Getxattr returns ENOATTR. cgofuse dlopens `/usr/local/lib/libfuse-t.dylib`, and the headers are in `/usr/local/include/fuse`. FUSE-T reads arrive as **32 KB** requests.
- Eviction: every 30 s, if over `cache-max-gb` (25% of free disk, 20–150), delete least recently used closed files.

## Proven results (Odyssey 90.8 GB HEVC remux, IINA)

| Setup | Outcome |
|---|---|
| rclone, shared client | 1–4 MB/s, seeks stalled for minutes |
| rclone, own client, no parallel streams | python player simulation fine, but IINA got 1–3 MB/s (probe reads) and seeks stuck |
| gdstream + IINA settings above | 50% and 80% seeks with **zero** paused_for_cache, playing within about 4 s, 14–24 s buffer, 10–40 MB/s |

The user then reported "smooth, but occasional buffering pauses in between". **That's the open issue.**

## Diagnostics playbook (run on the Mac with `_host`)

```bash
gdrivemount status                                   # mount + JSON stats
tail -50 ~/Library/Logs/GDriveMount.log
launchctl print gui/$(id -u)/com.gdrivemount.agent | grep -E "state|last exit"
```

- **Trace reads:** stop the agent (`gdrivemount stop`), run `GDS_TRACE=1 ~/Library/Application\ Support/GDriveMount/bin/gdstream > /tmp/gdstream.log 2>&1` as a background task, reproduce, then group: `grep TRACE /tmp/gdstream.log | awk '{print $5}' | sort | uniq -c` (per file) and offsets in GB to spot scans. Afterwards stop the task and run `gdrivemount start`.
- **Real player test:** `scripts/iina_seek_test.py "<file>"`. `paused_for_cache=True` is exactly what the user sees as buffering.
- **Harsh simulation:** `scripts/play_sim.py "<file>" 15`.
- **Raw Drive speed:** take the access token from `rclone.conf` (the engine refreshes its own) and curl a 100 MB Range on one connection; compare with 8 parallel connections.
- macOS quirks: zsh globs `?` in URLs, so quote them. Sandboxed commands can't see other commands' processes (use TaskStop for background tasks). `osascript` System Events and `screencapture` are denied (no screen access). If IINA hangs on a dialog, `killall IINA`.

## Build / deploy procedure

- Primary copy: this session's checkout (or the GitHub repo). The Mac's copy is separate. Move files by writing them to the Mac (Write with `_host`) or through git. Verify with `md5` against the local copy.
- Engine tests (Linux is fine): `cd engine && go test -tags nofuse -race ./...`
- Build on the Mac: `cd engine && PATH="$HOME/Library/Application Support/GDriveMount/toolchain/go/bin:$PATH" GOTOOLCHAIN=local go build -o gdstream .`, then copy to `…/GDriveMount/bin/gdstream` and run `gdrivemount restart`.
- Menu bar app: `bash menubar/build.sh` (swiftc `-parse-as-library -swift-version 5`, ad-hoc codesign, LSUIElement).
- Always unmount before replacing the engine binary. A stale mount gets `umount` or `diskutil unmount force ~/GDrive`.

## Next steps for the occasional pauses (ideas, measure first)

1. Trace a long real IINA session and correlate `paused_for_cache` timestamps with engine logs: urgent waits, slow retries, rate limits.
2. **Hedged requests** for urgent blocks: if the block a reader waits on isn't done within about 1.5 s, fire a duplicate on another connection and take the first.
3. Start the playing-stream window bigger (jump straight to about 256 MB once `playing`) and keep more workers busy. Consider 12–16 workers, since quota allows it.
4. A larger FUSE-T read size (try `-o rwsize=1048576` via gdstream `-o`), so fewer round trips than 32 KB reads.
5. Persist nothing across reboots (a user requirement), but within a session never evict the playing file.
6. Publishing is done (2026-11-28). If 7-day sign-outs return, check the project's publishing status first.
