# Changelog

All notable changes to CeleauCloud are documented here.
Versions follow [Semantic Versioning](https://semver.org/).

## 3.2.1 — 2027-01

### Added

- **Delete the files of a member with the account.** *Family & quotas* › ⋮ ›
  *Delete account* now offers *Also delete their files*, off by default. The
  name must be typed, because nothing goes to the trash. Files put in *Family*
  are kept.
- **Folders without an account.** *Family & quotas* lists the personal folders
  that stayed after their account was deleted, with their size, and can delete
  them.

### Fixed

- The space that can still be given as quotas ignored the files of deleted
  accounts, so more could be promised than the disks hold. They now count.

### Changed

- CI: a push that only changes the documentation no longer builds the app.

## 3.2.0 — 2026-12

### Added

- **Settings files open with the app on Windows.** With the installer,
  `.celeaucloud` files have the icon of CeleauCloud, and a double-click opens
  the app, which asks for the passphrase and shows the summary before anything
  changes, after the App Lock. When CeleauCloud is already open, it says so.

### Changed

- **New logo: the CeleauTech mark in a cloud**, for the app icon on every
  platform, the lock screen, the compact menu and the Android TV banner. The
  CeleauTech logo stays in the wide menu and in *About*.

## 3.1.2 — 2026-12

### Changed

- **Exported settings end with `.celeaucloud`** instead of `.celeau`, which is
  the extension of the series of CeleauSlicer: with both on a computer, Windows
  opened the settings with the slicer. On a computer, *Import* now only lists
  `.celeaucloud` files; rename an older file to import it. The content did not
  change.

### Added

- `server/nas/snapraid_db_backup.sh` (installed as `celeau-snapraid`) and
  `db_backup.conf.example`: a wrapper around `snapraid` that copies the
  FileBrowser database to a dated file before each sync, with the container
  stopped for a few seconds, and keeps the last 14 copies. The night script
  uses it through `SNAPRAID_CMD`. Tested by `test_snapraid_db_backup.sh`.

### Documentation

- `docs/guide/01-nas.md`: when the FileBrowser stack is on a SnapRAID data
  disk, exclude its database folder (OMV *Rules*, and the *Prepend* checkbox
  that produces an invalid `//` rule), and back it up with the wrapper. New
  troubleshooting rows: invalid exclude rule, scrub *file errors*, backup
  errors.
- `docs/guide/02-raspberry-pi.md`: `SNAPRAID_CMD` when logging in as root or
  with the wrapper; why the first scrubs have *Nothing to do*.
- `docs/guide/06-everyday-use.md`, `docs/guide/07-maintenance.md`: first
  scrubs, `snapraid diff` before `fix`, restoring the database, updating the
  wrapper.

## 3.1.1 — 2026-12

### Fixed

- **Licenses of the media libraries.** The Android, Windows, macOS and iOS
  builds bundle libmpv (LGPL-2.1-or-later) and FFmpeg (LGPL-3.0-or-later)
  through `media_kit`. *Settings › About › Third-party licenses* now shows
  their notice, links to their exact source code, and the full texts of the
  GNU LGPL 2.1, LGPL 3.0 and GPL 3.0 (`assets/licenses/`). The README table
  lists iOS too and gives the exact license of each library.
- The documentation said Android TV had not been tested on a real TV: it has
  been tested on an Android TV box.

## 3.1.0 — 2026-12

### Added

- **Android TV**: leanback launcher and banner, TV detection, remote control
  navigation with a visible focus outline, hold OK for the menu of a file,
  keyboard opened on OK only in text fields. Not tested on a real TV yet.
- **Player**: subtitles (tracks of the file and the `.srt` of the same name next
  to the video), audio track menu, resume where each video was left, remote and
  media keys, larger streaming buffer, full screen with auto-hiding controls on
  a TV.

### Changed

- The night script and its files have English names: `synchro_nuit.sh` is now
  `night_sync.sh`, `/etc/celeau/synchro.conf` is `/etc/celeau/night_sync.conf`
  and the default journal is `night_sync.log`. A 3.0 installation needs no
  change: the old configuration, journal and wording are still accepted.
- The last French strings of the app, scripts and sources are in English.
- The page of accounts is called *Family & quotas* everywhere.
- CI builds the five platforms on every run, checks that the APK runs on a TV,
  and uses current versions of the actions.

### Fixed

- The icon of the play button was invisible.
- Keyboard focus could stop inside a menu entry, where Enter did nothing.
- Generated files of the platform folders are ignored by Git, and
  `flutter pub get` no longer rewrites `analysis_options.yaml`.

## 3.0.0 — 2026-12

### Added

- Family mode: Admin and Standard roles from the FileBrowser permissions,
  isolated member folders and a shared *Family* folder, account management,
  quotas, NAS health alerts.
- Vertical menu (☰ on phones) with *Dashboard*, *Power* or *Wake*, *Family &
  quotas*, *SnapRAID*, *Logs* and *Consoles*; everyone shares the *Cloud* and
  *Settings*. The whole-server view of the Cloud is gone.
- Quota ceiling: capacity read from the server minus a margin (32 GB by
  default). Provisional passwords, typed twice and changed at first sign-in.
- One App Lock per account.
- Automatic shutdown of an idle NAS (script and systemd timer).
- USB drives: window opened on connection, mounting and ejecting by the app,
  import into the cloud from the *Upload* menu (copy and drag and drop on the
  NAS, quota and free space checked first, stoppable, nothing left half
  written).
- Theme built from `#FAFAFA` and `#222222` instead of pure white and black,
  with text contrast of 4.5:1 at least.
- Sharing by link (FileBrowser public links): duration or permanent, optional
  password, *My shared links* to revoke; links are removed when the item is
  renamed, moved or deleted in the app. Not offered to an account without the right. New members may share; existing ones
  are allowed one by one.
- Cloud toolbar (replacing its menu) and *Express Sync* for everyone, through
  `POST /sync` of the wake service.
- File explorer: selection, context menus, keyboard shortcuts, sorting, drag
  and drop, opening and sharing files, ZIP download of several items.
- Wake-up of the server for every role through a wake service on the Pi, and
  resume or retry of interrupted transfers.
- Per-user trash (30 days), quick sort, gallery by date, parity indicator.
- Automatic phone backup with SHA-256 deduplication.
- Update check with verified downloads, Windows installer, published checksums.
- Encrypted export and import of the settings.
- SnapRAID page: **Express Sync** with the exit code and last lines of
  SnapRAID's output for administrators, **Force sync** (`--force-empty`, behind
  a typed `FORCE` and the mount state of the data disks), last sync and last
  failure read from the Pi's night journal, an alert after 48 hours without a
  successful sync, a scrub after 30 days, **Scrub now**, and the part of the
  array no scrub has checked.
