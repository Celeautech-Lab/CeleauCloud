<p align="center">
  <img src="assets/images/logo_wide.png" alt="CeleauTech" height="72">
</p>

<h1 align="center">CeleauCloud</h1>

<p align="center">
  Source-available, cross-platform remote manager for a personal NAS (OpenMediaVault / Debian)
  and its companion Raspberry Pi (Wake-on-LAN & SnapRAID controller), over <b>Tailscale</b>:
  <b>SSH</b> administration and a personal cloud powered by <b>FileBrowser</b>.
  <br>Android · iOS · Linux · Windows · macOS — monochrome, adaptive, no telemetry.
</p>

<p align="center">
  <a href="LICENSE"><img alt="License: PolyForm Noncommercial 1.0.0" src="https://img.shields.io/badge/license-PolyForm%20Noncommercial%201.0.0-black"></a>
</p>

> **Personal and non-commercial use only.** CeleauCloud is licensed under the
> [PolyForm Noncommercial License 1.0.0](https://polyformproject.org/licenses/noncommercial/1.0.0).
> Any commercial use, distribution, resale or integration into a commercial product or
> service requires a written agreement: **Antoine Navarro EI — celeautech.contact@gmail.com**.

---

## A homelab for one

CeleauCloud is the control panel of **one person's home server**, not a product for hosting other people's data. The setup it is made for is small and deliberate: a NAS that sleeps most of the day (OpenMediaVault or any Debian, SnapRAID parity, an optional mergerfs pool), a Raspberry Pi that stays on and wakes it, FileBrowser to serve the files, and **Tailscale** between all of them and your devices. The app is the single place where you wake, check, sync, back up and administer that machine, and where the family uses the cloud part. It is shaped by that use: nothing is automatic that could lose data, every destructive action is confirmed, and everything that matters (sync, scrub, disks, backups) ends up in one [Alerts](#alerts) list you read once a week.

## Read this before you expose anything

> **FileBrowser 2.63.23, which this app talks to, is archived: it receives no more fixes, security ones included.** CeleauCloud is built around that fixed version and works around its limits (no quotas, no recursive size, rules...). **Never expose it to the internet**: no port forward, no public reverse proxy, no tunnel to a public address. Reach it only through Tailscale (ideally bound to the NAS's Tailscale address or to loopback with `tailscale serve`), and keep SSH the same way. See [SECURITY.md](SECURITY.md).

## What has been tested

> **Tested on real hardware: Windows and Android. The macOS, Linux and iOS builds are produced and checked by the automated CI pipeline (build and automated test suite), but have not been tested on a real device yet.**

Earlier versions (v1, v2) were developed privately and are not published.

The NAS and Pi side (scripts, `rsync`, `smartctl`, mergerfs, SnapRAID, systemd units) is covered by shell tests with fake commands, which prove the logic, not the behaviour of the real tools.

## Screenshots

Screenshots go in [`docs/screenshots/`](docs/screenshots/) (the list of the ones to take, and how, is in its README). They are taken with made-up data only.

---

## Contents

- [A homelab for one](#a-homelab-for-one)
- [Read this before you expose anything](#read-this-before-you-expose-anything)
- [What has been tested](#what-has-been-tested)
- [Screenshots](#screenshots)
- [Features](#features)
- [How it works](#how-it-works)
- [Requirements](#requirements)
- [Quick start](#quick-start)
- [Branding: logos and app icon](#branding-logos-and-app-icon)
- [Tailscale setup](#tailscale-setup)
- [SSH keys](#ssh-keys)
- [Raspberry Pi setup](#raspberry-pi-setup)
- [Wake service (Raspberry Pi)](#wake-service-raspberry-pi)
- [Alerts](#alerts)
- [USB drives](#usb-drives)
- [Shared links](#shared-links)
- [Auto shutdown (NAS)](#auto-shutdown-nas)
- [NAS setup (OpenMediaVault / Debian)](#nas-setup-openmediavault--debian)
- [FileBrowser setup (Docker)](#filebrowser-setup-docker)
- [Family mode](#family-mode)
- [Privacy](#privacy)
- [Gallery, trash and parity](#gallery-trash-and-parity)
- [File versions](#file-versions)
- [Phone backup](#phone-backup)
- [Updates](#updates)
- [Export and import settings](#export-and-import-settings)
- [Root actions and sudo](#root-actions-and-sudo)
- [Using the app](#using-the-app)
- [Security model](#security-model)
- [Building](#building)
- [Troubleshooting](#troubleshooting)
- [Project structure](#project-structure)
- [License](#license)
- [Third-party licenses](#third-party-licenses)

## Features

| Area | What you get |
| --- | --- |
| **Administration** | Administrators only: *Dashboard* (CPU, load, RAM, temperature, uptime, the storage pool (used, free, size) and each named disk: data, parity, system; health alerts, automatic shutdown, power and updates), *Power*, *Family & quotas*, *SnapRAID*, *Logs*, *Consoles*, USB imports. |
| **Power** | *Wake server* (through the wake service of the Pi), idle auto shutdown of the NAS, reboot / shutdown of both devices with confirmation. Shutting down the Pi requires typing `SHUTDOWN PI`. |
| **Updates** | `apt update && apt upgrade -y` on either device with live, streaming output. |
| **SnapRAID** | *Express sync* on the NAS with live output, run the Pi's nightly script in the background, `synchro.log` viewer, and a crontab editor (daily / weekly / every N hours / monthly / custom). |
| **Cloud** | Your files through the **FileBrowser** HTTP API: *All files* / *Photos* / *Videos* / *Documents* tabs, live search, list or **grid view with server-generated thumbnails** cached on the device, gallery by date, **quick sort**, photo viewer, **video & audio streaming**, text preview, uploads and downloads with progress and resume, new folder, rename, copy, move, and a **trash** with restore. |
| **Family** (new in 3.0) | Admin and Standard roles decided by the server, isolated member folders plus a shared *Family* folder, quotas, account management, NAS health alerts, "Protected by parity" indicator. |
| **Phone backup** (new in 3.0) | New photos and videos sent automatically, never twice, originals untouched. |
| **Wake & updates** (new in 3.0) | *Wake up server* for every role, update check with verified downloads, Windows installer, encrypted settings export/import. |
| **USB drives** | A window opens when a drive is plugged into the NAS: browse it, copy or drag files into the cloud, eject. Only real USB drives are ever listed, and the copies run **on the NAS** with live progress. |
| **Terminals** | Two real SSH terminals (xterm): NAS and Pi. Sessions survive tab switches; mobile key bar (Esc, Tab, Ctrl, arrows…). |
| **Activity logs** | Connections, transfers, USB copies, syncs, power actions and errors, with filters (All / Info / Error), search, export to `.log`, retention settings. Secrets are never logged. |
| **Security** | Keys and passwords in the OS keychain/keystore, optional App Lock (PIN or password), SSH host key pinning, no hardcoded data, no telemetry. |
| **Design** | Strict monochrome (`#222222` on `#FAFAFA` and the reverse), light, dark or system theme, a ☰ menu on phones, a fixed column on tablets/desktop (≥ 800 px). |

## How it works

```
 Phone / computer (CeleauCloud)
        │  SSH (administration)  +  HTTPS / WireGuard (FileBrowser API)
        │  both through your tailnet, nothing exposed to the internet
        ▼
 ┌──────────────┐  magic packet (LAN)   ┌──────────────────────────────┐
 │ Raspberry Pi │ ────────────────────▶ │ NAS (OMV / Debian)           │
 │ always on    │  nightly SnapRAID job │  OpenSSH · FileBrowser (Docker)│
 └──────────────┘ ────────── SSH ─────▶ │  may sleep / power off       │
                                        └──────────────────────────────┘
```

The same, as the app sees it:

```mermaid
flowchart LR
  subgraph Device["Your device (CeleauCloud)"]
    UI["Screens (features/)"] --> P["Riverpod providers"]
    P --> CB["CloudBackend"]
    P --> SSH["SshService (administrators only)"]
    P --> WS["Wake service client"]
  end
  CB -- "FileBrowser REST API" --> FB
  SSH -- "OpenSSH" --> NAS
  SSH -- "OpenSSH" --> PI
  WS -- "HTTP + bearer token" --> PI
  subgraph TS["Tailscale"]
    FB["FileBrowser (Docker)"]
    NAS["NAS: OMV / Debian, SnapRAID, mergerfs"]
    PI["Raspberry Pi: wake service, night sync"]
  end
  FB --- NAS
  PI -- "Wake-on-LAN, SSH" --> NAS
```

Everything between the device and the machines goes through Tailscale; nothing is published to the internet.

* The Pi is always on. Its wake service wakes the NAS when the app asks, and cron runs the nightly SnapRAID sync.
* The NAS powers itself off when idle (see [Auto shutdown](#auto-shutdown-nas)).
* **Administration** (dashboard, power, updates, SnapRAID, USB imports, terminals) uses plain OpenSSH (port 22 by default) on both machines.
* **Files** (the *Cloud* tab) use the REST API of a [FileBrowser](https://github.com/filebrowser/filebrowser) container running on the NAS: login (`POST /api/login`, JWT renewed automatically), listing, search, previews (`/api/preview/thumb|big/…`), streaming (`/api/raw/…`), uploads and file operations.
* Every connection detail (addresses, users, keys, passwords, script paths, FileBrowser URL and account) is entered in the app and stored on the device. The repository contains **no** IP address, hostname, user name, password or key.

**Stack:** Flutter (Dart null safety) · `material_ui` (the Material library, split out of the framework since Flutter 3.47) · `flutter_riverpod` 3 · `dartssh2` (SSH, exec) · `dart:io` HTTP client (FileBrowser API) · `xterm` · `flutter_secure_storage` · `shared_preferences` · `file_picker` · `media_kit` (libmpv).

## Requirements

* **Flutter 3.50 or newer** (stable channel, Dart 3.14). `material_ui` requires Flutter ≥ 3.47.
* Per target platform, the usual Flutter toolchain:
  * Android: Android SDK + JDK 17–21 (Android 7.0 / API 24 and newer at runtime).
  * Linux: `clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libstdc++-12-dev libsecret-1-dev libjsoncpp-dev libmpv-dev`.
  * Windows: Visual Studio 2022 with *Desktop development with C++*.
  * macOS / iOS: Xcode + CocoaPods (iOS 13 or newer at runtime).
* Tailscale running on the device that runs the app, on the Pi and on the NAS.
* For the *Cloud* tab: Docker on the NAS with a FileBrowser container (see [FileBrowser setup](#filebrowser-setup-docker)).

## Quick start

```bash
git clone https://github.com/Celeautech-Lab/CeleauCloud.git
cd celeau_cloud

# 1. Generate the native platform folders (+ launcher icons).
#    Customised files already in the repo (AndroidManifest.xml, macOS
#    entitlements, window titles) are kept: flutter create never overwrites.
#    On macOS the ios/ folder is generated too and its Info.plist completed
#    (display name, photo library and local network usage strings).
bash scripts/bootstrap.sh                 # Linux / macOS
# powershell -ExecutionPolicy Bypass -File scripts\bootstrap.ps1   # Windows

# 2. Run
flutter run -d linux      # or windows, macos, an Android or iOS device id
```

To generate only some platforms: `bash scripts/bootstrap.sh android,linux`.

On first launch the sign-in screen asks for the wake service (optional, useful when the NAS sleeps), then the FileBrowser account. Administrators then get a short wizard for the NAS and Pi connections and the SnapRAID sync paths. Everything can be skipped and changed later in **Settings**.

## Branding: logos and app icon

The CeleauTech logos are already included:

| File | Used for |
| --- | --- |
| `assets/images/logo_wide.png` | Navigation rail header (wide screens), About, onboarding |
| `assets/images/logo_square.png` | Lock screen, compact rail, app bars on phones |
| `assets/icon/app_icon.png` | Launcher icon source (1024×1024, logo on white) |
| `assets/icon/app_icon_foreground.png` | Android adaptive icon foreground (transparent) |

To replace them:

1. Export **black artwork on a transparent background** as PNG. The app tints the logos with the theme color, so the same file works in dark (white logo) and light (black logo) mode.
2. Overwrite `assets/images/logo_wide.png` (wide, about 4:1) and `assets/images/logo_square.png` (about 1:1).
3. Update `assets/icon/app_icon.png` (1024×1024, opaque) and `assets/icon/app_icon_foreground.png` (1024×1024, logo inside the central 66 %), then run `dart run flutter_launcher_icons`.

`pubspec.yaml` declares the whole `assets/images/` folder, so a missing logo never breaks the build: the app draws a monochrome "C/" monogram instead.

## Tailscale setup

1. Create a tailnet (free personal plan) at <https://login.tailscale.com>.
2. On the **NAS** and the **Raspberry Pi**:
   ```bash
   curl -fsSL https://tailscale.com/install.sh | sh
   sudo tailscale up
   tailscale ip -4          # note the 100.x.y.z address
   ```
3. On the device running CeleauCloud, install the Tailscale app (Android, Windows, macOS) or package (Linux) and log in to the same tailnet.
4. In CeleauCloud, use either the `100.x.y.z` address or the MagicDNS name (`my-nas.your-tailnet.ts.net`, enable MagicDNS in the admin console).

Notes:
* CeleauCloud uses the regular OpenSSH server of each machine through the tailnet. Tailscale SSH is not required (if you enabled it, it also works as long as it accepts your key).
* Disable key expiry for the NAS and the Pi in the Tailscale admin console, otherwise they drop off the tailnet every 180 days.
* A NAS that is **powered off** is not reachable through Tailscale: that is why the always-on Pi sends the Wake-on-LAN packet on the local network.

## SSH keys

Key authentication is recommended. In **Dashboard › ⋮ of the NAS or Raspberry Pi card › SSH connection**:

* **Generate Ed25519** creates a new key pair on the device (secure random, OpenSSH format). The private key goes straight to secure storage; the dialog shows the public key with *Copy* buttons and a one-liner that installs it:
  ```bash
  umask 077; mkdir -p ~/.ssh && touch ~/.ssh/authorized_keys && chmod 700 ~/.ssh && chmod 600 ~/.ssh/authorized_keys && (grep -qxF 'ssh-ed25519 AAAA… celeaucloud-nas' ~/.ssh/authorized_keys || echo 'ssh-ed25519 AAAA… celeaucloud-nas' >> ~/.ssh/authorized_keys)
  ```
* **Install on device**: if the device still accepts passwords, choose *Password* authentication, save, then press *Install on device*: the app appends the public key to `authorized_keys` for you. Switch back to *Private key* afterwards.
* **Paste key / Import file**: use an existing private key (`id_ed25519`, RSA or ECDSA, OpenSSH or PEM format). Encrypted keys are supported: the passphrase is asked once and stored in secure storage.
* **Use Pi/NAS key**: reuse the key of the other device.

To create a dedicated key on a computer instead:

```bash
ssh-keygen -t ed25519 -C celeaucloud -f ~/.ssh/celeaucloud
ssh-copy-id -i ~/.ssh/celeaucloud.pub user@100.x.y.z     # once per device
# then import ~/.ssh/celeaucloud (the private file, not .pub) in the app
```

**Host keys:** the first successful connection records the server's host key fingerprint (`SHA256:…`, same format as `ssh-keygen -lf`). Later connections are refused if it changes, with an explicit warning. After a reinstall, use *Forget trusted host key*.

## Raspberry Pi setup

The scripts are in [`server/pi/`](server/pi/): the night sync (`synchro_nuit.sh`) and the wake service (`wake_api.py`, see [Wake service](#wake-service-raspberry-pi)). Nothing of your network is in the repository: addresses, MAC and paths come from config files, and only examples (`*.example`, made-up values) are provided.

1. Raspberry Pi OS Lite, SSH enabled (`sudo raspi-config` › Interface Options › SSH), Tailscale installed.
2. Wake-on-LAN tool: `sudo apt install wakeonlan` (or `etherwake`, which needs root).
3. **Nightly sync script.** Copy `server/pi/` to the Pi, then:
   ```bash
   sudo install -d -m 755 /etc/celeau
   sudo install -m 755 synchro_nuit.sh /usr/local/bin/synchro_nuit.sh
   sudo install -m 600 synchro.conf.example /etc/celeau/synchro.conf   # then edit it
   sudo chown <user> /etc/celeau/synchro.conf                          # the user cron runs as
   ```
   Edit `/etc/celeau/synchro.conf`: the NAS (`user@100.x.y.z`), its MAC address, the SnapRAID configuration, the path of `synchro.log`, whether the NAS has the [auto shutdown](#auto-shutdown-nas) (`AUTOSHUTDOWN_INSTALLED`), the day of the weekly scrub (`SCRUB_DAY`). The Pi needs its own SSH key authorised on the NAS (`ssh-keygen` + `ssh-copy-id` on the Pi), and the NAS user needs passwordless `sudo` for `snapraid` (`<user> ALL=(root) NOPASSWD: /usr/bin/snapraid`) and, only without auto shutdown, for `systemctl poweroff`.

   What a run does, and writes to `synchro.log` (the lines the app reads, see [Format of `synchro.log`](#format-of-synchrolog)):
   * takes a lock (`flock`) so that two runs never overlap;
   * writes `=== <date> start ===`;
   * if the NAS answers `ssh exit`, it is **not woken**; otherwise `wakeonlan <MAC>`, then it asks `ssh exit` every 3 s for up to 15 minutes, and if the NAS never answers writes `sync FAILED (serveur injoignable)`;
   * runs `snapraid -c <config> sync` on the NAS: `sync OK` or `sync FAILED (<code>)`;
   * **once a week** (the day you set), after a good sync, a small `scrub -p 5 -o 10`: `scrub OK` or `scrub FAILED (<code>)`;
   * powers the NAS off **only if it woke it and the NAS has no auto shutdown of its own** (`AUTOSHUTDOWN_INSTALLED=no`). By default it leaves the NAS to the auto shutdown, which waits for the transfers of the family;
   * writes `=== <date> end ===`.

   Test it by hand first: `/usr/local/bin/synchro_nuit.sh; tail synchro.log`. The script has shell tests (`bash server/pi/test_synchro_nuit.sh`, with a fake `ssh` and `wakeonlan`), run by the CI.
4. Schedule it, for the user that owns the config (or let CeleauCloud do it in *SnapRAID › Nightly sync schedule*, which writes `<script> >> <log> 2>&1`):
   ```
   30 3 * * * /usr/local/bin/synchro_nuit.sh
   ```
5. In CeleauCloud, **Dashboard › ⋮ of the Raspberry Pi card › Sync script**: set the two paths (absolute, or `~/…`): the script, and the `synchro.log` of `LOG_FILE`. Enable *Run the Pi script as root* only if it needs it, and *Schedule lives in the root crontab* if the job is in `sudo crontab -e`.

If you already have a script of your own, it keeps working: the app only needs the `=== <date> start ===`, `sync OK` / `sync FAILED (<code>)` lines (and `scrub …`). If it powers the NAS off when done, remember that someone may be using it: with the auto shutdown installed you can remove that step.

## Wake service (Raspberry Pi)

This is the only way the app wakes the NAS: every wake button, for every role, uses a small HTTP service running on the Pi. It is [`server/pi/wake_api.py`](server/pi/wake_api.py) (Python 3, standard library only, every value from the environment). Any service that answers this contract works too:

| Request | Answer |
|---|---|
| `GET /status` | `200 {"nas":"up"}` or `200 {"nas":"down"}` |
| `POST /wake` | `202 {"sent":true}`; `429` if called less than 30 s after the previous one |
| `POST /sync` | `202` sync started; `409` one is already running; `429` asked again too soon (anti-repeat limit of the service, 60 s); `503` the NAS is off (wake it first); `501 {"error":"sync_not_configured"}` the service has no sync command (`SYNC_CMD`) |
| `GET /sync/status` | `200 {"state":"idle|running|done|failed","started":"<ISO 8601 or null>","finished":"<ISO 8601 or null>","exit_code":<int or null>,"detail":"<last lines of SnapRAID's output or null>"}` |
| any request without the right `Authorization: Bearer <token>` | `401` |

Installing it on the Pi:

1. Copy `server/pi/` to the Pi and install the files:
   ```bash
   sudo install -d -m 755 /usr/local/lib/celeau /etc/celeau
   sudo install -m 755 wake_api.py /usr/local/lib/celeau/wake_api.py
   sudo install -m 600 wake.env.example /etc/celeau/wake.env       # then edit it
   sudo install -m 644 celeau-wake.service /etc/systemd/system/
   ```
2. Edit `/etc/celeau/wake.env` (every value in the example is made up): a long random `WAKE_TOKEN` (`openssl rand -hex 32`), the NAS (`NAS_MAC`, `NAS_IP`, `NAS_PORT`), `BIND_IP` = the **Tailscale address of the Pi** (`tailscale ip -4`), never a public interface and never behind a port forward, and `PORT` (8787 in the examples). The file stays readable by the service user only.
3. **Express Sync needs a real user.** `SYNC_CMD` runs `ssh` on the NAS. With the unit's default `DynamicUser=yes` the service has no entry in `/etc/passwd` and `ssh` stops with *No user exists for uid …*. Run it as the Pi user that owns the SSH key authorised on the NAS:
   ```bash
   sudo systemctl edit celeau-wake      # paste celeau-wake.override.conf.example, with your user
   ```
   (`DynamicUser=no`, `User=<user>`, `ProtectHome=read-only`, `ReadWritePaths=/home/<user>/.ssh`.) That user must have connected to the NAS once, so that its host key is known. If you only want the wake, the default unit is enough and `SYNC_CMD` stays empty (`POST /sync` then answers `501`).
4. Start it:
   ```bash
   sudo systemctl daemon-reload && sudo systemctl enable --now celeau-wake
   systemctl status celeau-wake
   curl -s -H "Authorization: Bearer <token>" http://<pi-tailscale-ip>:8787/status    # {"nas": "up"|"down"}
   ```
5. In CeleauCloud on each device: the first step of the sign-in screen, or **Settings > Connections > Wake service** (a *Family profile* export carries both values): the address, for example `http://<pi-tailscale-ip>:8787`, the token, then *Test*. The token is kept in the system keychain / keystore.

**Express Sync** (the ⚡ button of the Cloud, for everyone) asks the Pi for a SnapRAID sync with `POST /sync`: no SSH from the app. How the Pi runs it is up to your service. While it runs the button shows progress and the app reads `/sync/status` every 10 s. Without a wake service the button is disabled; a service without these two requests is reported as such, and `501 sync_not_configured` is explained as "Express Sync is not set up on the Raspberry Pi" (set `SYNC_CMD` in the environment file of the service). When a sync fails, the administrator sees the exit code and the last lines SnapRAID printed (`detail`) in a block that can be copied, and a *Force sync…* button when SnapRAID asked for `--force-empty` (see [SnapRAID page](#snapraid-page)). Members only see that it failed: SnapRAID's output can name files, and members must not see each other's.

*Wake server* sends `POST /wake` (a `429` means a request is already on its way), then polls `/status` every 5 s for up to 5 minutes; you can stop waiting at any time. When FileBrowser does not answer, the app asks `/status`, says whether the server is off, offers **Wake up server** and also waits for FileBrowser. If the server goes off during a transfer, wake it and press **Resume** (uploads continue where they stopped) or **Retry** (downloads start again). Resuming works while the app stays open; if FileBrowser restarted, a large upload starts over and the unfinished temporary file is replaced.

## SnapRAID page

Administrators only. It shows, from the night journal of the Pi and from `snapraid status`:

* **Last successful sync** and **last failed sync** (date and code, with *a later sync succeeded* when it healed), **last night scrub**. A *health alert* is raised when the last successful sync is older than **48 hours** (adjustable: *Change the limits*) and when nothing has been scrubbed for **30 days** (adjustable). The scrub age is the last `scrub OK` of the journal, or *Scrub now*, or, failing both, the age of the least recently checked block reported by SnapRAID.
* **Never scrubbed**: the part of the array that no scrub has checked, and the age of the oldest block (its last scrub *or sync*: a sync renews the blocks it writes, so this is the age of the least checked block, not the date of the last scrub).
* **Scrub now**: `snapraid -c <config> scrub -p 5 -o 10` over SSH (5 % of the array, blocks at least 10 days old), live output, stoppable. The regular scrub belongs to the Pi's night script (`scrub OK` / `scrub FAILED (<code>)` in the journal).
* **Force sync…**: `snapraid -c <config> --force-empty sync` over SSH. SnapRAID refuses to sync when *all* the files of a data disk have vanished, which is what a **disk that is not mounted** looks like; forcing it makes the parity forget those files. The app therefore shows SnapRAID's warning, the mount state of every data disk (`findmnt`), and asks you to type `FORCE`. It is never automatic, never offered to members, and written to the activity log. When an Express Sync fails with that message, the button is offered right in the error.

### Format of `synchro.log`

The app reads these lines of the night script (times are the Pi's local time; any other line is ignored). It is also shown in *Dashboard › Raspberry Pi › Sync script* (*Format of the sync log*).

```
=== 2026-12-07 03:00:01 start ===
sync OK                              or: sync FAILED (<code>)
scrub OK                             or: scrub FAILED (<code>)
smart WARNING <disk> <detail>             (only when you set SMART_DISKS)
smart UNREADABLE <disk>                   (SMART_DISKS: smartctl gave no verdict)
disk FULL <mount point> <percent>         (only when you set DISK_MOUNTS)
disk UNREADABLE <mount point>             (DISK_MOUNTS: df gave nothing)
=== 2026-12-07 03:42:11 end ===
```

`<code>` is the exit code, or a few words (`sync FAILED (serveur injoignable)`). A run without an `end` line was cut short.

## Alerts

Administrators only: the **Alerts** destination of the menu (a badge on it and on ☰ counts the unread ones). **No notification is ever sent**: nothing wakes your phone, so look at this page once a week.

* **What is listed**, newest first with date, origin and severity: night sync and scrub failures from `synchro.log` (also the nights when the app was closed: they are found at the next opening), a NAS that did not answer after being woken, a sync that is late (48 h, adjustable) or a scrub that is, Express Sync and Force sync failures, a wake that got no answer, an auto shutdown that could not publish its delay, SMART verdicts and worrying attributes, a disk that could not be read, a disk or the pool above 90 %, a stale USB backup (30 days, adjustable), a missing SnapRAID configuration and a cloud folder that is not the one FileBrowser serves.
* **Read and unread.** Tap an alert to mark it read (or unread); *Mark all as read* in the bar. A problem that is **still there** comes back unread the day after you read it, so one click cannot hide it for good; one that went away and returns is a new alert.
* **History.** Kept 90 days on the device. *Copy* (per alert, or *Copy all*) puts plain text in the clipboard.
* **From the night script.** `server/pi/synchro_nuit.sh` also writes `disk FULL <mount> <percent>` for the mount points of `DISK_MOUNTS` at or above `DISK_FULL_PERCENT`, and `smart WARNING <disk> <detail>` for the disks of `SMART_DISKS` (failed verdict, or attributes 5, 197, 198 above zero; the NAS user needs sudo for `smartctl`). A listed disk or mount point that cannot be read at all (wrong name, `smartctl` missing, no `sudo`, a disk that does not answer) is written `smart UNREADABLE <disk>` or `disk UNREADABLE <mount point>` and shown as an alert: silence only ever means that the check was made. After an update of the app, copy the new script to the Pi (`sudo install -m 755 synchro_nuit.sh /usr/local/bin/synchro_nuit.sh`). See `synchro.conf.example`.

## USB drives

For administrators; everything runs on the NAS over SSH, the data never goes through your device.

* **What is listed.** Only disks that `lsblk` reports as USB (`TRAN=usb`). A disk is left out entirely when one of its volumes holds the system or swap, belongs to RAID, LVM, ZFS or an encrypted volume, is named in a SnapRAID configuration (`/etc/snapraid.conf`, `/etc/snapraid/*.conf` or the one chosen on the SnapRAID page: data, parity or content, mounted or not), is a mergerfs branch, or holds the cloud folder. If the SnapRAID configuration cannot be read, nothing is listed.
* **First use.** Set the *Cloud folder on the NAS* (the left side of `:/srv` in the FileBrowser Docker configuration); *Detect* finds it. It is checked against what FileBrowser shows before every copy. Administrators find it in **Settings › Server storage**, with *Backup to a USB drive*; both are also in *Dashboard › ⋮ of the NAS card › Commands & folders*, with the pop-up and root options.
* **With a mergerfs pool** (for example `/srv/mergerfs/pool/Medias`) the folder must be the one **on the pool**: copies go through the pool, never straight onto one of its disks, and the app refuses a cloud folder that lies on a branch of the pool. If the saved folder is no longer the one the FileBrowser container serves (container recreated, pool moved), the app says so in *NAS health*, in the settings and at the top of the USB window, with a button that switches to the right folder after checking it. The disks of the array (every branch of the pool, every data and parity disk of SnapRAID) are never offered as USB drives, even when they hang on USB.
* **Mounting.** The app mounts the drive under `/media/celeau-usb/` (as root, `nosuid,nodev,noexec`): FAT32, exFAT, NTFS, ext2/3/4. OpenMediaVault is not involved. A drive already mounted anywhere is reused, never mounted a second time; when detection starts, the app removes its own duplicate mounts, those of drives unplugged without being ejected, and the empty folders. *Eject* writes pending data and unmounts what the app mounted; if the NAS itself mounted the drive, the app says so and leaves it (unmount it in OpenMediaVault before unplugging).
* **Pop-up.** While you are using the app, it looks every 15 seconds for a new drive. It stops after 2 minutes without input, so that an app left open does not keep the NAS awake.
* **Importing.** *Upload > Import from a USB drive plugged into the server* (administrators), into the cloud folder shown; the destination can be changed in the explorer. Select several files and folders, or drag them (mouse) onto a folder. Copy only: the drive is never changed, and nothing goes from the cloud to a drive.
* **Before copying** the app checks the cloud folder, the quota of the member or Family folder receiving the files (total size of the selection) and the free space of the NAS. One copy at a time.
* **While copying** each item is written under a hidden temporary name, then renamed: an unfinished file never appears as a real one. *Stop* ends the copy on the NAS and removes the unfinished item. Nothing is ever overwritten (`name (1)`). Symbolic links and special files are not copied.
* **Owner and rights.** Copies get the owner, group and group / other rights of the destination folder, so that FileBrowser can read, change and delete them. This is checked, and a copy for which it fails is removed: turn on *USB transfers as root* then.
* **Members' folders** can receive files; their content is not shown.

### Backup to a USB drive

For administrators: **Settings › Server storage › Backup to a USB drive** (also in *Dashboard › ⋮ of the NAS card › Commands & folders*). `rsync` runs on the NAS (install it with `sudo apt install rsync`), from the cloud folder to a drive plugged into the NAS; nothing goes through your device. The drive is chosen, mounted and ejected exactly like for an import (real USB drives only, never an array disk, never mounted twice).

* **Where.** Only into the `CeleauCloud-backup/` folder of the drive, which the app creates. Nothing else on the drive is ever written, and the drive cannot be the one holding the cloud.
* **Incremental.** A second backup copies what is new or changed (size and time). **Nothing is deleted from the drive** unless you turn on *Mirror deletions*, which asks you to type `MIRROR`, removes only inside `CeleauCloud-backup/`, only after copying, and skips a source folder that is empty (what a disk that is not mounted looks like).
* **What.** Choose the folders; each member folder is copied as it is and is a line of its own. `.trash/` and `.versions/` are left out unless you turn on *Include the trash and versions*; the app's own folders (`.celeau*`, so the quota book too) are never copied.
* **Safe.** The free space of the drive is checked before copying; *Stop* ends it and removes the temporary files; the report shows totals per folder and **never a file name** (rsync errors are reduced to their cause, e.g. *Permission denied (13)*).
* **FAT32.** A FAT32 (`vfat`) drive holds no file of 4 GiB or more. The app checks before copying, says how many files are concerned (never which), and lets you cancel or copy the rest; the backup is then reported *incomplete* and the date of the last backup does not move. Format the drive in exFAT, NTFS or ext4 to back everything up.
* **Not in the backup.** Only files are copied. The **FileBrowser accounts** and the **shared links** are not (they are in FileBrowser's own database), and neither are the **quotas and member settings** (the `.celeau*` files, left out on purpose).
* **After losing the NAS.** 1. Create the accounts again, with the **same names**, and set their quotas. 2. Copy their folders and the shared ones back with the command below. 3. Give the files back to FileBrowser's user. Shared links have to be made again.
* **Alert.** The date of the last *complete* backup is remembered; after 30 days (adjustable, or never) the Alerts show it. Nothing is said before the first backup.
* **Restore.** Plug the drive into the NAS, mount it, and copy back the folder you need into the cloud folder, for example `sudo rsync -rt /media/<drive>/CeleauCloud-backup/users/<member>/ <cloud folder>/users/<member>/`, then give it back to FileBrowser's user (`sudo chown -R <uid>:<gid> …`). Without a drive format that keeps owners (FAT, exFAT, NTFS), ownership is not in the backup. rsync replaces every file that differs with the copy of the drive, **even a newer one**: over a folder that has been used since the backup, add `--update` to keep the newer files.

## Auto shutdown (NAS)

Members can wake the NAS but cannot turn it off. The NAS turns itself off once it has been idle for **20 minutes** (adjustable), whether or not any app is open. It is a script run every minute by a systemd timer, in [`server/nas/`](server/nas/).

The NAS is idle only when all of this holds for the whole delay:

* average network traffic below `NET_THRESHOLD_KBPS` (20 KiB/s by default);
* no `snapraid`, `rsync` (a waiting `rsync --daemon` does not count), `cp`, `mv`, `apt`, `apt-get`, `aptitude` or `dpkg` process, and no package manager lock;
* no open SSH connection;
* no keep-awake file: `sudo touch /run/celeau-keepawake` blocks the shutdown until you remove it or reboot;
* **no member signals a transfer** (see below).

If a check cannot be made, the NAS stays on (except the transfer signal, below). After a boot the count starts from zero, so the nightly sync has the whole delay to connect, and it keeps the NAS on while its SSH session or `snapraid` runs.

Install it on the NAS (copy the `server/nas` folder there first):

```bash
sudo install -m 755 celeau-autoshutdown.sh /usr/local/sbin/celeau-autoshutdown
sudo install -d -m 755 /etc/celeau
sudo install -m 644 autoshutdown.conf.example /etc/celeau/autoshutdown.conf
sudo install -m 644 celeau-autoshutdown.service celeau-autoshutdown.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now celeau-autoshutdown.timer
cat /run/celeau-autoshutdown/status        # after a couple of minutes
```

To try it safely, set `DRY_RUN=1` and watch `journalctl -u celeau-autoshutdown`. Needs `ps` and `ss` (installed on Debian / OMV); `fuser` (package `psmisc`) adds the lock check. Tailscale SSH sessions do not go through port 22 of `sshd` and are not seen.

**Transfers of the members.** While an app sends or receives files (upload, download, automatic phone backup, USB import) it keeps, in the home folder of its account, a small file `.celeau/activity.json` and rewrites it every 30 seconds: the account, a device type (`phone` or `computer`), the kind of transfer, how many files and bytes are left, and the date. **Never a file name**: it says who is transferring, not what. The file is removed when the transfers end. `.celeau/` is excluded from quotas.

Two things read it. The NAS script: any `<ACTIVITY_ROOT>/<account>/.celeau/activity.json` modified less than `ACTIVITY_MAX_AGE` seconds ago (120 by default, the date the NAS gave the file, not the phone's clock) keeps the NAS on and writes `transfer:<account>` among the reasons of its status file. Set `ACTIVITY_ROOT` in `/etc/celeau/autoshutdown.conf` to the folder that holds the accounts, for example `/srv/mergerfs/pool/Medias/users`; several folders are separated by a colon, and the administrator's own signal is in the root of the cloud when the administrator has no folder under `users` (`ACTIVITY_ROOT="/srv/mergerfs/pool/Medias/users:/srv/mergerfs/pool/Medias"`). **An absent key, a missing folder or an unreadable one is ignored**, so a wrong path never keeps the NAS on for ever; a signal older than the limit, or dated in the future, is ignored too. And the administrator app, before it shuts the NAS down by hand (see below).

**In the app.** Administrators see the state on the Dashboard and in *Power* (*Auto shutdown in 12 min*, *Waiting: Marie is uploading*, *Disabled*, *Test mode (dry run)*), and change the delay and the test mode there: the app reads `/etc/celeau/autoshutdown.conf` and `/run/celeau-autoshutdown/status` over SSH, and rewrites only `ENABLED`, `IDLE_MINUTES` and `DRY_RUN` as root, leaving every other line alone. Members see *The server turns off automatically after N minutes of inactivity*: the administrator app writes that number into their folder each time it reads the state.

**Shutting down by hand.** Before the administrator app shuts the NAS down or reboots it (Power panel, ⋮ menu of the NAS card, any other entry), it reads the signals of every account (the administrator can read them through FileBrowser) and measures the network rate of the NAS. If someone transfers, it says so (*Marie (phone) is still uploading 37 files (1.2 GB left).*) and offers **Cancel**, **Shut down when transfers finish** and **Shut down anyway** (with one more confirmation). Waiting shows a banner with a countdown: the NAS goes off once nothing has transferred for 2 minutes; the banner can be cancelled. If the app is closed while waiting, nothing happens from the app: the auto shutdown, which respects the same signals, takes over when it is on (the dialog warns when it is off). With no signal but heavy traffic (1 MB/s or more) it says *Heavy network activity (12 MB/s) from an unknown source (web interface?)*: a transfer from the FileBrowser web page is not signalled.

**What keeps it on.** The app stops its periodic requests when nobody uses it: in the background, or after 2 minutes without a click or a key. It then closes the consoles that sit idle at a prompt (a console that runs a program is left alone: closing it would stop the program) and every SSH connection nothing is using. An administrator app in front, used, on the Dashboard with auto refresh, or a console in use, does keep the NAS on.

## NAS setup (OpenMediaVault / Debian)

1. **SSH**: OMV › *Services › SSH* › enabled, *Public key authentication* on. In OMV, the user must belong to the **`_ssh`** group (*Users › Users › edit › Groups*). On plain Debian: `sudo apt install openssh-server`.
2. **Wake-on-LAN**: enable it in the BIOS/UEFI, then make it persistent:
   ```bash
   sudo ethtool -s enp3s0 wol g        # interface name from `ip link`
   ```
   (OMV: *Network › Interfaces › edit › Wake-on-LAN* checkbox.)
3. **SnapRAID**: configured as usual (OMV snapraid plugin or `/etc/snapraid.conf`). Every SnapRAID command of the app passes `-c <file>`: `/etc/snapraid.conf` if it exists, otherwise the file of `/etc/snapraid/*.conf` (where the OMV plugin writes it; a link such as `array1.conf` and the file it points to count as one, found by `readlink -f`). With several real files the only `omv-snapraid-*.conf` is used, otherwise choose one on the SnapRAID page (*Configuration file*); *Check* shows which one is used. *Express sync* runs `snapraid sync` (editable in *Dashboard › ⋮ of the NAS card › Commands & folders*); a command that names its own script or already has `-c` runs unchanged. The nightly script of the Pi is yours: add `-c` there if the NAS has no `/etc/snapraid.conf`.
4. **USB drives**: nothing to mount by hand, see [USB drives](#usb-drives). Install the drivers for the drives you use (`sudo apt install rsync exfatprogs ntfs-3g`). `rsync` gives the progress; `cp` is used without it.
5. **Files / Cloud**: install FileBrowser as described below.

## FileBrowser setup (Docker)

The *Cloud* tab talks to [FileBrowser](https://github.com/filebrowser/filebrowser) (`filebrowser/filebrowser`, Apache-2.0), a small web file manager that runs on the NAS. CeleauCloud uses its REST API; you can also keep using its web interface.

> [!WARNING]
> **FileBrowser was archived on 2026-09-01: v2.63.23 is its last release and it receives no security fixes any more.** Its README lists known issue classes that will never be fixed (command execution / hooks, and JWT sessions that cannot be revoked). CeleauCloud therefore expects it to be reachable **only inside your tailnet**: never forward its port on your router, never use Tailscale *Funnel* for it, keep the command runner disabled, and give every person their own account.

### 1. Run the container

On OpenMediaVault, install the *compose* plugin (omv-extras), or use plain Docker on Debian. Create a folder for the stack (for example on your system SSD) with this `compose.yaml`, replacing the data path and the user/group IDs:

```yaml
services:
  filebrowser:
    image: filebrowser/filebrowser:v2.63.23   # last release: pin it
    container_name: filebrowser
    # Unprivileged NAS user that owns the shared folder (`id -u` / `id -g`).
    user: "1000:100"
    ports:
      # Loopback only: published to the tailnet by `tailscale serve` (step 2).
      - "127.0.0.1:8080:80"
    volumes:
      # ONLY the folder CeleauCloud may see (not / and not the whole disk).
      - /srv/dev-disk-by-uuid-XXXX/cloud:/srv
      - ./database:/database
      - ./config:/config
    environment:
      FB_TOKEN_EXPIRATION_TIME: "1h"   # short sessions; CeleauCloud renews them
      FB_DISABLE_EXEC: "true"          # command runner off (already the default)
    security_opt:
      - no-new-privileges:true
    cap_drop: [ALL]
    restart: unless-stopped
```

```bash
mkdir -p database config && sudo chown 1000:100 database config   # same IDs as `user:`
docker compose up -d
docker logs filebrowser    # shows the generated password of the "admin" user (once)
```

FileBrowser resizes JPEG, PNG, BMP and TIFF pictures itself (256 px thumbnails for the grid, 1080 px previews for the viewer; *Original* in the viewer loads the full file). Other formats (GIF, WebP…) are sent as they are, so very large ones show an icon instead of a thumbnail. Keep thumbnails enabled: do not set `FB_DISABLE_THUMBNAILS`.

### 2. Reach it through Tailscale

**Recommended — HTTPS with `tailscale serve`.** With MagicDNS and HTTPS certificates enabled in the Tailscale admin console, run on the NAS:

```bash
sudo tailscale serve --bg 8080
```

FileBrowser is then available, inside your tailnet only, at `https://<nas-name>.<tailnet-name>.ts.net`. Use that URL in CeleauCloud.

*Alternative — plain HTTP on the Tailscale address.* Publish the port on the NAS Tailscale IP instead of loopback (`"100.x.y.z:8080:80"`) and use `http://100.x.y.z:8080`. Traffic is still encrypted by WireGuard between your devices, but the container fails to start if Tailscale is not up yet. CeleauCloud warns you if a plain `http://` URL points outside Tailscale (for example a `192.168.x.y` LAN address), because the password would then travel unencrypted.

### 3. Create the accounts

1. Open the URL in a browser and log in as `admin` with the password from `docker logs`. Change it immediately (*Settings > Profile*; at least 12 characters).
2. In CeleauCloud, sign in with an **administrator** account whose scope is the root (the `admin` account, or another administrator). This unlocks the NAS tools.
3. **Family & quotas > New member** for every other person. Do not create family accounts by hand: the app sets the server rules that keep them apart and checks them.

The username and password are stored in the system keychain / keystore; the session token (JWT) stays in memory only and is renewed automatically before it expires.

## Family mode

The role is decided by the server, from the FileBrowser permissions of the account:

| Role | FileBrowser account | What the app shows |
|---|---|---|
| **Admin** | Administrator | Everything a member has, plus the administration entries of the menu |
| **Standard** | Any other account | *Cloud* and *Settings*: no administration page, SSH, alerts or account management |

Folders on the server:

```
/Family/              shared by everyone
/users/<name>/        personal folder of one member
/.celeau-admin/       master copy of the quotas (administrators)
```

A member account gets three server rules, in this order: deny `/`, allow `/users/<name>`, allow `/Family`. FileBrowser itself refuses everything else, also in its web interface. When it creates an account, the app signs in as that member and verifies it; if the check fails the account is removed. Accounts created outside the app are flagged *NOT ISOLATED* until you press *Isolate*. Deleting an account never deletes its files.

**Passwords.** The password of a new member (typed twice, 12 characters at least) is **provisional**: at the first sign-in the app asks them to choose their own, and again after an administrator reset. FileBrowser has no such option, so the flag is kept in the member's `.celeau/member.json`; the FileBrowser web page does not enforce it. Everyone can change their password in *Settings*. The administrator is not asked for their own password again: the one stored on the device is sent to the server, which still checks it.

**Quota ceiling.** The quotas of all accounts plus the `/Family` quota can never exceed the capacity of the server minus a **safety margin** (32 GB by default, set in *Family & quotas*). The capacity is what FileBrowser sees (the whole pool when its container serves a folder of the pool, not one disk), read each time, so a disk added to a mergerfs pool counts at once. If the Dashboard has read the pool and FileBrowser sees a size that is 10 % or more away from it, *Family & quotas* says so: the container probably serves a folder of a single disk. The margin covers the size differences between disks and the overhead of SnapRAID parity; SnapRAID rounds every file up to its `blocksize` (256 KiB by default), so with many small files the overhead can exceed the margin on a data disk as large as the parity disk. If a disk is removed and the quotas no longer fit, nothing is deleted: the administrator is warned. Accounts without a quota are not counted.

**Quotas** (GB or TB, per member and optionally for `/Family`) are stored on the server, so they apply on every device. FileBrowser has no quotas of its own: **CeleauCloud enforces them** before each upload, copy or move. The trash counts. The FileBrowser web page and other clients are not limited, and a determined member could edit their own quota file.

**NAS health alerts** (administrators, over SSH, while the app is open): disk use above 90 %, disks above 50 C, CPU above 75 C, failing SMART status or bad sectors (needs `smartmontools`), and SnapRAID errors.

> **Upgrading from 2.x:** if CeleauCloud used a non-administrator FileBrowser account, you now get the Standard role. Sign in with an administrator account to get the NAS tools back: the SSH settings already on the device are given to the first administrator who signs in.

**SSH settings and accounts.** Each administrator account keeps its own SSH settings on the device, encrypted with its App Lock (without a lock, only the secure storage of the system protects them; turning the lock off says so first). Removing the FileBrowser server asks what to do with them: delete them too (default), or keep them encrypted, which needs the PIN or password and keeps the App Lock of that account for its next sign-in.

## Shared links

*Share* (toolbar: the selected item, else the folder shown) or *Share by link* (menu of a file or folder) makes a FileBrowser public link, for 7 days, 1 day, 30 days, 1 hour or **permanently**, with an optional password. **A link only works for someone with access to your Tailscale network** (the app says so wherever a link is shown). Whoever has the link of a folder sees everything in it, including what is added later. The whole Cloud and whole personal folders cannot be shared (the trash is in them).

*Cloud > ⋮ > My shared links* lists the active links, to copy or revoke them. A member only sees and revokes their own. An administrator also sees the others' and can revoke them, without the names of what is in private folders and without copying them.

A FileBrowser link follows a **path**, not a file, and FileBrowser keeps it after a rename: CeleauCloud therefore removes the links to what you rename, move or delete in the app (below it too), as far as your account may. A change made elsewhere (web page, network share, another member in *Family*) leaves the link: an item given the old name would be shared. *My shared links* points out your links with nothing behind them.

Members need the *share* permission: accounts created or isolated by this version have it. For existing ones: *Family & quotas > ⋮ > Allow shared links*. An account without it sees no *Share*, no *Share by link* and no *My shared links* (the app reads the rights at sign-in and each time it comes back to the front). The server also stops serving the links that account had made, and refuses to let it list or revoke them: they work again if the right is given back, and an administrator can revoke them meanwhile.

## Privacy

* **Standard members are separated by the server.** One member cannot list, open, move or delete the files of another.
* **The server administrator can technically access every file** (FileBrowser administrator account, SSH, physical access to the disks). The app does not show an administrator the folders of other members, only the space each one uses, but this is a courtesy of the app, **not a technical barrier**. Tell your family members.
* Everything in `/Family/` is visible to all members.
* CeleauCloud has no analytics and no server of its own.

## Gallery, trash and parity

* **Gallery**: server-generated thumbnails, loaded as they appear and cached on the device; *Gallery by date* shows the photos and videos of a folder and its sub-folders. Videos stream directly.
* **Quick sort**: swipe right to keep, left to move to the trash, *Undo* to go back. On desktop: arrow keys and Backspace.
* **Trash**: every deletion in the app goes to `.trash` in your own folder (also for items deleted from *Family*). Restore never overwrites. Only deleting from the trash is permanent. Items older than 30 days are removed when the app opens. Deleting from the FileBrowser web page does not use this trash.
* **Protected by parity**: a file whose modification date is older than the start of the last successful SnapRAID sync is marked protected, otherwise *Not protected yet (waiting for the next sync)*. Standard users need no SSH: the **administrator app** writes the date into `.celeau/member.json` of every member, after a successful *Express sync* and, when it opens, from the last `sync OK` run of the Pi's `synchro.log` (lines `=== YYYY-MM-DD HH:MM:SS start ===`). So the date moves only when an administrator opens the app. Without a date nothing is claimed protected; files of the last day show as waiting for the sync. Limits: the app judges by date, so a file copied to the server with an older date (or moved since the sync) may show as protected before the next sync has seen it.

## File versions

Replacing a file from the app keeps its old content: in the Cloud, the menu of a file has **Replace with a new version…** (pick the new file) and **Versions** (date, size and the device that replaced it; *Open* gives a temporary copy to preview or save, *Restore* puts it back and keeps the current content as a version too).

* **Where.** In your own folder: `<your folder>/.versions/<path of the file>/<date>_<name>`, with a small `.json` description next to it. The folder is hidden; it is never shown to anyone else, **the administrator included** (like the trash), is never shared by link and is left out of the USB backup unless you ask for the trash and versions to be included.
* **How long.** Up to **5 versions** per file and **30 days** (Settings › Cloud: *Versions kept per file*, *Keep versions for*). The limits are applied at every replacement and, with the trash purge, when the app opens.
* **Quota.** Versions count toward your quota, like the trash.
* **Limit.** Only a replacement **made from the app** is kept. A file changed by another program (a sync client, WebDAV, the FileBrowser web page...) has no history. The shared `Family` folder has none either: only the files of your own folder do.
* **Safe.** The new content is fully uploaded before it takes the old one's place; if that fails the old content is put back, and no old version is deleted before the limits say so.

## Phone backup

Off by default; each user turns it on from **Cloud > menu > Phone backup**, for their own account on that phone. New photos and videos (optionally the whole library) go to `Phone backup/<year>/<month>/` in your folder.

* **Never sent twice**: each file is identified by its SHA-256, recorded on the server in `.celeau/backup-index.json`, so renaming it or changing phone does not duplicate it. A file you delete from the server is not sent again.
* **Safe**: uploads resume after an interruption, the size is checked on the server, your quota applies, and **the app never deletes or modifies anything on the phone**. You may delete originals yourself after 24 hours, once the parity sync has passed.
* **Android**: also runs in the background about every hour (WorkManager) when a network is available; battery savers may delay it.
* **iOS limitation**: the app is distributed unsigned, so backup happens only when the app is opened and while it is used.
* **Desktop**: not available; use *Upload a folder*.

## Updates

At launch the app asks GitHub for the latest **stable** release of this repository (pre-releases are not offered). If it is newer, it shows what changed, with **Install** or **Later**; nothing is downloaded or installed without confirmation. You can also use **Settings > About > Check for updates**.

* **Android**: downloads the APK and opens the system installer (Android asks once to allow it).
* **Windows**: downloads and starts the installer.
* **iOS, macOS, Linux**: shows how to update by hand, with a link to the release.

Every download is verified against `SHA256SUMS.txt` published by CI; a file that does not match is deleted. The checksum protects against damaged or truncated downloads, not against someone who controls the GitHub repository.

> **Android signing (maintainers):** an update installs over the app only if both APKs are signed with the same key. Without a configured key, CI signs with a throwaway debug key that changes at every build, so in-app updates fail ("package conflicts") and the app must be reinstalled. Set the repository secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD` and `ANDROID_KEY_ALIAS` (the key password must equal the keystore password), and keep a backup of that keystore.

## Export and import settings

**Settings > Export & import** writes a `.celeau` file encrypted with a passphrase of at least 10 characters (AES-256-GCM, key derived with PBKDF2-HMAC-SHA256, 600,000 iterations). A lost passphrase cannot be recovered.

| Export | Contains |
|---|---|
| **Admin (full)** (administrators) | Every setting, SSH connections, keys and passwords, trusted host keys, FileBrowser account and password, wake service. Whoever opens it controls your servers. |
| **Family profile** | Only the FileBrowser address, the member's user name, the wake service address and token, and display preferences. Never SSH data nor administrator credentials. |

Importing (also from the sign-in screen) shows a summary before anything changes. The App Lock is not exported. Note that the wake token in a family profile lets its holder wake the server.

## Root actions and sudo

Reboot, shutdown, updates, SnapRAID and (optionally) Pi scripts and USB transfers run as root. For each device, choose **one** of:

* **Log in as root** (not recommended).
* **Store the sudo password** in the app (*Dashboard › ⋮ of the device › SSH connection › Set sudo password*). It is kept in secure storage and passed to `sudo -S` through the SSH channel's stdin, never on a command line and never logged.
* **Passwordless sudo** for the SSH user. The app wraps every root command in `sh -c '…'`, so the rule must allow it, for example `/etc/sudoers.d/celeaucloud` (edit with `sudo visudo -f /etc/sudoers.d/celeaucloud`):
  ```
  nas-user ALL=(ALL) NOPASSWD: ALL
  ```
  This grants full root to whoever holds the SSH key: protect the app with the App Lock.

Without either, root actions fail fast with `sudo: a password is required` instead of hanging.

## Using the app

* **Navigation**: a vertical menu, fixed on the left from 800 px; on phones the ☰ button opens it as a panel (closes on an outside tap or a swipe). Administrators: *Cloud*, *Dashboard*, *Power*, *Family & quotas*, *SnapRAID*, *Logs*, *Consoles*, then *Settings* at the bottom. Members: *Cloud*, *Wake*, *Settings*.
* **Power** / **Wake**: a small panel with the state of the NAS and *Wake NAS* (through the wake service). Administrators also get *Shut down NAS* and the automatic shutdown (on or off, delay).
* **Dashboard**: NAS health, automatic shutdown and both devices (CPU, memory, temperature, storage). Pull down or press ⟳ to refresh; choose the auto-refresh period in the app bar. The ⋮ menu of each card holds shutdown, reboot, system update, the SSH connection and the commands of that device (and, on the Pi, the sync script). Updates open a live console with elapsed time, exit code, *Stop* and *Copy*; leaving it does not stop the command.
* **SnapRAID**: express sync (live), *Force sync…*, last sync / last failure / scrub status, *Scrub now*, configuration file, run the Pi script in the background, read `synchro.log` (last 200/500/2000 lines or whole file), edit the cron schedule (enable/disable, edit, add, remove).
* **USB drives**: plug a drive into the NAS, or choose *Upload › Import from a USB drive plugged into the server*. See [USB drives](#usb-drives).
* **Cloud**: *All files* browses folders (breadcrumbs, ↑, pull to refresh); *Photos*, *Videos* and *Documents* list matching files of the current folder and its sub-folders (*Everywhere* widens the search to the whole account); the search field filters by name, results appear as the server finds them. The icon bar above the search field holds, most used first: *Upload* (files, photos & videos from the gallery on mobile, a whole folder on desktop), *New folder*, *Share*, *Select*, *Sort* (name, date, size or type), grid (thumbnails) or list, *Refresh*, *Express Sync* and *Transfers*; each shows its name on hover or long press. ⋮ holds the trash, *My shared links*, gallery by date, start folder, hidden files, quick sort, storage usage and phone backup, plus the icons that do not fit on a narrow screen.
  * **Open**: photos (swipe, pinch or double-tap to zoom, ← → on desktop), videos, music and text open in the app. Everything else (PDF, office documents…) is copied to a temporary file and opened with the application of the system. Programs and scripts are never opened this way: download them.
  * **Download**: desktop asks where to save (can be turned off in Settings); phones save to *Downloads* (Android 10+) or through *Save as*, and can send the file to another app (*Send file*). A folder, or several items, arrive as one ZIP built by FileBrowser.
  * **Select**: long press on phones; Ctrl+click, Shift+click and Ctrl+A on desktop. Then download, send (phones), copy, move or delete (to the trash).
  * **Share by link**: see [Shared links](#shared-links).
  * **Menus and keys**: ⋮ on every item, right-click on desktop; Delete, F2 (rename), Enter (open), Backspace (parent folder), Escape.
  * **Drag and drop** (desktop): from the system file manager into the app to upload into the folder shown; inside the app, onto a folder (or the ↑ button) to move.
  * Running transfers show at the bottom with progress and *Cancel*; *Transfers* (⇅) lists them all.
* **Consoles**: one tab per device; text size, copy selection, paste, clear, interrupt, disconnect, reconnect. Keys go to the tab on screen. They behave like Windows Terminal:
  * **right click** pastes, or copies when text is selected (the selection is then dropped);
  * **Ctrl+C** copies when text is selected, otherwise it is the interrupt sent to the shell. After a copy the selection is gone, so the next Ctrl+C interrupts; the *Interrupt* button of the toolbar always reaches the shell;
  * **Ctrl+Shift+C** always copies (it never reaches the shell), **Ctrl+V** and **Ctrl+Shift+V** always paste; every other Ctrl combination goes to the shell (Ctrl+A is the shell's);
  * select with the mouse; **double click** takes a word, **triple click** a whole line (even one that wraps over several rows);
  * phones: **long press** selects a word, and *Copy* and *Paste* appear on the console (a long press on an empty spot then *Paste* pastes there);
  * macOS and iOS keep Cmd+C and Cmd+V, and Ctrl+C is only the interrupt.

  When a program asks for the mouse (vim, tmux, htop with mouse support) the clicks go to it, not to the selection. On desktop, composed input methods (CJK) are not supported.
* **Logs**: *App logs* (filter, search, export `.log`, clear) and *Activity logs* (what is recorded, and for how long).
* **Settings** (everyone): theme, password, wake service, FileBrowser connection, Cloud start folder and layout, preview cache, App Lock, export and import, reset. The settings that only concern an administrator are on the page they belong to (Dashboard menus, *Power*, *Family & quotas*, *SnapRAID*, *Logs*).

## Security model

* **SSH settings belong to one account.** Addresses, user names, keys, passwords and trusted host keys are stored per account (server address + user name) and loaded only while that account is signed in as an administrator. A member signing in on the same device neither sees nor erases them. When the account has an App Lock, they are encrypted with AES-256-GCM under a key derived from its PIN or password (PBKDF2-HMAC-SHA256, separate salt); without a lock they rely on the secure storage of the system. They are erased only when that same account is no longer an administrator on the server, or by *Reset app*. A short PIN resists a stolen copy of the storage poorly: use a password if that matters. Changing the server address makes a different account: the settings stay under the old address.

* **No secrets in code or in shared_preferences.** SSH settings (with their private keys, passphrases, SSH and sudo passwords), the FileBrowser username and password, the wake service token, the last role confirmed by the server and the App Lock hash live only in `flutter_secure_storage`: Android Keystore, iOS / macOS Keychain (iOS: *this device only*, never synced or restored elsewhere), Windows Credential Manager (DPAPI), Linux Secret Service (GNOME Keyring / KWallet). Non-sensitive preferences (theme, paths, URLs) are in `shared_preferences`.
* **Roles** come from the server. SSH tools are refused to non-administrator accounts. When the server cannot be reached, the last role it confirmed for that very server and account is used.
* **FileBrowser session**: the JWT returned by `/api/login` is kept in memory only (never written to disk, never put in a URL), sent in the `X-Auth` header, renewed with `/api/renew` before it expires, and dropped when the settings change. A wrong password is reported once, without retry loops. A URL that embeds credentials (a user name and password before an `@`) is refused.
* **Preview cache**: thumbnails live in the app's private cache folder, under SHA-256 names (no file names or paths on disk), capped at 200 MB (oldest first), never backed up, cleared when the server or account changes and from *Settings › Connections › FileBrowser › Clear cache*.
* **App Lock**: PIN (4–12 digits) or password, **one per account** (server address + user name) on each device, stored as PBKDF2-HMAC-SHA256 (120,000 iterations, random 16-byte salt). At launch the lock of the last signed-in account is asked before any SSH connection is opened; signing in to another account asks for its own, or offers to create one. Signing out keeps it; removing the account from the device (*FileBrowser > Remove*) deletes it (its SSH settings stay, no longer encrypted, until the same account signs in again or the app is reset). Optional re-lock after one minute in the background; progressive delay after 5 wrong attempts. *Forgot?* only offers a full reset of the app's data.
* **Host key pinning** (trust on first use) with a clear refusal when the key changes.
* **Shell safety**: every path or name sent to the server is single-quoted; sudo commands start with `exec </dev/null` so the password line can never reach the actual command.
* **Logs**: messages never include secrets (no password, passphrase, key, PIN, token or user-defined command is ever logged), and a sanitizer additionally redacts anything that looks like a private key, `password=…`, a JSON password field, URL credentials, bearer tokens, JWTs (`eyJ…`), `X-Auth` headers or a password piped into sudo before writing or exporting. Exported logs do contain host names, user names and file paths: review them before sharing.
* **Network**: only SSH, the FileBrowser and wake service addresses you configured, the GitHub update check, and a loopback-only HTTP proxy for media playback: the player never sees the JWT (FileBrowser only accepts it in a header), each file gets a random URL under a random per-session token, and the socket listens on `127.0.0.1` only. The app warns when a server URL is plain `http://` outside Tailscale. No analytics, no crash reporting.
* **No copies left behind**: on Android and iOS, files picked with the system picker (an imported private key, uploads) are copied to the app cache by `file_picker`; the app deletes those copies as soon as they are read or uploaded. Mobile downloads go through a temporary private file that is deleted once saved. Files you *open* or *share* stay in the app's temporary folder until the next start, so the other application can read them.
* **No cloud backup**: Android Auto Backup and device-to-device transfer are disabled (`allowBackup="false"` + data extraction rules), so connection settings and logs never leave the device. On Linux the app data folder is restricted to the user (`chmod 700`).
* **Secret inputs**: password, passphrase, PIN and pasted-key fields disable keyboard suggestions and keyboard learning. Editable commands refuse inline passwords (`echo … | sudo -S`, `sshpass`, `--password=`): use the secure *sudo password* field instead.
* **CI supply chain**: GitHub Actions are pinned to commit SHAs and the token is read-only (write only for tagged releases). The only repository secrets are the optional Android signing key. The Windows job installs Inno Setup from Chocolatey when the runner lacks it.
* **macOS sandbox** entitlements: network client/server (SSH and FileBrowser, local media proxy), user-selected files and Downloads. **iOS** asks for photo library access (uploads, phone backup) and local network access. **Android** asks for photo access only when phone backup is enabled, and for permission to install an update only when you press *Install*.

## Building

### Locally

```bash
bash scripts/bootstrap.sh          # once (or after `flutter upgrade`)
flutter build apk --release        # build/app/outputs/flutter-apk/app-release.apk
flutter build linux --release      # build/linux/x64/release/bundle/
flutter build windows --release    # build/windows/x64/runner/Release/
flutter build macos --release      # build/macos/Build/Products/Release/*.app
flutter build ios --release        # needs your Apple ID / team in Xcode for signing
```

* **Android signing**: the release APK is signed with the debug key so it installs directly. For a real signature, create a keystore (`keytool -genkey -v -keystore ~/celeaucloud.jks -keyalg RSA -keysize 2048 -validity 10000 -alias celeaucloud`) and follow <https://docs.flutter.dev/deployment/android#sign-the-app>. Never commit the keystore (`.gitignore` already excludes `*.jks`, `*.keystore`, `key.properties`).
* **Linux runtime**: the bundle needs `libmpv` (`sudo apt install libmpv2`, or `libmpv1` on older releases) for media playback and a Secret Service (GNOME Keyring, KWallet) for secure storage.
* **macOS**: CI builds are not notarized. On first launch, right-click the app › *Open*. For distribution, sign with a Developer ID and notarize.
* **iOS**: open `ios/Runner.xcworkspace` in Xcode, choose your team under *Signing & Capabilities*, then run on your device. The CI produces an **unsigned** `.ipa` (no secrets in CI): sign it yourself (Xcode, AltStore, Sideloadly…) before installing.

### GitHub Actions

`.github/workflows/build.yml` runs on pushes to `main`, pull requests, tags and on demand (*Run workflow*). To save runner minutes, pull requests only run the checks, and pushes to `main` the checks and the **Windows** build (installer and ZIP, downloadable from the run page of the push). The 5 platforms are built for tags, and for a manual run with **all_platforms** ticked.

1. **Analyze & test**: `flutter analyze` and `flutter test`.
2. **Builds** in parallel: Android APK (Ubuntu), Linux x64 (Ubuntu), Windows x64, macOS, iOS (unsigned, macOS runner). Each job generates the platform folder with `scripts/bootstrap.sh` and uploads its artifact (`CeleauCloud-android`, `CeleauCloud-linux-x64`, `CeleauCloud-windows-x64`, `CeleauCloud-macos`, `CeleauCloud-ios-unsigned`) to the run page.
3. **Release**: pushing a tag `vX.Y.Z` also builds with that version and publishes a GitHub Release with all artifacts, the Windows installer and `SHA256SUMS.txt`. The text comes from `RELEASE_NOTES_vX.Y.Z.md` when it exists. `v3.0.0` and tags containing a `-` are marked as pre-releases (the iOS artifact never blocks a release).

```bash
git tag v3.0.0 && git push origin v3.0.0
```

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| *Cannot reach the host* | Tailscale disconnected on the phone/computer, wrong address, or the device is off. `tailscale status` on a computer of the tailnet. |
| *Authentication failed* | Public key not in `~/.ssh/authorized_keys` of that user; on OMV the user is not in the `_ssh` group; wrong user name. |
| *HOST KEY CHANGED* | The device was reinstalled or its SSH keys regenerated. If you trust that, *Dashboard › ⋮ of the device › SSH connection › Forget trusted host key*. Otherwise investigate. |
| *sudo: a password is required* | Store the sudo password or add a NOPASSWD rule (see [Root actions and sudo](#root-actions-and-sudo)). |
| *Secure storage error* on Linux | Install and unlock a keyring: `sudo apt install gnome-keyring libsecret-1-0`. |
| Video does not play on Linux | `sudo apt install libmpv2` (or `libmpv1`). |
| The wake request is sent but the NAS stays off | WOL disabled in BIOS or on the NIC (`ethtool <if> | grep Wake-on` must show `g`), wrong MAC in the wake service, or the Pi is not on the same LAN segment. |
| The NAS never turns off by itself | `cat /run/celeau-autoshutdown/status` names what keeps it on; check `systemctl status celeau-autoshutdown.timer`. |
| No USB drive detected | The drive is not seen as USB by `lsblk`, or the NAS uses it (system, SnapRAID, mergerfs, RAID, cloud folder): such disks are never listed. |
| *Cannot reach FileBrowser* | Tailscale disconnected, NAS asleep (*Wake server*), container stopped (`docker ps`), or wrong URL. Check it in a browser of a tailnet device. |
| *FileBrowser rejected the username or password* | Wrong credentials, or the account was changed in FileBrowser. Re-enter them in *Settings › Connections › FileBrowser*. |
| *Permission denied by FileBrowser* | The account lacks the permission (create, rename, delete…) or a rule hides the path. Edit the user in FileBrowser's *User Management*. |
| *TLS error* with a `ts.net` URL | HTTPS certificates are not enabled in the tailnet, or `tailscale serve` is not running (`tailscale serve status`). |
| Grid shows icons instead of thumbnails | FileBrowser does not make previews for that format (videos, HEIC, RAW…), or thumbnails are disabled in its settings. |
| Cron schedule not saved | With *root crontab* on, the Pi needs root (sudo password or NOPASSWD). |

## Project structure

```
lib/
├── main.dart                 # bootstrap: shared prefs, log store, media_kit, ProviderScope
├── app.dart                  # MaterialApp + themes
├── core/                     # constants, theme, formatting, shell quoting, shared widgets
├── data/
│   ├── models/               # NodeConfig, AppSettings, LogEntry, SystemStats, RemoteEntry
│   └── storage/              # SecureStore, HostKeyStore, LogFileStore
├── services/
│   ├── cloud/                # CloudBackend interface, errors, safe resumable uploads
│   ├── filebrowser/          # FileBrowser implementation (JWT), models, thumbnail cache, media proxy
│   ├── family/ health/       # roles, accounts, quotas, NAS health
│   ├── trash/ parity/ backup/  # trash, parity status, phone backup
│   ├── wake/ power/ update/ config/ # wake service, auto shutdown, updates, export
│   ├── ssh/                  # SshService (connections, sudo, streaming), keys, errors, ShellFs
│   ├── stats/                # one-shot stats script + parser
│   ├── cron/                 # crontab model
│   ├── usb/                  # USB drive detection
│   ├── security/             # App Lock (PBKDF2)
│   ├── logging/              # log sanitizer
│   └── node_actions.dart     # power, updates, SnapRAID, crontab I/O
├── providers/                # Riverpod providers (settings, nodes, logs, SSH, cloud, stats, terminals, transfers, lock)
└── features/                 # UI: shell, dashboard, control, cloud, usb, terminal, logs, settings, lock, onboarding
test/                         # parsers, crontab, shell quoting, FileBrowser models, sanitizer, widgets
server/nas/                   # idle auto shutdown installed on the NAS (with its shell tests)
server/pi/                    # wake service, night sync script and their examples (with shell tests)
installer/celeaucloud.iss     # Windows installer (Inno Setup)
scripts/bootstrap.sh|.ps1     # flutter create + launcher icons (+ iOS Info.plist via ios_setup.dart)
.github/workflows/build.yml   # CI: analyze, test, build 5 platforms, release
CHANGELOG.md, RELEASE_NOTES_v3.0.0.md   # release notes
SECURITY.md                   # what the app relies on, how to report a problem
docs/dev/                     # CLAUDE.md (project rules)
docs/screenshots/             # screenshots to add (list in its README)
```

## License

CeleauCloud is **source-available** under the
**[PolyForm Noncommercial License 1.0.0](https://polyformproject.org/licenses/noncommercial/1.0.0)**
— see [LICENSE](LICENSE).

```
Required Notice: Copyright (c) 2026 Antoine Navarro EI
```

* **Allowed:** personal use, study, hobby projects, testing, and use by noncommercial
  organizations (charities, schools, public research, government), including modifying
  and sharing the code for those purposes, as long as the license terms and the
  `Required Notice` line travel with every copy.
* **Not allowed without a written agreement:** any commercial use, distribution,
  resale, or integration into a commercial product or service.

### Commercial licensing & partnerships

For commercial inquiries, licensing options or partnerships, contact
**Antoine Navarro EI — [celeautech.contact@gmail.com](mailto:celeautech.contact@gmail.com)**.

The CeleauTech name and logos are the property of their owner and are not covered by
the PolyForm license.

## Third-party licenses

CeleauCloud's own code is under the PolyForm Noncommercial License; the libraries it
uses keep their own licenses, which only add notice obligations:

| Component | License | Notes |
| --- | --- | --- |
| Flutter SDK, `material_ui`, Dart team packages, `shared_preferences`, `path_provider`, `flutter_secure_storage`, `win32`, `wakelock_plus`… | BSD-3-Clause / BSD-2-Clause | |
| `dartssh2`, `xterm`, `flutter_riverpod`, `file_picker`, `workmanager`, `media_kit*`, `pointycastle`, `pinenacl`, `image`, `uuid`, `xml`… | MIT | |
| `photo_manager` | Apache-2.0 | Reads the photo library for phone backup. |
| `url_launcher` | BSD-3-Clause | Opens the release page and files. |
| `share_plus` | BSD-3-Clause | Shares downloaded files (phones). |
| `desktop_drop` | Apache-2.0 | Drag and drop from the system file manager. |
| Inno Setup (build tool) | Inno Setup License | Builds the Windows installer. |
| `clock`, `fake_async`, `quiver`, `material_color_utilities` | Apache-2.0 | |
| `dbus` (used by `file_picker` on Linux) | MPL-2.0 | File-level copyleft: only changes to its own files would have to be published. Used unmodified. |
| libmpv + FFmpeg downloaded by `media_kit` (Android, macOS, Windows) | LGPL | The "default" builds (`--disable-gpl`, `-Dgpl=false`), dynamically linked. The GPL "encoders" variants are not used. |
| libmpv on Linux | Set by the distribution (usually GPL-2.0+ in Debian/Ubuntu) | Not bundled: the user installs it (`libmpv2`) and the app loads it at runtime. The Linux release archive contains no GPL code. |
| FileBrowser (server) | Apache-2.0 | Not bundled: runs on your NAS; the app only calls its HTTP API. |

No package in `pubspec.yaml` (direct or transitive) and no library bundled in the release
builds is under a strong copyleft license (GPL / AGPL). The full notices of every package
are bundled in the app: **Settings › About › Third-party licenses**.
