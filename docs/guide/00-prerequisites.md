# 0. Prerequisites

> * **You will need:** 15 minutes of reading.
> * **Result:** you know what to buy or reuse, what to create, and what you are building.
> * **Time:** 15 minutes.

## 0.1 Skills expected

CeleauCloud is made for **experienced self-hosters and homelab users**, not for computer beginners. You should be at ease with:

* the Linux command line,
* SSH and keys,
* Docker,
* networking basics and Tailscale.

You must also **keep a backup of what matters somewhere else**: parity is not a backup.

✅ Check: you can read the commands of [step 1](01-nas.md) and say what each one does.

## 0.2 Hardware

| What | Why | Notes |
| --- | --- | --- |
| A PC that becomes the **NAS** | It holds the files and sleeps most of the day. | It must support **Wake-on-LAN** (a setting of the BIOS/UEFI) and be plugged in with **wired Ethernet**. |
| Its **disks** | A system drive, plus the data. | **At least 2 data disks + 1 parity disk** recommended. The parity disk must be at least as large as the largest data disk. |
| A **Raspberry Pi**, always on | It wakes the NAS and runs the nightly sync. | Able to run Raspberry Pi OS Lite, plugged into your router on the **same local network** as the NAS (wired preferably). |
| Your **router** (internet box) | Links the NAS and the Pi. | Nothing has to be opened or forwarded on it. |
| A **PC or a phone** | Runs the app. | Windows and Android are tested on real hardware; Linux, macOS and iOS are not yet. |
| Optional: a **USB drive or stick** | Backups of the cloud, imports. | exFAT, NTFS or ext4. A FAT32 drive cannot hold files of 4 GiB or more. |

✅ Check: the BIOS/UEFI of the NAS offers a Wake-on-LAN setting, and your router has a free port for the NAS and one for the Pi.

## 0.3 Accounts

* A **[Tailscale](https://tailscale.com)** account (a free personal plan exists). It makes a private network (a *tailnet*) between your devices, so that nothing is exposed to the internet.
* Optional: the [GitHub CLI](https://cli.github.com/) signed in, to verify where your download was built ([step 3](03-install-the-app.md#32-verify-your-download)).

✅ Check: you can sign in to the Tailscale admin console.

## 0.4 How it fits together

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
* The **NAS** powers itself off when idle ([automatic shutdown](01-nas.md#112-automatic-shutdown)).
* **Administration** (dashboard, power, updates, SnapRAID, USB imports, terminals) uses plain OpenSSH (port 22 by default) on both machines.
* **Files** (the *Cloud* tab) use the REST API of a [FileBrowser](https://github.com/filebrowser/filebrowser) container running on the NAS: login (`POST /api/login`, JWT renewed automatically), listing, search, previews (`/api/preview/thumb|big/…`), streaming (`/api/raw/…`), uploads and file operations.
* Every connection detail (addresses, users, keys, passwords, script paths, FileBrowser URL and account) is entered in the app and stored on the device. The repository contains **no** IP address, hostname, user name, password or key.

The setup is **one person's home server**, not a product for hosting other people's data. It is shaped by that use: nothing is automatic that could lose data, every destructive action is confirmed, and everything that matters (sync, scrub, disks, backups) ends up in one [Alerts](06-everyday-use.md#69-alerts) list you read once a week.

## 0.5 What you will have at the end

| Area | What you get |
| --- | --- |
| **Administration** | Administrators only: *Dashboard* (CPU, load, RAM, temperature, uptime, the storage pool (used, free, size) and each named disk: data, parity, system; health alerts, automatic shutdown, power and updates), *Power*, *Alerts*, *Family & quotas*, *SnapRAID*, *Logs*, *Consoles*, USB imports. |
| **Power** | *Wake server* (through the wake service of the Pi), idle auto shutdown of the NAS, reboot / shutdown of both devices with confirmation. Shutting down the Pi requires typing `SHUTDOWN PI`. |
| **Updates** | `apt update && apt upgrade -y` on either device with live, streaming output. |
| **SnapRAID** | *Express sync* on the NAS with live output, run the Pi's nightly script in the background, `night_sync.log` viewer, and a crontab editor (daily / weekly / every N hours / monthly / custom). |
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

## 0.6 Before you expose anything

> **FileBrowser 2.63.23, which this app talks to, is archived: it receives no more fixes, security ones included.** CeleauCloud is built around that fixed version and works around its limits (no quotas, no recursive size, rules...). **Never expose it to the internet**: no port forward, no public reverse proxy, no tunnel to a public address. Reach it only through Tailscale (ideally bound to the NAS's Tailscale address or to loopback with `tailscale serve`), and keep SSH the same way. See [SECURITY.md](../../SECURITY.md).

## 0.7 Security and privacy

* **Tailscale only.** SSH, FileBrowser and the wake service are meant to be reachable only inside your tailnet. The app warns when a server URL is plain `http://` outside Tailscale.
* **Secrets stay on the device**, in the system keychain / keystore. They are never written to the logs.
* **No telemetry**, no analytics, no server of our own. At launch the app asks GitHub for the latest release.
* **Standard members are separated by the server.** One member cannot list, open, move or delete the files of another.
* **The server administrator can technically access every file** (FileBrowser administrator account, SSH, physical access to the disks). The app does not show an administrator the folders of other members, only the space each one uses, but this is a courtesy of the app, **not a technical barrier**. Tell your family members.
* Everything in `/Family/` is visible to all members.

The detailed security model, what it does **not** protect against and how to report a vulnerability are in [SECURITY.md](../../SECURITY.md).

## 0.8 Known limitations

* **FileBrowser 2.63.23 is archived** and receives no security fixes: keep it reachable only inside your tailnet.
* Only Windows and Android have been [tested on real hardware](../../README.md#what-has-been-tested).
* Quotas and the trash apply to CeleauCloud, not to the FileBrowser web page.
* Alerts send no notification.
* A FAT32 drive cannot hold files over 4 GiB.
* A file replaced by another program than the app has no version history.
* iOS: phone backup runs only while the app is open; updates are installed by hand.
* The parity indicator is updated when an administrator uses the app.
* The [release notes](../../RELEASE_NOTES_v3.0.0.md) say what has been tried on the real NAS and Pi.

## 0.9 Check-list

- [ ] A PC for the NAS, with Wake-on-LAN and wired Ethernet.
- [ ] A system drive, 2 data disks or more, and 1 parity disk at least as large as the largest of them (recommended).
- [ ] A Raspberry Pi with its power supply and storage card, near the router.
- [ ] A Tailscale account.
- [ ] A PC or phone for the app.
- [ ] A backup of the files that already are on the disks you are about to use.

---

[← Previous step: Guide index](README.md) · [Next step: 1. The NAS →](01-nas.md)
