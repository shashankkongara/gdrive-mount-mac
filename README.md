# GDriveMount

> **This project has been replaced by [ISA Mount](https://github.com/shashankkongara/streammount-mac)** (formerly StreamMount),
> a single Mac app (sign in with Google, pick drives and folders, done) built on this project's
> streaming engine. GDriveMount still works but is no longer developed.

**Watch the videos in your Google Drive on a Mac as if they were on your
disk, without downloading them first.**

GDriveMount puts your Google **Shared Drive** (or any Drive folder) at
`~/GDrive` on your Mac. Open a 90 GB 4K movie in IINA, Movist or VLC: it
starts in a few seconds, and you can jump anywhere. Only the parts you watch
are downloaded, and the temporary cache is wiped every time the Mac restarts.
It's like [RaiDrive](https://www.raidrive.com/) on Windows.

- Read-only: nothing on your Drive can be changed or deleted from the Mac.
- Starts by itself when you log in.
- A **menu bar app** shows what's going on and has buttons for everything.

---

## Contents

1. [Install on a new Mac](#1-install-on-a-new-mac)
2. [Using it every day](#2-using-it-every-day)
3. [Troubleshooting](#3-troubleshooting)
4. [How it works inside](#4-how-it-works-inside)
5. [Files in this repo](#5-files-in-this-repo)
6. [Known issues and next steps](#6-known-issues-and-next-steps)

---

## 1. Install on a new Mac

**What you need:** macOS 13 or newer (Apple Silicon or Intel), your Mac's
admin password, and the Google account that can see the drive.

> **Already set up on another Mac?** The Google project is already published.
> Don't create a new project, and leave the website pages and Branding as they
> are. You only need a **Client ID and Client secret** (see
> [Adding another Mac](#adding-another-mac)), then go to Step 2.

### Adding another Mac

1. Use the Client ID and Client secret you saved in your password manager.
2. If you didn't save them: in the same Google Cloud project, open **Google
   Auth Platform → Clients → Create client → Desktop app**, and save the new
   values right away. Google may not show the secret again later. Leave the
   old client in place, because your other Mac uses it.

### Step 1: Create your own Google "client ID" (one time, about 5 minutes)

**Why:** every app that reads Google Drive needs a client ID, which is its
identity with Google. You create your own, so you get your own download
allowance. (The free shared one used by tools like rclone is used by
everyone at once and is constantly over its limit. Streaming with it crawls
at 1–4 MB/s, and it's being shut down.)

Open a browser **signed in to the Google account that can see the drive**:

1. Go to **<https://console.cloud.google.com>**. Click the project picker at
   the top, choose **New project**, name it `GDriveMount` and click
   **Create**. Make sure the new project is selected.
2. In the top search bar, type **Google Drive API**, open it and click **Enable**.
3. Open **Google Auth Platform** (older name: "OAuth consent screen") and
   click **Get started**:
   - App name: `GDriveMount`. User support email: your email.
   - Audience: **External**.
   - Contact email: your email. Agree to the terms and click **Create**.
4. Open **Branding**, fill in these fields and click **Save**:
   - Application home page: a public page on a domain you own that describes
     the app and links to the privacy policy.
   - Privacy policy link: a public page on the same domain.
   - Authorised domains: that domain, without `https://`.

   The original project uses:

   | Field | Value |
   |---|---|
   | Home page | `https://shashankkongara.com/gdrivemount/` |
   | Privacy policy | `https://shashankkongara.com/gdrivemount/privacy/` |
   | Authorised domain | `shashankkongara.com` |

   Keep these pages and the domain online. The pages live in the
   `gdrivemount/` folder of the website's repository. If you change what the
   app does with Drive data, update the privacy policy too.
5. Open **Audience**, click **Publish app** and confirm. The status should say
   **In production**. This removes the 7-day sign-in limit of Testing mode.
   For personal use you don't need to submit the app for verification. If you
   signed in while it was in Testing, sign in once more.
6. Open **Clients**, click **Create client**, choose application type
   **Desktop app** and click **Create**. A window shows a **Client ID** and a
   **Client secret**. Save both in your password manager (never in this
   repo); you'll paste them in Step 3.

### Step 2: Get the link to your drive

Open the Shared Drive (or folder) at <https://drive.google.com> and copy the
address bar. It looks like
`https://drive.google.com/drive/folders/0AMxxxxxxxxxxxxxxxx`.

### Step 3: Run the installer

**Get the code.** This repository is private, so you need to be signed in to
GitHub. The simplest way:

1. In your browser, open <https://github.com/shashankkongara/gdrive-mount-mac>.
2. Click **Code → Download ZIP**.
3. In **Downloads**, double-click the ZIP if it didn't unzip by itself. You
   get a folder called `gdrive-mount-mac-main`.

Open **Terminal** (press ⌘-Space, type Terminal, press Enter) and run this,
with your link at the end:

```bash
bash ~/Downloads/gdrive-mount-mac-main/install.sh "https://drive.google.com/drive/folders/PASTE-YOUR-ID-HERE"
```

If you already use `git` with access to this repository, you can clone it
instead and run `bash install.sh "<link>"` inside the folder.

> If the installer asks for Apple's "Command Line Tools", click **Install**,
> wait for it to finish, then run the command again.

The installer tells you what it's doing at each step:

| Step | What happens | What you do |
|---|---|---|
| Command Line Tools | Apple's compiler, needed to build the app | If a window pops up, click **Install**, then run `install.sh` again |
| FUSE-T | The driver that lets an app appear as a folder | Type your **Mac password** (nothing shows while typing; that's normal) |
| rclone | A small tool used only for the Google sign-in screen | Nothing |
| Go + build | Downloads the Go compiler (no admin needed) and builds the streaming engine and the menu bar app | Nothing (takes a minute or two) |
| Client ID | Asks for your Google client | **Paste the Client ID**, press Enter, **paste the Client secret**, press Enter |
| Google sign-in | A browser window opens | Pick the right account. If it says *"Google hasn't verified this app"*, click **Advanced → Go to GDriveMount (unsafe) → Continue/Allow**. (It's your own app, so this is expected.) |
| Finish | Mounts the drive, opens the menu bar app, sets up auto-start | Nothing |

When it says **Done!**, your drive is at `~/GDrive`.

**Optional:**
- To skip the client ID prompt, run
  `GDM_CLIENT_ID="…" GDM_CLIENT_SECRET="…" bash install.sh "<link>"`.
- The installer changes three IINA settings that hurt streaming (see
  [why](#why-the-installer-changes-three-iina-settings)). To leave IINA alone,
  add `GDM_SKIP_IINA=1` in front of the command.
- Running `install.sh` again is always safe. It skips finished steps and
  rebuilds the app, which is also how you update after downloading new code.

---

## 2. Using it every day

### Watching

1. Open **Finder**, then your home folder (or press ⇧⌘H), then **GDrive**.
   Tip: drag `GDrive` into Finder's sidebar.
2. Right-click a video, choose **Open With**, then **IINA** (or Movist, VLC or
   QuickTime).
3. It starts in a few seconds. Jump anywhere: after a jump it takes a few
   seconds to start again, then plays smoothly.

Already-watched parts replay instantly until you restart the Mac.

### The menu bar app

Look for the drive icon at the top right of the screen.

| Icon | Meaning |
|---|---|
| drive | Mounted and idle |
| drive with cloud | Downloading (you're watching something) |
| drive with ✕ | Not mounted. Click it and choose **Mount** |
| drive with **!** | Google sign-in expired. Click **Sign in to Google again…** |

Click the icon to see:
- **Download speed**, **cache size**, and **what's playing right now**.
- **Open in Finder**, **Mount / Unmount**, **Restart**, **Clear cache**,
  **Sign in to Google again…**, **Show log**, **Quit**.
- **Open menu bar app at login**. Tick this once so the icon comes back after
  a restart. (The drive itself always mounts at login, even without the app.)

### Terminal commands (optional)

```bash
gdrivemount status         # is it mounted, cache size, live engine numbers
gdrivemount restart        # restart the mount
gdrivemount clear-cache    # delete everything downloaded so far
gdrivemount logs 100       # last 100 log lines
gdrivemount uninstall      # remove GDriveMount completely
```

(If `gdrivemount` isn't found, use `~/.local/bin/gdrivemount` instead.)

### Changing things later

| I want to… | Do this |
|---|---|
| Mount a different drive or folder | `bash <code folder>/install.sh "<new link>"` |
| Use a different Google client ID | `bash ~/Library/Application\ Support/GDriveMount/set-client-id.sh` |
| Sign in again | Menu bar → **Sign in to Google again…** |
| Update to the latest version | Download the new code (or `git pull` in a clone), then `bash <code folder>/install.sh "<link>"` |
| Uninstall | `gdrivemount uninstall` (the FUSE-T driver stays; remove it from System Settings if you want) |

---

## 3. Troubleshooting

| Problem | Fix |
|---|---|
| Icon shows **!** / "Sign-in needed" | Menu bar → **Sign in to Google again…**. If this happens every 7 days, check that **Audience** says **In production**, then sign in once more. Google can also end a sign-in for other reasons, such as removing the app's access. |
| `~/GDrive` is empty or not mounted | Menu bar → **Restart**. Still broken? Menu bar → **Show log** and look at the last lines. |
| A video buffers a lot | Make sure nothing else is downloading heavily. In IINA, keep the three settings below off. In Movist, turn off seek-bar thumbnails. |
| "Google hasn't verified this app" | Expected for your own app: **Advanced → Go to GDriveMount → Allow**. |
| Installer stops at Command Line Tools | Finish Apple's installer window, then run `install.sh` again. |
| Disk filling up | The cache is capped at 25% of free space (20–150 GB) and wiped at every restart. **Clear cache** frees it immediately. |

---

## 4. How it works inside

### The big picture

```mermaid
flowchart LR
    P["Video player<br/>(IINA, Movist, VLC)"] -->|"read 32 KB at offset X"| K["macOS<br/>(file system)"]
    K -->|"local NFS"| F["FUSE-T<br/>driver"]
    F -->|"FUSE call"| E["gdstream<br/>streaming engine"]
    E <-->|"4 MB blocks"| C[("Block cache<br/>on disk")]
    E -->|"HTTPS range requests<br/>8 in parallel"| G["Google Drive API"]
    M["Menu bar app"] -->|"status every 2 s"| E
```

1. **The player thinks it's reading a normal file** in `~/GDrive`. It asks
   macOS for, say, "32 KB at position 41.2 GB".
2. **FUSE-T** is a driver that lets a normal program act as a disk. It passes
   the request to our engine. (FUSE-T works through macOS's built-in network
   file system, so no kernel extension or lowered security is needed.)
3. **gdstream**, the engine in `engine/` written in Go, answers. If that part
   of the file is already in the cache, it replies immediately. If not, it
   downloads just that piece from Google Drive using an **HTTP range
   request** ("give me bytes X to Y of this file"), saves it in the cache and
   replies.
4. The **menu bar app** asks the engine for its numbers every 2 seconds (at
   `http://127.0.0.1:5573/status`) and shows them.

### Why a custom engine? (what we learned)

The first version used **rclone mount**, the standard tool. It played, but
jumping into a big movie got stuck for minutes. We measured until we found
the real causes:

| # | Finding | Effect |
|---|---|---|
| 1 | rclone's shared Google client is over its limit for everyone | Google rejected requests: 1–4 MB/s. **Fix:** your own client ID (Step 1). |
| 2 | Each Google connection's speed is a lottery: most give 12–33 MB/s, some only about 1 MB/s | One unlucky connection stalls playback. **Fix:** download over several connections at once. |
| 3 | **Players read in many places, not just where you're watching.** On opening a movie, IINA reads the file's header, its index at the very end, and dozens of spots for seek-bar thumbnails, plus *every other video in the folder* for the playlist. | rclone starts a big download (hundreds of MB) for **every** such read. 20–30 downloads fought over the connection and the movie got about 1 MB/s. **No rclone setting fixes this.** |

So gdstream is built around one idea: **tell apart "the movie being watched"
from "random peeks", and give the movie everything.**

### How gdstream decides what to download

**Files are cut into 4 MB blocks.** The cache is one file per video on your
disk, but it's *sparse*: a 90 GB movie whose first 2 GB you've watched takes
2 GB of disk, not 90.

**Reads are grouped into "streams".** A stream is a run of reads that follow
each other (each starts roughly where the previous one ended):

```
position in the file  ─────────────────────────────────────────────────────►
                      ▲            ▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲      ▲      ▲
                      header       the movie you're watching          index  thumbnail
                      (a peek)     = a stream: reads keep advancing   (peek) (peek)
```

- A **peek** (one isolated read: thumbnailers, Spotlight, the player checking
  the index) gets **only the 4 MB block it touched.** Peeks can't trigger big
  downloads any more.
- A **stream** that keeps reading forward gets **read-ahead**: the engine
  downloads the blocks *in front of* where you're watching before the player
  asks for them. The read-ahead window grows as the stream proves itself:
  4× what it has read so far, up to 1 GB ahead. That's what lets a high
  bitrate remux play smoothly.

**Downloads are queued by importance:**

```
  priority 0 (urgent)    blocks the player is waiting for RIGHT NOW
  priority 1 + distance  read-ahead, nearest block first
```

A block that was waiting as read-ahead is promoted to urgent the moment the
player actually needs it.

**8 downloaders work in parallel**, each on its own connection (HTTP/1.1;
HTTP/2 would squeeze them all into one connection and lose the benefit).

**Slow connections get replaced.** The engine tracks how fast a typical
download is. If one is running at less than a quarter of that after
2 seconds, it's cancelled and retried, which gets a fresh connection to a
(probably) different Google server.

**When you jump to a new spot:**

```mermaid
sequenceDiagram
    participant You
    participant Player
    participant Engine
    participant Google
    You->>Player: jump to 1:20:00
    Player->>Engine: read at 61 GB (not cached)
    Engine->>Google: urgent: block @61 GB
    Google-->>Engine: 4 MB
    Engine-->>Player: data, playback resumes (~2-4 s)
    Player->>Engine: keeps reading forward
    Note over Engine: new stream becomes "playing"<br/>old position's queued read-ahead is cancelled
    Engine->>Google: read-ahead 61 GB … 62 GB, 8 at a time
```

Read-ahead queued for the old position is dropped as soon as the new
position is clearly being played, so bandwidth isn't wasted on the part you
left. A stream nobody has read for 8 seconds also has its queued downloads
cancelled (for example when you pause).

**Folder listings** are fetched from the Drive API and kept for 60 seconds.
After that, the old list is shown instantly while a fresh one loads in the
background, so new uploads appear within about a minute. Google Docs, Sheets
and Slides are hidden (they aren't real files), and duplicate names get
" (2)".

**Spotlight is told not to index the drive.** The engine shows a virtual
empty file `.metadata_never_index` at the top of the drive. Without it,
macOS opened about 100 videos in the first minute after mounting to index them.

**The cache is wiped every time the engine starts**, at login after a
restart or when you click Restart, so downloaded pieces never survive a
reboot. While running, if the cache exceeds its limit, the least recently
watched closed videos are deleted from it.

### Why the installer changes three IINA settings

| IINA setting | What it does on a network drive | Set to |
|---|---|---|
| Seek-bar thumbnail preview | Reads dozens of spots across the whole movie when it opens | Off |
| Auto-add files in the same folder to the playlist | Opens **every video in the folder** (about 170 here) to read its details | Off |
| Show playlist metadata | Same as above, for playlist titles and durations | Off |

The engine now copes with these peeks, but each still costs bandwidth while
you watch. You can turn them back on in IINA's settings.

### What starts what

```mermaid
flowchart TD
    L["You log in"] --> A["launchd<br/>com.gdrivemount.agent"]
    A --> S["mount.sh<br/>waits for network,<br/>sets cache limit"]
    S --> E["gdstream<br/>mounts ~/GDrive"]
    A -. "restarts it if it ever exits" .-> S
    U["Menu bar app<br/>(optional login item)"] -->|"status"| E
    U -->|"gdrivemount start/stop/restart"| A
```

| Where | What |
|---|---|
| `~/Library/LaunchAgents/com.gdrivemount.agent.plist` | Auto-start at login, auto-restart if it crashes |
| `~/Library/Application Support/GDriveMount/` | The engine, rclone, the scripts, and `rclone.conf` (your Google login, readable only by you) |
| `~/Library/Caches/GDriveMount/blocks/` | The video block cache |
| `~/Library/Logs/GDriveMount.log` | The engine's log |
| `/Applications/GDriveMount.app` | The menu bar app |

Your Google login is stored by rclone in `rclone.conf`. gdstream reads it,
refreshes the short-lived access token itself, and only ever asks Google for
**read-only** access.

---

## 5. Files in this repo

| Path | What it is |
|---|---|
| `install.sh` | The installer (works on a brand-new Mac and for updates) |
| `engine/` | **gdstream**, the streaming engine (Go). `drive.go` talks to Google, `tree.go` caches folder listings, `engine.go` is the block cache, streams and download scheduler, `fs.go` connects it to FUSE-T, `main.go` holds startup and the status page |
| `engine/engine_test.go` | Tests against a fake Google Drive: `cd engine && go test -tags nofuse ./...` |
| `menubar/` | The menu bar app (SwiftUI) and `build.sh` |
| `mount.sh` | What runs at login |
| `gdrivemount` | The Terminal control command |
| `set-client-id.sh` | Switch to a different Google client ID |
| `reauth.command` | Sign in to Google again (used by the menu bar app) |
| `uninstall.sh` | Remove everything (except the FUSE-T driver) |
| `skill/gdrive-stream-mount/` | A Claude Code skill with the full build and debug history, plus test scripts (a scripted IINA seek test and a player simulator) |

---

## 6. Known issues and next steps

- **Occasional short buffering pauses** during very high bitrate remuxes.
  Ideas being explored:
  - send a duplicate request when the block the player is waiting for is late;
  - start with a larger read-ahead window once a stream is clearly playing;
  - ask FUSE-T for bigger reads (it uses 32 KB reads by default).
- A project left in **Testing** asks you to sign in again every 7 days (see Step 1.5).
- Read-only by design. Google Docs, Sheets and Slides, and shortcuts to single
  files, aren't shown. Shortcuts to folders work.