- **Transfers in progress are never cut off**: members' uploads and downloads
  leave a signal (numbers only, never file names), the NAS auto shutdown waits
  for it, and a manual shutdown or reboot warns and waits for a quiet moment
  first.
- **mergerfs pool** support: the Dashboard shows the pool and the role of each
  disk (data, parity, system), capacity and quotas follow the pool, and the
  cloud folder is checked against what FileBrowser really serves (and refused on
  a single branch of the pool).
- Consoles behave like Windows Terminal: Ctrl+C copies a selection and
  interrupts otherwise, Ctrl+V and Ctrl+Shift+V paste, right click copies or
  pastes, double and triple click select a word or a line.
- **Logs** have two journals, App logs and Activity logs, with the recording
  settings in a menu.
- **Backup to a USB drive** (Settings › Server storage): incremental `rsync` of the cloud to a
  drive plugged into the NAS, never deleting unless *Mirror deletions* is typed
  in, free space checked first, files over 4 GiB reported before copying to a
  FAT32 drive, trash and versions left out by default, totals
  per folder and never a file name, alert after 30 days without one.
- **Alerts** tab for administrators: dated, persistent list of sync and scrub
  failures (also nights the app was closed), SMART and disk space warnings,
  stale sync, scrub or backup, Express and Force sync failures; read and unread,
  copy, 90 days of history, no notification.
- **File versions**: replacing a file from the app keeps its old content (5
  versions, 30 days, adjustable), private to the user, counted in the quota,
  with a *Versions* dialog to open or restore.
- `server/pi/`: the wake service, its systemd unit and `DynamicUser=no`
  override, example environment file, and the night sync script
  (wake only if needed, weekly scrub, `disk FULL`,
  `smart WARNING` and `UNREADABLE` lines) with shell tests.
- `SECURITY.md`; screenshots and project documents moved under `docs/`.

