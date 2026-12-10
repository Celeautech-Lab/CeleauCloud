CeleauCloud 3.0 turns your NAS into a **family cloud**: separate accounts, quotas, a trash, phone backup, and one button to wake the server, for everyone.

> **Pre-release.** Native builds and real-device behaviour have had limited testing. Keep a copy of important files elsewhere.

Earlier versions (v1, v2) were developed privately and are not published.

## Highlights

- **Family mode.** The role comes from your FileBrowser account. Everyone gets the **Cloud** and their settings; administrators also get the **Dashboard**, **Power**, **Family & quotas**, **SnapRAID**, **Logs** and **Consoles** entries of the menu. Each member has a private folder enforced by server rules, plus a shared **Family** folder.
- **Quotas** per member (GB or TB) and for the Family folder, enforced by the app before every upload, copy and move, and never more in total than the server holds (minus a margin).
- **Provisional passwords** that members replace at their first sign-in, and **one App Lock per account**.
- **Automatic shutdown** of the NAS when it is idle.
- **Softer theme**: `#222222` and `#FAFAFA` replace pure black and white.
- **Share by link** (Tailscale network only): 1 hour to permanent, optional password, *My shared links* to revoke; not offered to an account without the right. Existing member accounts must be allowed once (*Family & quotas*).
- **Cloud toolbar** and **Express Sync** for everyone: the wake service of the Pi must answer `POST /sync` and `GET /sync/status` (see the [Raspberry Pi guide](https://github.com/Celeautech-Lab/CeleauCloud/blob/main/docs/guide/02-raspberry-pi.md#28-wake-service)).
- **USB drives** plugged into the NAS: a window opens, copy or drag files into the cloud (*Upload > Import from a USB drive*), eject. Copy only, with quota and free space checked first.
- A fuller **file explorer**: selection, shortcuts, drag and drop, open, share, ZIP downloads.
- **NAS health alerts** for administrators: temperatures, SMART, SnapRAID errors, disk space.
- **Wake up server** from any account through a small wake service on the Raspberry Pi, with progress; interrupted uploads can be resumed.
- **Trash** for every deletion, kept 30 days.
- **Quick sort** (swipe to keep or discard) and a **gallery by date**.
- **Protected by parity** indicator, based on the last successful SnapRAID sync.
- **Phone backup** of new photos and videos, without duplicates; originals are never deleted.
- **Update check** with SHA-256 verification, and a **Windows installer**.
- **Encrypted settings export / import**, as a full administrator file or a safe family profile.
- **SnapRAID you can trust.** Express Sync reports its exit code and output, *Force sync* sits behind a typed phrase and shows whether a data disk is unmounted, and the app tells you when the last sync, or the last scrub, is too old.
- **Transfers are never cut off.** The NAS waits for uploads and downloads of every member before shutting down on its own, and asks before a manual shutdown.
- **mergerfs pools** are understood: disk roles, pool capacity, and a check that the cloud folder is the one FileBrowser serves.
- **Consoles like Windows Terminal**: Ctrl+C copies or interrupts, Ctrl+V pastes, right click, double and triple click.
- **Backup to a USB drive**: incremental, never deleting by default, nothing written outside its own folder, no file name ever shown.
- **Alerts** for administrators, in one list kept 90 days; no notification, check it weekly.
- **File versions** for files replaced from the app: 5 versions, 30 days, private.
- Logs in two journals; Pi scripts (`server/pi/`) and a `SECURITY.md` in the repository.

> **FileBrowser 2.63.23 is archived.** Never expose it to the internet: Tailscale only (see `SECURITY.md`).
>
> **Tested on real hardware: Windows and Android. The macOS, Linux and iOS builds are produced and checked by the automated CI pipeline (build and automated test suite), but have not been tested on a real device yet.**

## Downloads

| Platform | File |
|---|---|
| Android | `CeleauCloud-android.apk` |
| Windows (installer) | `CeleauCloud-windows-x64-setup.exe` |
| Windows (portable) | `CeleauCloud-windows-x64.zip` |
| macOS | `CeleauCloud-macos.zip` |
| Linux x64 | `CeleauCloud-linux-x64.tar.gz` |
| iOS (unsigned) | `CeleauCloud-ios-unsigned.ipa` |
| Checksums | `SHA256SUMS.txt` |

None of the binaries are signed by Apple or Microsoft: your system may warn you.

Every file comes with a SHA-256 sum and a GitHub build provenance attestation: see [Verify your download](https://github.com/Celeautech-Lab/CeleauCloud#verify-your-download).

## Server setup

The app needs its server side first: [NAS guide](https://github.com/Celeautech-Lab/CeleauCloud/blob/main/docs/guide/01-nas.md), then [Raspberry Pi guide](https://github.com/Celeautech-Lab/CeleauCloud/blob/main/docs/guide/02-raspberry-pi.md).

## Limitations

- Tested on the real NAS and Pi in December 2026: USB import and backup (with restore), automatic shutdown, the Pi scripts, Express and Force sync, the Alerts and the file versions. Not tried yet: per-account SSH settings after App Lock changes, and a few edge cases.
- A FAT32 drive cannot hold files over 4 GiB: the USB backup warns before copying. Prefer exFAT, NTFS or ext4.
- A file replaced by another program than the app has no version history.
- iOS: phone backup runs only while the app is open; updates are installed by hand.
- Quotas and the trash apply to CeleauCloud, not to the FileBrowser web page.
- **Privacy:** members cannot see each other's files, but the server administrator can technically access everything.
- The parity indicator is updated when an administrator uses the app.
- FileBrowser 2.63.23 is archived and receives no security fixes: keep it reachable only inside your tailnet.

## License

PolyForm Noncommercial License 1.0.0: personal and non-commercial use only.
