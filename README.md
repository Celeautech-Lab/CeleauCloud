<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/logo_wide_light.png">
    <img src="assets/images/logo_wide.png" alt="CeleauTech" height="72">
  </picture>
</p>

<h1 align="center">CeleauCloud</h1>

<p align="center">
  <b>Your family's private cloud, at home, free for personal use, run from a single app.</b>
</p>

<p align="center">
  <a href="LICENSE"><img alt="License: PolyForm Noncommercial 1.0.0" src="https://img.shields.io/badge/license-PolyForm%20Noncommercial%201.0.0-black"></a>
  <img alt="Platforms: Android, Android TV, Windows, Linux, macOS, iOS" src="https://img.shields.io/badge/platforms-Android%20%7C%20Android%20TV%20%7C%20Windows%20%7C%20Linux%20%7C%20macOS%20%7C%20iOS-black">
  <a href="https://github.com/Celeautech-Lab/CeleauCloud/releases"><img alt="Latest release" src="https://img.shields.io/github/v/release/Celeautech-Lab/CeleauCloud?include_prereleases&label=release&color=black"></a>
</p>

<p align="center">
  <a href="#what-is-celeaucloud">What is it?</a> ·
  <a href="#highlights">Highlights</a> ·
  <a href="#get-started">Get started</a> ·
  <a href="docs/guide/README.md">Step-by-step guide</a>
</p>

<p align="center">
  <img src="docs/screenshots/cloud-desktop.png" alt="The Cloud of CeleauCloud on a computer, with made-up files" width="820">
</p>

---

## What is CeleauCloud?

Family photos and files usually end up with the cloud giants: a subscription that grows with them, and no real say over who looks at them.

CeleauCloud puts them back on **your own NAS**, in your home. The machine **sleeps when nobody needs it**, a small **Raspberry Pi wakes it** on demand, and **Tailscale** makes it reachable from anywhere without opening anything to the internet. One app, for the whole family: everyone gets their files, and the administrator gets the controls.

It is the control panel of **one household's home server**, small and deliberate: nothing is automatic that could lose data, every destructive action is confirmed, and everything that went wrong ends up in one list.

---

## Highlights

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>A family cloud</h3>
      <p>A private account and folder for each person, a shared <i>Family</i> folder, and quotas.</p>
      <img src="docs/screenshots/family.png" alt="Family &amp; quotas">
    </td>
    <td width="50%" valign="top">
      <h3>Photos back themselves up</h3>
      <p>New photos and videos of the phone are sent home, never twice, and the phone is never touched (on iOS, while the app is open).</p>
      <p align="center"><img src="docs/screenshots/cloud-phone.png" alt="A member's cloud on a phone" width="230"></p>
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>Films on the TV</h3>
      <p>On Android TV, browse and play with the remote: subtitles, audio tracks, resume.</p>
      <img src="docs/screenshots/tv-player.png" alt="The player on a TV">
    </td>
    <td valign="top">
      <h3>A player that remembers</h3>
      <p>On every device, films stream from the NAS without being downloaded, with the <code>.srt</code> file next to them, and resume where you left them.</p>
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>Share by link</h3>
      <p>A link to a file or folder, with an expiry date and an optional password, for people who have access to your Tailscale network.</p>
      <img src="docs/screenshots/share.png" alt="Sharing a folder by link">
    </td>
    <td valign="top">
      <h3>Mistakes can be undone</h3>
      <p>Deleted files wait in a trash, and a file replaced from the app keeps its previous versions.</p>
      <img src="docs/screenshots/versions.png" alt="Previous versions of a file">
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>The NAS sleeps, and wakes when asked</h3>
      <p>It powers itself off when idle, and any member can wake it from the app.</p>
      <p align="center"><img src="docs/screenshots/wake-phone.png" alt="Waking the NAS from a phone" width="230"></p>
    </td>
    <td valign="top">
      <h3>Parity and disk health</h3>
      <p>SnapRAID parity rebuilds a failed disk; the dashboard and the alerts say when a disk, a sync or free space needs you.</p>
      <img src="docs/screenshots/dashboard.png" alt="Dashboard with disk health">
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>A copy on a USB drive</h3>
      <p>Back the cloud up to a drive plugged into the NAS, or import a drive into the cloud: the copy runs on the NAS itself.</p>
      <img src="docs/screenshots/settings.png" alt="Settings with the USB backup">
    </td>
    <td valign="top">
      <h3>Five platforms, light and dark</h3>
      <p>Android (phones, tablets and TV), Windows, Linux, macOS and iOS, in a strict monochrome design (<a href="#what-has-been-tested">what has been tested</a>).</p>
      <img src="docs/screenshots/cloud-desktop-dark.png" alt="The Cloud in the dark theme">
    </td>
  </tr>
</table>

<details>
<summary>More screenshots</summary>
<br>