### Changed

- A FileBrowser sign-in is required; SSH tools need an administrator account.
- SSH settings are stored per account, encrypted with its App Lock, and erased
  only when that account is no longer an administrator, or when you remove its
  server and choose to delete them (the default). Kept ones stay encrypted.
- The server is woken by the HTTP wake service only.
- USB: only real USB drives are listed and the cloud is the only
  destination; the "USB mount folders" and "Default NAS folder" settings are
  gone.
- Deleting in the Cloud moves to the trash.
- Uploads go to a temporary file, are size checked and can be resumed.
- File server calls go through a `CloudBackend` interface.
- The SnapRAID configuration is one file even when `/etc/snapraid.conf` is a
  link to its target; the capacity shown is the pool's.
- Logs: the recording settings are a menu instead of a tab.

### Fixed

- Pages opened above the home screen stayed visible after the app locked again.
- SSH terminals: typed letters were ignored on desktop; disconnecting hung.
- The upload banner stayed on screen and hid the Upload button.
- USB could offer the data or parity disks of the NAS.
- The same USB drive was mounted several times (`label`, `label-2`, …).
- SnapRAID commands failed when the configuration is not
  `/etc/snapraid.conf`; they now pass `-c`, and the file can be chosen.
- Video player: volume and audio track set explicitly, mute and volume
  controls, audio track choice, and a message when there is no sound track or
  the audio output fails.

## 2.0.0 — 2026-12

The file explorer moves from SFTP to the **FileBrowser** HTTP API. SSH
administration of the Raspberry Pi and the NAS is unchanged.

### Added

- **Cloud tab** (replaces *Files*), backed by a FileBrowser instance running on
  the NAS (Docker), reached through Tailscale:
  - *All files* / *Photos* / *Videos* / *Documents* tabs and a search field,
    using FileBrowser's streamed search (results appear as they are found, in the
    current folder or everywhere).
  - List and grid layouts; server-generated thumbnails (`/api/preview/thumb`)
    and previews (`/api/preview/big`) cached on the device (private folder,
    hashed names, 200 MB cap, clearable).
  - Swipeable, zoomable photo viewer (preview or original), video and audio
    streaming from `/api/raw` (seeking supported), text preview.
  - Uploads with progress and cancel: files, photos & videos from the gallery
    (mobile), whole folders (desktop). Never overwrites: a free name is chosen.
  - Downloads of files (and folders on desktop), new folder, rename, copy, move
    and delete with confirmation, multi-select, desktop context menu.
- **FileBrowser settings** (*Settings › Connections › FileBrowser*, also in the
  first-launch wizard): server URL, username and password, *Test connection*,
  warning for plain `http://` outside Tailscale, preview cache size and *Clear*.
- Login with `POST /api/login`; the JWT is kept in memory only, renewed with
  `POST /api/renew` before it expires, and a new login happens transparently
  after a `401`.
- **iOS** support: `scripts/bootstrap.sh` generates `ios/` on macOS and
  completes its `Info.plist` (display name, photo library and local network
  usage strings); CI builds an unsigned `.ipa`.
- *Settings › Cloud & dashboard*: start folder in the Cloud tab, grid or list by
  default. *Settings › Commands*: default NAS folder for USB imports.
- README: hardened Docker setup for FileBrowser, `tailscale serve` HTTPS.

### Changed

- **USB imports** move to *Control › USB*. Listing now uses SSH (`find`) and the
  copy / move still runs on the NAS (`rsync` / `cp` / `mv`).
- The log sanitizer also redacts JWTs (`eyJ…`), `X-Auth` headers and password
  fields of JSON bodies.
- iOS keychain items are *this device only* (never synced or restored on
  another device).
- *Files* log category renamed *Cloud*.

### Removed

- The SFTP file explorer and its media proxy. `dartssh2` stays for SSH
  administration and terminals.

### Security notes

- FileBrowser was archived on 2026-09-01 (v2.63.23 is the last release, no
  further security fixes). Keep it reachable only inside your tailnet, with the
  command runner disabled and a dedicated non-admin account for CeleauCloud: see
  the README.

## 1.0.0 — 2026-11

First public release: dashboard, power and updates, SnapRAID with cron editor,
SFTP file explorer with media streaming, USB transfers, SSH terminals, activity
logs, App Lock, secure storage of every secret.
