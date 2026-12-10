<p align="center">
  <img src="assets/images/logo_wide.png" alt="CeleauTech" height="72">
</p>

<h1 align="center">CeleauCloud</h1>

<p align="center">
  <b>One app to wake, watch, back up and administer a home NAS and its Raspberry Pi, and to use it as a family cloud, over Tailscale.</b>
</p>

<p align="center">
  <a href="LICENSE"><img alt="License: PolyForm Noncommercial 1.0.0" src="https://img.shields.io/badge/license-PolyForm%20Noncommercial%201.0.0-black"></a>
  <img alt="Platforms: Android, Windows, Linux, macOS, iOS" src="https://img.shields.io/badge/platforms-Android%20%7C%20Windows%20%7C%20Linux%20%7C%20macOS%20%7C%20iOS-black">
  <img alt="Server: OpenMediaVault or Debian" src="https://img.shields.io/badge/server-OpenMediaVault%20%7C%20Debian-black">
  <img alt="Network: Tailscale only" src="https://img.shields.io/badge/network-Tailscale%20only-black">
</p>

> **Who is this for?** This project is aimed at **experienced self-hosters and homelab users**: Linux command line, SSH and keys, Docker, networking basics and Tailscale. It is **not for computer beginners**. The guides give every step, but they assume that **you understand what you type** and that **you keep backups** of what matters.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Read this before you expose anything](#read-this-before-you-expose-anything)
- [What has been tested](#what-has-been-tested)
- [How it was built](#how-it-was-built)
- [Server side](#server-side)
- [Install the app](#install-the-app)
- [Verify your download](#verify-your-download)
- [First launch and configuration](#first-launch-and-configuration)
- [Using the app](#using-the-app)
- [Security and privacy](#security-and-privacy)
- [Limitations](#limitations)
- [Troubleshooting](#troubleshooting)
- [Screenshots](#screenshots)
- [License](#license)
- [Third-party licenses](#third-party-licenses)

---

## Overview

### A homelab for one

CeleauCloud is the control panel of **one person's home server**, not a product for hosting other people's data. The setup it is made for is small and deliberate: a NAS that sleeps most of the day (OpenMediaVault or any Debian, SnapRAID parity, an optional mergerfs pool), a Raspberry Pi that stays on and wakes it, FileBrowser to serve the files, and **Tailscale** between all of them and your devices. The app is the single place where you wake, check, sync, back up and administer that machine, and where the family uses the cloud part. It is shaped by that use: nothing is automatic that could lose data, every destructive action is confirmed, and everything that matters (sync, scrub, disks, backups) ends up in one [Alerts](#alerts) list you read once a week.

### Architecture

```mermaid
flowchart LR
  D["Your devices<br/>CeleauCloud app"]
  subgraph TS["Tailscale network: nothing is exposed to the internet"]
    subgraph PI["Raspberry Pi, always on"]
      WS["Wake service<br/>HTTP + token"]
      CRON["Night SnapRAID script<br/>cron"]
    end
    subgraph NAS["NAS: OMV or Debian, may be powered off"]
      FB["FileBrowser<br/>Docker"]
      SSHD["OpenSSH"]
      DISKS["Disks: SnapRAID + mergerfs"]
    end
  end
  D -- "files: FileBrowser REST API" --> FB
  D -- "SSH: administrators only" --> SSHD
  D -- "SSH: administrators only" --> PI
  D -- "wake, Express Sync" --> WS
  WS -- "Wake-on-LAN on the local network" --> NAS
  CRON -- "SSH" --> SSHD
  WS -- "SSH: Express Sync" --> SSHD
  FB --- DISKS
```

* The **Pi** is always on. Its wake service wakes the NAS when the app asks, and cron runs the nightly SnapRAID sync. A NAS that is powered off is not reachable through Tailscale, which is why the Pi sends the Wake-on-LAN packet on the local network.
* The **NAS** powers itself off when idle (see [automatic shutdown](docs/NAS.md#12-automatic-shutdown)).
* **Administration** (dashboard, power, updates, SnapRAID, USB imports, terminals) uses plain OpenSSH (port 22 by default) on both machines.
* **Files** (the *Cloud* tab) use the REST API of a [FileBrowser](https://github.com/filebrowser/filebrowser) container running on the NAS: login (`POST /api/login`, JWT renewed automatically), listing, search, previews (`/api/preview/thumb|big/…`), streaming (`/api/raw/…`), uploads and file operations.
* Every connection detail (addresses, users, keys, passwords, script paths, FileBrowser URL and account) is entered in the app and stored on the device. The repository contains **no** IP address, hostname, user name, password or key.

## Features

| Area | What you get |
| --- | --- |
| **Administration** | Administrators only: *Dashboard* (CPU, load, RAM, temperature, uptime, the storage pool (used, free, size) and each named disk: data, parity, system; health alerts, automatic shutdown, power and updates), *Power*, *Alerts*, *Family & quotas*, *SnapRAID*, *Logs*, *Consoles*, USB imports. |
| **Power** | *Wake server* (through the wake service of the Pi), idle auto shutdown of the NAS, reboot / shutdown of both devices with confirmation. Shutting down the Pi requires typing `SHUTDOWN PI`. |
| **Updates** | `apt update && apt upgrade -y` on either device with live, streaming output. |
| **SnapRAID** | *Express sync* on the NAS with live output, run the Pi's nightly script in the background, `synchro.log` viewer, and a crontab editor (daily / weekly / every N hours / monthly / custom). |
| **Cloud** | Your files through the **FileBrowser** HTTP API: *All files* / *Photos* / *Videos* / *Documents* tabs, live search, list or **grid view with server-generated thumbnails** cached on the device, gallery by date, **quick sort**, photo viewer, **video & audio streaming**, text preview, uploads and downloads with progress and resume, new folder, rename, copy, move, and a **trash** with restore. |
| **Family** | Admin and Standard roles decided by the server, isolated member folders plus a shared *Family* folder, quotas, account management, NAS health alerts, "Protected by parity" indicator. |
| **Phone backup** | New photos and videos sent automatically, never twice, originals untouched. |
| **Wake & updates** | *Wake up server* for every role, update check with verified downloads, Windows installer, encrypted settings export/import. |
| **USB drives** | A window opens when a drive is plugged into the NAS: browse it, copy or drag files into the cloud, eject, or back the cloud up to it. Only real USB drives are ever listed, and the copies run **on the NAS** with live progress. |
| **Alerts** | One dated list of everything that went wrong, kept 90 days. |
| **Terminals** | Two real SSH terminals (xterm): NAS and Pi. Sessions survive tab switches; mobile key bar (Esc, Tab, Ctrl, arrows…). |
| **Activity logs** | Connections, transfers, USB copies, syncs, power actions and errors, with filters (All / Info / Error), search, export to `.log`, retention settings. Secrets are never logged. |
| **Security** | Keys and passwords in the OS keychain/keystore, optional App Lock (PIN or password), SSH host key pinning, no hardcoded data, no telemetry. |
| **Design** | Strict monochrome (`#222222` on `#FAFAFA` and the reverse), light, dark or system theme, a ☰ menu on phones, a fixed column on tablets/desktop (≥ 800 px). |

---

## Read this before you expose anything

> **FileBrowser 2.63.23, which this app talks to, is archived: it receives no more fixes, security ones included.** CeleauCloud is built around that fixed version and works around its limits (no quotas, no recursive size, rules...). **Never expose it to the internet**: no port forward, no public reverse proxy, no tunnel to a public address. Reach it only through Tailscale (ideally bound to the NAS's Tailscale address or to loopback with `tailscale serve`), and keep SSH the same way. See [SECURITY.md](SECURITY.md).

---

## What has been tested

> **Tested on real hardware: Windows and Android. The macOS, Linux and iOS builds are produced and checked by the automated CI pipeline (build and automated test suite), but have not been tested on a real device yet.**

Earlier versions (v1, v2) were developed privately and are not published.

The NAS and Pi side (scripts, `rsync`, `smartctl`, mergerfs, SnapRAID, systemd units) is covered by shell tests with fake commands, which prove the logic, not the behaviour of the real tools.

---

## How it was built

Architecture, hardware, specifications, security decisions and real-hardware testing by **Antoine Navarro**. **The code was written with AI coding assistants (Claude)**, then reviewed and validated on a real NAS and Raspberry Pi.

---

## Server side

> **The app is only a remote control: set up the server first**, in this order.
>
> 1. **[NAS guide](docs/NAS.md)**: OpenMediaVault or Debian, SnapRAID, mergerfs, Tailscale, SSH, FileBrowser, Wake-on-LAN, automatic shutdown.
> 2. **[Raspberry Pi guide](docs/RASPBERRY-PI.md)**: Tailscale, SSH key to the NAS, nightly SnapRAID sync, wake service.
> 3. **The app**: [install it](#install-the-app), then [configure it](#first-launch-and-configuration).

---

## Install the app

Files are published on the [Releases page](https://github.com/Celeautech-Lab/CeleauCloud/releases) (a release marked *Pre-release* is listed there too). To build from source instead, see [docs/BUILDING.md](docs/BUILDING.md).

| Platform | File |
| --- | --- |
| Windows (installer) | `CeleauCloud-windows-x64-setup.exe` |
| Windows (portable) | `CeleauCloud-windows-x64.zip` |
| Android 7.0 or newer | `CeleauCloud-android.apk` |
| Linux x64 | `CeleauCloud-linux-x64.tar.gz` |
| macOS | `CeleauCloud-macos.zip` |
| iOS 13 or newer | `CeleauCloud-ios-unsigned.ipa` |
| Checksums | `SHA256SUMS.txt` |

Only Windows and Android have been [tested on real devices](#what-has-been-tested).

**Tailscale must be installed and signed in to your tailnet on the device that runs the app** (<https://tailscale.com/download>).

None of these binaries carry a certificate that Apple or Microsoft recognises, so your system may warn you. [Verify your download](#verify-your-download) first.

### Windows

1. Run `CeleauCloud-windows-x64-setup.exe`. It installs for the current user only and needs no administrator rights.
2. The binaries are **not code-signed** (this is a non-commercial project with no code-signing certificate), so Microsoft Defender SmartScreen shows **"Windows protected your PC"**: click **More info**, then **Run anyway**.

Portable alternative: extract `CeleauCloud-windows-x64.zip` anywhere and run `celeau_cloud.exe`.

If Windows reports a missing `MSVCP140.dll` or `VCRUNTIME140.dll`, install the [Microsoft Visual C++ Redistributable (x64)](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist).

### Android

1. Download `CeleauCloud-android.apk` and open it. Android asks you to allow installation from the app you opened it with (browser, file manager): allow it for that source.
2. Play Protect may warn about an app it does not know.

The released APK is signed with the project's own key, so a new version installs **over** the old one and keeps your settings, as long as both are signed with that key. An APK you build yourself is signed with a different key: it cannot be installed over the released one without uninstalling it.

> **Android developer verification.** Google is progressively requiring Android developers to register, starting in a few countries and announced as global in 2027. **This app is not registered.** Where the requirement applies to your device, installing or updating it may need Android's *advanced flow* for unverified apps, or ADB from a computer (`adb install CeleauCloud-android.apk`). The rules can change: check Google's page on [developer verification](https://developer.android.com/developer-verification) and its [FAQ](https://developer.android.com/developer-verification/guides/faq).

### Linux

```bash
sudo apt install libmpv2 libsecret-1-0 gnome-keyring   # libmpv1 on older releases
tar -xzf CeleauCloud-linux-x64.tar.gz                  # creates the folder "bundle"
./bundle/celeau_cloud
```

* `libmpv` plays video and audio; it is not bundled.
* A **Secret Service** (GNOME Keyring or KWallet), unlocked, is required: that is where passwords and keys are stored.
* The archive is built on the current Ubuntu runner of GitHub Actions: an older distribution may not run it. If it does not start, `ldd bundle/celeau_cloud bundle/lib/*.so | grep "not found"` names the missing libraries.

### macOS

Not tested on a real Mac. The app is **neither signed nor notarized**, so Gatekeeper blocks the first launch.

1. Unzip `CeleauCloud-macos.zip` and move the application to *Applications*.
2. Open it once: macOS refuses.
3. Open **System Settings › Privacy & Security**, scroll down to *Security* and click **Open Anyway** (offered for about an hour after the attempt), then confirm.

On macOS 14 and earlier, right-click the app › **Open** also works. See [Apple's instructions](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac).

### iOS

Not tested on a real device. The `.ipa` is **unsigned**: it cannot be installed as it is. Sign and install it with a sideloading tool (AltStore, Sideloadly…) and **your own Apple ID**, or build from source with Xcode. With a free Apple ID the signature expires after a few days and the app has to be re-signed.

### Updates

At launch the app asks GitHub for the latest **stable** release of this repository (pre-releases are not offered). If it is newer, it shows what changed, with **Install** or **Later**; nothing is downloaded or installed without confirmation. You can also use **Settings › About › Check for updates**.

* **Android**: downloads the APK and opens the system installer (Android asks once to allow it).
* **Windows**: downloads and starts the installer. With the portable ZIP, download the new ZIP yourself instead if you want to stay portable.
* **iOS, macOS, Linux**: shows how to update by hand, with a link to the release.

Every download is verified against the `SHA256SUMS.txt` published by CI; a file that does not match is deleted. The checksum protects against damaged or truncated downloads, not against someone who controls the GitHub repository.

---

## Verify your download

Download `SHA256SUMS.txt` from the same release.

**Windows** (PowerShell, in the download folder; `True` means the file matches):

```powershell
$file = "CeleauCloud-windows-x64-setup.exe"
$expected = (Select-String -Path SHA256SUMS.txt -SimpleMatch "  $file").Line.Split(" ")[0]
(Get-FileHash $file -Algorithm SHA256).Hash -eq $expected
```

**Linux**:

```bash
sha256sum -c SHA256SUMS.txt --ignore-missing
```

**macOS** (the two sums must be identical):

```bash
shasum -a 256 CeleauCloud-macos.zip
grep CeleauCloud-macos.zip SHA256SUMS.txt
```

**Build provenance** (any system, with the [GitHub CLI](https://cli.github.com/) signed in):

```bash
gh attestation verify CeleauCloud-windows-x64-setup.exe --repo Celeautech-Lab/CeleauCloud
```

A successful verification proves that this exact file was built by the CI of this public repository, from its code. It does not replace a signature that Windows or macOS recognises, and says nothing about the quality of the code.

---

## First launch and configuration

Have ready: the Tailscale address (`100.x.y.z`) or MagicDNS name of the NAS and the Pi, the FileBrowser address and account, the wake service address and token, and your SSH user names. The server must be set up: [NAS](docs/NAS.md), then [Raspberry Pi](docs/RASPBERRY-PI.md).

### 1. Tailscale

Install Tailscale on the device that runs the app and sign in to the same tailnet as the NAS and the Pi. In the app you can use either the `100.x.y.z` address or the MagicDNS name (`my-nas.your-tailnet.ts.net`).

### 2. Sign-in screen

1. **Wake service (optional)**: the address (for example `http://100.x.y.z:8787`) and the token of the [wake service](docs/RASPBERRY-PI.md#7-wake-service) of the Pi. With it, a sleeping server can be woken before signing in. *Skip* if you have none.
2. **FileBrowser server**: *Server URL* (`https://my-nas.your-tailnet.ts.net` or `http://100.x.y.z:8080`), *Username*, *Password*, then *Save*. *Test connection* shows the role and personal folder of the account.

A family member can instead press **Import a settings file** with the *Family profile* you gave them (see [Export and import](#export-and-import-settings)).

A member with a provisional password is then asked to choose their own. The app also offers to **protect this account** with a PIN or password (*Set up* / *No PIN*): recommended for an administrator, because it also encrypts the SSH settings.

### 3. Setup wizard (administrators)

Five steps: *Welcome*, *NAS Server*, *Raspberry Pi*, *SnapRAID sync*, *Ready*. **Save before continuing.** Everything can be skipped (*Skip setup*) and changed later from the Dashboard.

**NAS Server and Raspberry Pi** (SSH, once per device): *Tailscale IP or hostname*, *SSH username*, *SSH port*, then *Private key* or *Password*, *Save* and *Test connection*. Later, the same screen is at **Dashboard › ⋮ of the NAS or Raspberry Pi card › SSH connection**.

Key authentication is recommended:

* **Generate Ed25519** creates a new key pair on the device (secure random, OpenSSH format). The private key goes straight to secure storage; the dialog shows the public key with *Copy* buttons and a one-liner that installs it:
  ```bash
  umask 077; mkdir -p ~/.ssh && touch ~/.ssh/authorized_keys && chmod 700 ~/.ssh && chmod 600 ~/.ssh/authorized_keys && (grep -qxF 'ssh-ed25519 AAAA… celeaucloud-nas' ~/.ssh/authorized_keys || echo 'ssh-ed25519 AAAA… celeaucloud-nas' >> ~/.ssh/authorized_keys)
  ```
* **Install on device**: if the device still accepts passwords, choose *Password* authentication, save, then press *Install on device*: the app appends the public key to `authorized_keys` for you. Switch back to *Private key* afterwards.
* **Paste key / Import file**: use an existing private key (`id_ed25519`, RSA or ECDSA, OpenSSH or PEM format). Encrypted keys are supported: the passphrase is asked once and stored in secure storage.
* **Use Pi / NAS key**: reuse the key of the other device.

To create a dedicated key on a computer instead:

```bash
ssh-keygen -t ed25519 -C celeaucloud -f ~/.ssh/celeaucloud
ssh-copy-id -i ~/.ssh/celeaucloud.pub nas-user@100.x.y.z     # once per device
# then import ~/.ssh/celeaucloud (the private file, not .pub) in the app
```

**Host keys:** the first successful connection records the server's host key fingerprint (`SHA256:…`, same format as `ssh-keygen -lf`). Later connections are refused if it changes, with an explicit warning. After a reinstall, use *Forget trusted host key*.

**SnapRAID sync** (paths on the Pi): *SnapRAID sync script* (for example `/usr/local/bin/synchro_nuit.sh`) and *Sync log file (synchro.log)* (the `LOG_FILE` of [`synchro.conf`](docs/RASPBERRY-PI.md#every-key-of-synchroconf)). Enable *Run the Pi script as root* only if the script needs it, and *Schedule lives in the root crontab* if the job is in `sudo crontab -e`. Later: **Dashboard › ⋮ of the Raspberry Pi card › Sync script**.

### 4. After the wizard

| Where | What to set |
| --- | --- |
| **Settings › Server storage › Cloud folder on the NAS** | The folder FileBrowser serves (the left side of `:/srv` in its Docker configuration). Press *Detect*, then *Check and save*. Needed for USB drives and USB backup. |
| **SnapRAID › Configuration file** | *Check* shows which SnapRAID configuration the app uses; *Change* if it picked none or the wrong one. |
| **SnapRAID › Nightly sync schedule** | The cron job of the Pi, if you did not add it by hand. |
| **Dashboard › ⋮ of the NAS card › Commands & folders** | The express sync and update commands, running them as root, the USB pop-up. |
| **Dashboard**, *Auto shutdown* card | Delay and test mode, once [installed on the NAS](docs/NAS.md#12-automatic-shutdown). |
| **Family & quotas › New member** | One account per person. |

### Root actions and sudo

Reboot, shutdown, updates, SnapRAID and (optionally) Pi scripts and USB transfers run as root. For each device, choose **one** of:

* **Log in as root** (not recommended).
* **Store the sudo password** in the app (*Dashboard › ⋮ of the device › SSH connection › Set sudo password*). It is kept in secure storage and passed to `sudo -S` through the SSH channel's stdin, never on a command line and never logged.
* **Passwordless sudo** for the SSH user. The app wraps every root command in `sh -c '…'`, so the rule must allow it, for example `/etc/sudoers.d/celeaucloud` (edit with `sudo visudo -f /etc/sudoers.d/celeaucloud`):
  ```
  nas-user ALL=(ALL) NOPASSWD: ALL
  ```
  This grants full root to whoever holds the SSH key: protect the app with the App Lock.

Without any of these, root actions fail fast with `sudo: a password is required` instead of hanging. The Pi scripts have their own needs on the NAS: see [SSH user and sudo](docs/NAS.md#8-ssh-user-key-and-sudo).

---

## Using the app

### Navigation and settings

* **Navigation**: a vertical menu, fixed on the left from 800 px; on phones the ☰ button opens it as a panel (closes on an outside tap or a swipe). Administrators: *Cloud*, *Dashboard*, *Power*, *Alerts*, *Family & quotas*, *SnapRAID*, *Logs*, *Consoles*, then *Settings* at the bottom. Members: *Cloud*, *Wake*, *Settings*.
* **Dashboard**: NAS health, automatic shutdown and both devices (CPU, memory, temperature, storage). Pull down or press ⟳ to refresh; choose the auto-refresh period in the app bar. The ⋮ menu of each card holds shutdown, reboot, system update, the SSH connection and the commands of that device (and, on the Pi, the sync script). Updates open a live console with elapsed time, exit code, *Stop* and *Copy*; leaving it does not stop the command.
* **Logs**: *App logs* (filter, search, export `.log`, clear) and *Activity logs* (what is recorded, and for how long).
* **Settings** (everyone): theme, password, wake service, FileBrowser connection, Cloud start folder and layout, preview cache, App Lock, export and import, reset. The settings that only concern an administrator are on the page they belong to (Dashboard menus, *Power*, *Family & quotas*, *SnapRAID*, *Logs*).

### Family mode

The role is decided by the server, from the FileBrowser permissions of the account:

| Role | FileBrowser account | What the app shows |
|---|---|---|
| **Admin** | Administrator | Everything a member has, plus the administration entries of the menu |
| **Standard** | Any other account | *Cloud*, *Wake* and *Settings*: no administration page, SSH, alerts or account management |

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

### Cloud

*All files* browses folders (breadcrumbs, ↑, pull to refresh); *Photos*, *Videos* and *Documents* list matching files of the current folder and its sub-folders (*Everywhere* widens the search to the whole account); the search field filters by name, results appear as the server finds them. The icon bar above the search field holds, most used first: *Upload* (files, photos & videos from the gallery on mobile, a whole folder on desktop), *New folder*, *Share*, *Select*, *Sort* (name, date, size or type), grid (thumbnails) or list, *Refresh*, *Express Sync* and *Transfers*; each shows its name on hover or long press. ⋮ holds the trash, *My shared links*, gallery by date, start folder, hidden files, quick sort, storage usage and phone backup, plus the icons that do not fit on a narrow screen.

* **Open**: photos (swipe, pinch or double-tap to zoom, ← → on desktop), videos, music and text open in the app. Everything else (PDF, office documents…) is copied to a temporary file and opened with the application of the system. Programs and scripts are never opened this way: download them.
* **Download**: desktop asks where to save (can be turned off in Settings); phones save to *Downloads* (Android 10+) or through *Save as*, and can send the file to another app (*Send file*). A folder, or several items, arrive as one ZIP built by FileBrowser.
* **Select**: long press on phones; Ctrl+click, Shift+click and Ctrl+A on desktop. Then download, send (phones), copy, move or delete (to the trash).
* **Menus and keys**: ⋮ on every item, right-click on desktop; Delete, F2 (rename), Enter (open), Backspace (parent folder), Escape.
* **Drag and drop** (desktop): from the system file manager into the app to upload into the folder shown; inside the app, onto a folder (or the ↑ button) to move.
* Running transfers show at the bottom with progress and *Cancel*; *Transfers* (⇅) lists them all.

### Shared links

*Share* (toolbar: the selected item, else the folder shown) or *Share by link* (menu of a file or folder) makes a FileBrowser public link, for 7 days, 1 day, 30 days, 1 hour or **permanently**, with an optional password. **A link only works for someone with access to your Tailscale network** (the app says so wherever a link is shown). Whoever has the link of a folder sees everything in it, including what is added later. The whole Cloud and whole personal folders cannot be shared (the trash is in them).

*Cloud › ⋮ › My shared links* lists the active links, to copy or revoke them. A member only sees and revokes their own. An administrator also sees the others' and can revoke them, without the names of what is in private folders and without copying them.

A FileBrowser link follows a **path**, not a file, and FileBrowser keeps it after a rename: CeleauCloud therefore removes the links to what you rename, move or delete in the app (below it too), as far as your account may. A change made elsewhere (web page, network share, another member in *Family*) leaves the link: an item given the old name would be shared. *My shared links* points out your links with nothing behind them.

Members need the *share* permission: accounts created or isolated by this version have it. For existing ones: *Family & quotas › ⋮ › Allow shared links*. An account without it sees no *Share*, no *Share by link* and no *My shared links* (the app reads the rights at sign-in and each time it comes back to the front). The server also stops serving the links that account had made, and refuses to let it list or revoke them: they work again if the right is given back, and an administrator can revoke them meanwhile.

### Gallery, trash and parity

* **Gallery**: server-generated thumbnails, loaded as they appear and cached on the device; *Gallery by date* shows the photos and videos of a folder and its sub-folders. Videos stream directly.
* **Quick sort**: swipe right to keep, left to move to the trash, *Undo* to go back. On desktop: arrow keys and Backspace.
* **Trash**: every deletion in the app goes to `.trash` in your own folder (also for items deleted from *Family*). Restore never overwrites. Only deleting from the trash is permanent. Items older than 30 days are removed when the app opens. Deleting from the FileBrowser web page does not use this trash.
* **Protected by parity**: a file whose modification date is older than the start of the last successful SnapRAID sync is marked protected, otherwise *Not protected yet (waiting for the next sync)*. Standard users need no SSH: the **administrator app** writes the date into `.celeau/member.json` of every member, after a successful *Express sync* and, when it opens, from the last `sync OK` run of the Pi's `synchro.log` (lines `=== YYYY-MM-DD HH:MM:SS start ===`). So the date moves only when an administrator opens the app. Without a date nothing is claimed protected; files of the last day show as waiting for the sync. Limits: the app judges by date, so a file copied to the server with an older date (or moved since the sync) may show as protected before the next sync has seen it.

### File versions

Replacing a file from the app keeps its old content: in the Cloud, the menu of a file has **Replace with a new version…** (pick the new file) and **Versions** (date, size and the device that replaced it; *Open* gives a temporary copy to preview or save, *Restore* puts it back and keeps the current content as a version too).

* **Where.** In your own folder: `<your folder>/.versions/<path of the file>/<date>_<name>`, with a small `.json` description next to it. The folder is hidden; it is never shown to anyone else, **the administrator included** (like the trash), is never shared by link and is left out of the USB backup unless you ask for the trash and versions to be included.
* **How long.** Up to **5 versions** per file and **30 days** (Settings › Cloud: *Versions kept per file*, *Keep versions for*). The limits are applied at every replacement and, with the trash purge, when the app opens.
* **Quota.** Versions count toward your quota, like the trash.
* **Limit.** Only a replacement **made from the app** is kept. A file changed by another program (a sync client, WebDAV, the FileBrowser web page...) has no history. The shared `Family` folder has none either: only the files of your own folder do.
* **Safe.** The new content is fully uploaded before it takes the old one's place; if that fails the old content is put back, and no old version is deleted before the limits say so.

### Phone backup

Off by default; each user turns it on from **Cloud › menu › Phone backup**, for their own account on that phone. New photos and videos (optionally the whole library) go to `Phone backup/<year>/<month>/` in your folder.

* **Never sent twice**: each file is identified by its SHA-256, recorded on the server in `.celeau/backup-index.json`, so renaming it or changing phone does not duplicate it. A file you delete from the server is not sent again.
* **Safe**: uploads resume after an interruption, the size is checked on the server, your quota applies, and **the app never deletes or modifies anything on the phone**. You may delete originals yourself after 24 hours, once the parity sync has passed.
* **Android**: also runs in the background about every hour (WorkManager) when a network is available; battery savers may delay it.
* **iOS limitation**: the app is distributed unsigned, so backup happens only when the app is opened and while it is used.
* **Desktop**: not available; use *Upload a folder*.

### Wake, power and automatic shutdown

**Power** (administrators) or **Wake** (members) opens a small panel with the state of the NAS and *Wake NAS*, through the [wake service](docs/RASPBERRY-PI.md#7-wake-service). Administrators also get *Shut down NAS* and the automatic shutdown (on or off, delay).

*Wake server* sends `POST /wake` (a `429` means a request is already on its way), then polls `/status` every 5 s for up to 5 minutes; you can stop waiting at any time. When FileBrowser does not answer, the app asks `/status`, says whether the server is off, offers **Wake up server** and also waits for FileBrowser. If the server goes off during a transfer, wake it and press **Resume** (uploads continue where they stopped) or **Retry** (downloads start again). Resuming works while the app stays open; if FileBrowser restarted, a large upload starts over and the unfinished temporary file is replaced.

**Automatic shutdown.** Members can wake the NAS but cannot turn it off: the NAS [turns itself off](docs/NAS.md#12-automatic-shutdown) once idle. Administrators see the state on the Dashboard and in *Power* (*Auto shutdown in 12 min*, *Waiting: <name> is uploading*, *Disabled*, *Test mode (dry run)*), and change the delay and the test mode there: the app reads `/etc/celeau/autoshutdown.conf` and `/run/celeau-autoshutdown/status` over SSH, and rewrites only `ENABLED`, `IDLE_MINUTES` and `DRY_RUN` as root, leaving every other line alone. Members see *The server turns off automatically after N minutes of inactivity*: the administrator app writes that number into their folder each time it reads the state.

**Transfers signalled.** While an app sends or receives files (upload, download, automatic phone backup, USB import) it keeps, in the home folder of its account, a small file `.celeau/activity.json` and rewrites it every 30 seconds: the account, a device type (`phone` or `computer`), the kind of transfer, how many files and bytes are left, and the date. **Never a file name**: it says who is transferring, not what. The file is removed when the transfers end. `.celeau/` is excluded from quotas.

**Shutting down by hand.** Before the administrator app shuts the NAS down or reboots it (Power panel, ⋮ menu of the NAS card, any other entry), it reads the signals of every account (the administrator can read them through FileBrowser) and measures the network rate of the NAS. If someone transfers, it says so (*<name> (phone) is still uploading 37 files (1.2 GB left).*) and offers **Cancel**, **Shut down when transfers finish** and **Shut down anyway** (with one more confirmation). Waiting shows a banner with a countdown: the NAS goes off once nothing has transferred for 2 minutes; the banner can be cancelled. If the app is closed while waiting, nothing happens from the app: the auto shutdown, which respects the same signals, takes over when it is on (the dialog warns when it is off). With no signal but heavy traffic (1 MB/s or more) it says *Heavy network activity (12 MB/s) from an unknown source (web interface?)*: a transfer from the FileBrowser web page is not signalled.

**What keeps it on.** The app stops its periodic requests when nobody uses it: in the background, or after 2 minutes without a click or a key. It then closes the consoles that sit idle at a prompt (a console that runs a program is left alone: closing it would stop the program) and every SSH connection nothing is using. An administrator app in front, used, on the Dashboard with auto refresh, or a console in use, does keep the NAS on.

### SnapRAID page

Administrators only. It shows, from the night journal of the Pi and from `snapraid status`:

* **Last successful sync** and **last failed sync** (date and code, with *a later sync succeeded* when it healed), **last night scrub**. A *health alert* is raised when the last successful sync is older than **48 hours** (adjustable: *Change the limits*) and when nothing has been scrubbed for **30 days** (adjustable). The scrub age is the last `scrub OK` of the journal, or *Scrub now*, or, failing both, the age of the least recently checked block reported by SnapRAID.
* **Never scrubbed**: the part of the array that no scrub has checked, and the age of the oldest block (its last scrub *or sync*: a sync renews the blocks it writes, so this is the age of the least checked block, not the date of the last scrub).
* **Scrub now**: `snapraid -c <config> scrub -p 5 -o 10` over SSH (5 % of the array, blocks at least 10 days old), live output, stoppable. The regular scrub belongs to the Pi's night script (`scrub OK` / `scrub FAILED (<code>)` in the journal).
* **Express sync** (*Start sync*): `snapraid sync` on the NAS with live output.
* **Force sync…**: `snapraid -c <config> --force-empty sync` over SSH. SnapRAID refuses to sync when *all* the files of a data disk have vanished, which is what a **disk that is not mounted** looks like; forcing it makes the parity forget those files. The app therefore shows SnapRAID's warning, the mount state of every data disk (`findmnt`), and asks you to type `FORCE`. It is never automatic, never offered to members, and written to the activity log. When an Express Sync fails with that message, the button is offered right in the error.
* **Pi script and log**: run the night script in the background, read `synchro.log` (last 200/500/2000 lines or whole file; its [format](docs/RASPBERRY-PI.md#format-of-synchrolog)), edit the cron schedule (enable/disable, edit, add, remove).

**Express Sync for everyone** (the ⚡ button of the Cloud) asks the Pi for a SnapRAID sync with `POST /sync`: no SSH from the app. While it runs the button shows progress and the app reads `/sync/status` every 10 s. Without a wake service the button is disabled; a service without these two requests is reported as such, and `501 sync_not_configured` is explained as "Express Sync is not set up on the Raspberry Pi" (set [`SYNC_CMD`](docs/RASPBERRY-PI.md#express-sync-needs-a-real-user)). When a sync fails, the administrator sees the exit code and the last lines SnapRAID printed (`detail`) in a block that can be copied, and a *Force sync…* button when SnapRAID asked for `--force-empty`. Members only see that it failed: SnapRAID's output can name files, and members must not see each other's.

### Alerts

Administrators only: the **Alerts** destination of the menu (a badge on it and on ☰ counts the unread ones). **No notification is ever sent**: nothing wakes your phone, so look at this page once a week.

* **What is listed**, newest first with date, origin and severity: night sync and scrub failures from `synchro.log` (also the nights when the app was closed: they are found at the next opening), a NAS that did not answer after being woken, a sync that is late (48 h, adjustable) or a scrub that is, Express Sync and Force sync failures, a wake that got no answer, an auto shutdown that could not publish its delay, SMART verdicts and worrying attributes, a disk that could not be read, a disk or the pool above 90 %, a stale USB backup (30 days, adjustable), a missing SnapRAID configuration and a cloud folder that is not the one FileBrowser serves.
* **Read and unread.** Tap an alert to mark it read (or unread); *Mark all as read* in the bar. A problem that is **still there** comes back unread the day after you read it, so one click cannot hide it for good; one that went away and returns is a new alert.
* **History.** Kept 90 days on the device. *Copy* (per alert, or *Copy all*) puts plain text in the clipboard.
* **From the night script.** Disk space and SMART warnings come from the [night script of the Pi](docs/RASPBERRY-PI.md#format-of-synchrolog), if you list disks and mount points in its configuration. After an update of the app, [copy the new script to the Pi](docs/RASPBERRY-PI.md#updating-the-scripts).

### USB drives

For administrators; everything runs on the NAS over SSH, the data never goes through your device.

* **What is listed.** Only disks that `lsblk` reports as USB (`TRAN=usb`). A disk is left out entirely when one of its volumes holds the system or swap, belongs to RAID, LVM, ZFS or an encrypted volume, is named in a SnapRAID configuration (`/etc/snapraid.conf`, `/etc/snapraid/*.conf` or the one chosen on the SnapRAID page: data, parity or content, mounted or not), is a mergerfs branch, or holds the cloud folder. If the SnapRAID configuration cannot be read, nothing is listed.
* **First use.** Set the *Cloud folder on the NAS* (the left side of `:/srv` in the FileBrowser Docker configuration); *Detect* finds it. It is checked against what FileBrowser shows before every copy. Administrators find it in **Settings › Server storage**, with *Backup to a USB drive*; both are also in *Dashboard › ⋮ of the NAS card › Commands & folders*, with the pop-up and root options.
* **With a mergerfs pool** (for example `/srv/mergerfs/pool/cloud`) the folder must be the one **on the pool**: copies go through the pool, never straight onto one of its disks, and the app refuses a cloud folder that lies on a branch of the pool. If the saved folder is no longer the one the FileBrowser container serves (container recreated, pool moved), the app says so in *NAS health*, in the settings and at the top of the USB window, with a button that switches to the right folder after checking it. The disks of the array (every branch of the pool, every data and parity disk of SnapRAID) are never offered as USB drives, even when they hang on USB.
* **Mounting.** The app mounts the drive under `/media/celeau-usb/` (as root, `nosuid,nodev,noexec`): FAT32, exFAT, NTFS, ext2/3/4. OpenMediaVault is not involved. A drive already mounted anywhere is reused, never mounted a second time; when detection starts, the app removes its own duplicate mounts, those of drives unplugged without being ejected, and the empty folders. *Eject* writes pending data and unmounts what the app mounted; if the NAS itself mounted the drive, the app says so and leaves it (unmount it in OpenMediaVault before unplugging).
* **Pop-up.** While you are using the app, it looks every 15 seconds for a new drive. It stops after 2 minutes without input, so that an app left open does not keep the NAS awake.
* **Importing.** *Upload › Import from a USB drive plugged into the server* (administrators), into the cloud folder shown; the destination can be changed in the explorer. Select several files and folders, or drag them (mouse) onto a folder. Copy only: the drive is never changed, and nothing goes from the cloud to a drive.
* **Before copying** the app checks the cloud folder, the quota of the member or Family folder receiving the files (total size of the selection) and the free space of the NAS. One copy at a time.
* **While copying** each item is written under a hidden temporary name, then renamed: an unfinished file never appears as a real one. *Stop* ends the copy on the NAS and removes the unfinished item. Nothing is ever overwritten (`name (1)`). Symbolic links and special files are not copied.
* **Owner and rights.** Copies get the owner, group and group / other rights of the destination folder, so that FileBrowser can read, change and delete them. This is checked, and a copy for which it fails is removed: turn on *USB transfers as root* then.
* **Members' folders** can receive files; their content is not shown.

#### Backup to a USB drive

For administrators: **Settings › Server storage › Backup to a USB drive** (also in *Dashboard › ⋮ of the NAS card › Commands & folders*). `rsync` runs on the NAS ([install it](docs/NAS.md#9-packages)), from the cloud folder to a drive plugged into the NAS; nothing goes through your device. The drive is chosen, mounted and ejected exactly like for an import (real USB drives only, never an array disk, never mounted twice).

* **Where.** Only into the `CeleauCloud-backup/` folder of the drive, which the app creates. Nothing else on the drive is ever written, and the drive cannot be the one holding the cloud.
* **Incremental.** A second backup copies what is new or changed (size and time). **Nothing is deleted from the drive** unless you turn on *Mirror deletions*, which asks you to type `MIRROR`, removes only inside `CeleauCloud-backup/`, only after copying, and skips a source folder that is empty (what a disk that is not mounted looks like).
* **What.** Choose the folders; each member folder is copied as it is and is a line of its own. `.trash/` and `.versions/` are left out unless you turn on *Include the trash and versions*; the app's own folders (`.celeau*`, so the quota book too) are never copied.
* **Safe.** The free space of the drive is checked before copying; *Stop* ends it and removes the temporary files; the report shows totals per folder and **never a file name** (rsync errors are reduced to their cause, e.g. *Permission denied (13)*).
* **FAT32.** A FAT32 (`vfat`) drive holds no file of 4 GiB or more. The app checks before copying, says how many files are concerned (never which), and lets you cancel or copy the rest; the backup is then reported *incomplete* and the date of the last backup does not move. Format the drive in exFAT, NTFS or ext4 to back everything up.
* **Not in the backup.** Only files are copied. The **FileBrowser accounts** and the **shared links** are not (they are in FileBrowser's own database), and neither are the **quotas and member settings** (the `.celeau*` files, left out on purpose).
* **After losing the NAS.** 1. Create the accounts again, with the **same names**, and set their quotas. 2. Copy their folders and the shared ones back with the command below. 3. Give the files back to FileBrowser's user. Shared links have to be made again.
* **Alert.** The date of the last *complete* backup is remembered; after 30 days (adjustable, or never) the Alerts show it. Nothing is said before the first backup.
* **Restore.** Plug the drive into the NAS, mount it, and copy back the folder you need into the cloud folder, for example `sudo rsync -rt /media/<drive>/CeleauCloud-backup/users/<member>/ <cloud folder>/users/<member>/`, then give it back to FileBrowser's user (`sudo chown -R <uid>:<gid> …`). Without a drive format that keeps owners (FAT, exFAT, NTFS), ownership is not in the backup. rsync replaces every file that differs with the copy of the drive, **even a newer one**: over a folder that has been used since the backup, add `--update` to keep the newer files.

### Consoles

One tab per device; text size, copy selection, paste, clear, interrupt, disconnect, reconnect. Keys go to the tab on screen. They behave like Windows Terminal:

* **right click** pastes, or copies when text is selected (the selection is then dropped);
* **Ctrl+C** copies when text is selected, otherwise it is the interrupt sent to the shell. After a copy the selection is gone, so the next Ctrl+C interrupts; the *Interrupt* button of the toolbar always reaches the shell;
* **Ctrl+Shift+C** always copies (it never reaches the shell), **Ctrl+V** and **Ctrl+Shift+V** always paste; every other Ctrl combination goes to the shell (Ctrl+A is the shell's);
* select with the mouse; **double click** takes a word, **triple click** a whole line (even one that wraps over several rows);
* phones: **long press** selects a word, and *Copy* and *Paste* appear on the console (a long press on an empty spot then *Paste* pastes there);
* macOS and iOS keep Cmd+C and Cmd+V, and Ctrl+C is only the interrupt.

When a program asks for the mouse (vim, tmux, htop with mouse support) the clicks go to it, not to the selection. On desktop, composed input methods (CJK) are not supported.

### Export and import settings

**Settings › Export & import** writes a `.celeau` file encrypted with a passphrase of at least 10 characters (AES-256-GCM, key derived with PBKDF2-HMAC-SHA256, 600,000 iterations). A lost passphrase cannot be recovered.

| Export | Contains |
|---|---|
| **Admin (full)** (administrators) | Every setting, SSH connections, keys and passwords, trusted host keys, FileBrowser account and password, wake service. Whoever opens it controls your servers. |
| **Family profile** | Only the FileBrowser address, the member's user name, the wake service address and token, and display preferences. Never SSH data nor administrator credentials. |

Importing (also from the sign-in screen) shows a summary before anything changes. The App Lock is not exported. Note that the wake token in a family profile lets its holder wake the server.

---

## Security and privacy

* **Tailscale only.** SSH, FileBrowser and the wake service are meant to be reachable only inside your tailnet. The app warns when a server URL is plain `http://` outside Tailscale.
* **Secrets stay on the device**, in the system keychain / keystore. They are never written to the logs.
* **No telemetry**, no analytics, no server of our own. At launch the app asks GitHub for the latest release.
* **Standard members are separated by the server.** One member cannot list, open, move or delete the files of another.
* **The server administrator can technically access every file** (FileBrowser administrator account, SSH, physical access to the disks). The app does not show an administrator the folders of other members, only the space each one uses, but this is a courtesy of the app, **not a technical barrier**. Tell your family members.
* Everything in `/Family/` is visible to all members.

The detailed security model, what it does **not** protect against and how to report a vulnerability are in [SECURITY.md](SECURITY.md).

---

## Limitations

* **FileBrowser 2.63.23 is archived** and receives no security fixes: keep it reachable only inside your tailnet.
* Only Windows and Android have been [tested on real hardware](#what-has-been-tested).
* Quotas and the trash apply to CeleauCloud, not to the FileBrowser web page.
* Alerts send no notification.
* A FAT32 drive cannot hold files over 4 GiB.
* A file replaced by another program than the app has no version history.
* iOS: phone backup runs only while the app is open; updates are installed by hand.
* The parity indicator is updated when an administrator uses the app.
* The [release notes](RELEASE_NOTES_v3.0.0.md) say what has been tried on the real NAS and Pi.

---

## Troubleshooting

Server-side problems are in the [NAS guide](docs/NAS.md#14-troubleshooting) and the [Raspberry Pi guide](docs/RASPBERRY-PI.md#9-troubleshooting).

| Symptom | Fix |
| --- | --- |
| *Cannot reach the host* | Tailscale disconnected on the phone/computer, wrong address, or the device is off. `tailscale status` on a computer of the tailnet. |
| *Authentication failed* | Public key not in `~/.ssh/authorized_keys` of that user; on OMV the user is not in the `_ssh` group; wrong user name. |
| *HOST KEY CHANGED* | The device was reinstalled or its SSH keys regenerated. If you trust that, *Dashboard › ⋮ of the device › SSH connection › Forget trusted host key*. Otherwise investigate. |
| *sudo: a password is required* | Store the sudo password or add a NOPASSWD rule (see [Root actions and sudo](#root-actions-and-sudo)). |
| *Secure storage error* on Linux | Install and unlock a keyring: `sudo apt install gnome-keyring libsecret-1-0`. |
| Video does not play on Linux | `sudo apt install libmpv2` (or `libmpv1`). |
| *Cannot reach FileBrowser* | Tailscale disconnected, NAS asleep (*Wake server*), container stopped (`docker ps`), or wrong URL. Check it in a browser of a tailnet device. |
| *FileBrowser rejected the username or password* | Wrong credentials, or the account was changed in FileBrowser. Re-enter them in *Settings › Connections › FileBrowser*. |
| *Permission denied by FileBrowser* | The account lacks the permission (create, rename, delete…) or a rule hides the path. Edit the user in FileBrowser's *User Management*. |
| Grid shows icons instead of thumbnails | FileBrowser does not make previews for that format (videos, HEIC, RAW…), or thumbnails are disabled in its settings. |
| Cron schedule not saved | With *root crontab* on, the Pi needs root (sudo password or NOPASSWD). |

---

## Screenshots

Coming soon. They will be taken with made-up data only (the list is in [`docs/screenshots/`](docs/screenshots/README.md)).

---

## License

CeleauCloud is **source-available** under the **[PolyForm Noncommercial License 1.0.0](https://polyformproject.org/licenses/noncommercial/1.0.0)** (see [LICENSE](LICENSE)). It is not an open-source license in the OSI sense: commercial use is reserved.

```
Required Notice: Copyright (c) 2026 Antoine Navarro EI
```

**You can**:

- use it for yourself and your family: personal use, study, hobby projects and testing;
- use it in a noncommercial organization (charity, school, public research, government);
- modify the code and share it for those purposes, as long as the license terms and the `Required Notice` line travel with every copy.

**You cannot, without written agreement**:

- make any commercial use of it;
- distribute or resell it commercially;
- integrate it into a commercial product or service.

The license text in [LICENSE](LICENSE) prevails over this summary. The CeleauTech name and logos are the property of their owner and are not covered by the PolyForm license.

**Commercial licensing or partnerships**: Antoine Navarro EI (CeleauTech), [celeautech.contact@gmail.com](mailto:celeautech.contact@gmail.com)

## Third-party licenses

CeleauCloud's own code is under the PolyForm Noncommercial License; the libraries it uses keep their own licenses, which only add notice obligations:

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

No package in `pubspec.yaml` (direct or transitive) and no library bundled in the release builds is under a strong copyleft license (GPL / AGPL). The full notices of every package are bundled in the app: **Settings › About › Third-party licenses**.

---

<p align="center">
  Designed and built by <b>CeleauTech</b>
</p>