**SnapRAID**
<p><img src="docs/screenshots/snapraid.png" alt="SnapRAID page" width="700"></p>

**Alerts**
<p><img src="docs/screenshots/alerts.png" alt="Alerts page" width="700"></p>

**Dashboard, dark theme**
<p><img src="docs/screenshots/dashboard-dark.png" alt="Dashboard in the dark theme" width="700"></p>

**Menu on a phone**
<p><img src="docs/screenshots/menu-phone.png" alt="Menu on a phone" width="260"></p>

</details>

All screenshots are drawn from the real screens of the app, with [made-up data](docs/screenshots/README.md).

---

## How it works

```mermaid
flowchart LR
  A["The CeleauCloud app<br/>phones and computers"]
  P["Raspberry Pi<br/>always on"]
  N["Your NAS<br/>files and parity"]
  A -- "wake up" --> P
  P -- "starts it" --> N
  A -- "files, over Tailscale" --> N
```

Your files live on the NAS at home. The Raspberry Pi stays on and starts the NAS when someone needs it. The app reaches both through your private Tailscale network, wherever you are.

---

## Who is this for?

> **Who is this for?** This project is aimed at **experienced self-hosters and homelab users**: Linux command line, SSH and keys, Docker, networking basics and Tailscale. It is **not for computer beginners**. The guides give every step, but they assume that **you understand what you type** and that **you keep backups** of what matters.

---

## Get started

Follow the **[step-by-step guide](docs/guide/README.md)**, in order:

| Step | |
| --- | --- |
| 0 | [Prerequisites](docs/guide/00-prerequisites.md): hardware, accounts, the big picture |
| 1 | [The NAS](docs/guide/01-nas.md) |
| 2 | [The Raspberry Pi](docs/guide/02-raspberry-pi.md) |
| 3 | [Install the app](docs/guide/03-install-the-app.md) |
| 4 | [First setup](docs/guide/04-first-setup.md) |
| 5 | [Add the family](docs/guide/05-family.md) |
| 6 | [Everyday use](docs/guide/06-everyday-use.md) |
| 7 | [Maintenance and troubleshooting](docs/guide/07-maintenance.md) |

Downloads are on the **[Releases page](https://github.com/Celeautech-Lab/CeleauCloud/releases)**. To build from source, see [docs/BUILDING.md](docs/BUILDING.md).

### Verify your download

Every release comes with checksums and build provenance: [how to verify them](docs/guide/03-install-the-app.md#32-verify-your-download).

---

## Security

FileBrowser, the file server the app talks to, is **archived** and receives no more security fixes: **never expose it to the internet**, reach it only through **Tailscale**. Details and limits: [SECURITY.md](SECURITY.md).

---

## What has been tested

> **Tested on real hardware: Windows and Android. The macOS, Linux and iOS builds are produced and checked by the automated CI pipeline (build and automated test suite), but have not been tested on a real device yet. Android TV has been tested on one Android TV box (Xiaomi).**

Earlier versions (v1, v2) were developed privately and are not published.

The NAS and Pi side (scripts, `rsync`, `smartctl`, mergerfs, SnapRAID, systemd units) is covered by shell tests with fake commands, which prove the logic, not the behaviour of the real tools.

---

## How it was built

Architecture, hardware, specifications, security decisions and real-hardware testing by **Antoine Navarro**. **The code was written with AI coding assistants (Claude)**, then reviewed and validated on a real NAS and Raspberry Pi.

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
| libmpv + FFmpeg bundled by `media_kit` (Android, Windows, macOS, iOS) | FFmpeg: LGPL-3.0-or-later; libmpv: LGPL-2.1-or-later | The "default" builds (`--disable-gpl --enable-version3`, `-Dgpl=false`), dynamically linked: you can replace them with your own build. The GPL "encoders" variants are not used. Exact sources: [Android](https://github.com/media-kit/libmpv-android-video-build/tree/v1.1.11), [Windows](https://github.com/media-kit/libmpv-win32-video-cmake/releases/tag/20241021), [macOS and iOS](https://github.com/media-kit/libmpv-darwin-build/tree/v0.7.3). |
| libmpv on Linux | Set by the distribution (usually GPL-2.0+ in Debian/Ubuntu) | Not bundled: the user installs it (`libmpv2`) and the app loads it at runtime. The Linux release archive contains no GPL code. |
| FileBrowser (server) | Apache-2.0 | Not bundled: runs on your NAS; the app only calls its HTTP API. |

No package in `pubspec.yaml` (direct or transitive) and no library bundled in the release builds is under a strong copyleft license (GPL / AGPL). The license of every package is bundled in the app: **Settings › About › Third-party licenses**. That page also holds the notice of the native media libraries and the full texts of the GNU LGPL 2.1, LGPL 3.0 and GPL 3.0 (the same files are in [`assets/licenses/`](assets/licenses/)).

---

<p align="center">
  Designed and built by <b>CeleauTech</b>
</p>
