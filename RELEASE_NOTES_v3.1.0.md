**Translation patch and Android TV.** CeleauCloud 3.1 plays your films on the TV, improves the video player on every device, and finishes translating the project into English.

Your server needs no change: a NAS and a Raspberry Pi set up for 3.0 keep working as they are.

## Highlights

- **Android TV.** The same APK appears on the TV's home screen. Sign in, browse the Cloud and play films with the remote: a clear focus outline, hold **OK** for the menu of a file, **Back** to go up. **Not tested on a real TV yet.** See [Android TV](https://github.com/Celeautech-Lab/CeleauCloud/blob/main/docs/guide/03-install-the-app.md#android-tv).
- **A better player, on every device** ([Watching films](https://github.com/Celeautech-Lab/CeleauCloud/blob/main/docs/guide/06-everyday-use.md#watching-films)):
  - **subtitles**: the tracks of the file, and the `.srt` file of the same name in the same folder;
  - **audio track** choice when a file has several;
  - **resume**: the device remembers where you stopped each video;
  - keyboard and media keys, and a larger buffer for big files.
- **English everywhere**: the night script, its files and the last French strings are renamed or translated.
- **"Family & quotas"** is now the name of that page everywhere.
- **Fixed:** the icon of the play button was invisible, and keyboard focus could stop on a dead spot inside menu entries.

## Upgrading from 3.0

Install 3.1 over 3.0: settings, saved paths and App Lock are kept.

Nothing is required on the server. The night script and its files have new names, and **the old ones are still accepted**: the script reads `/etc/celeau/synchro.conf` and keeps writing to an existing `~/synchro.log`, and the app still reads the journal written by the 3.0 script.

| 3.0 name | Name from 3.1 |
|---|---|
| `synchro_nuit.sh` | `night_sync.sh` |
| `synchro.conf.example` | `night_sync.conf.example` |
| `/etc/celeau/synchro.conf` | `/etc/celeau/night_sync.conf` |
| `synchro.log` | `night_sync.log` |

If you copy the new script to the Pi, update the app on **every** device first: a 3.0 app still shows a night when the NAS did not answer, but only as a failed sync. How to do it: [Upgrading from v3.0](https://github.com/Celeautech-Lab/CeleauCloud/blob/main/docs/guide/02-raspberry-pi.md#upgrading-from-v30-the-old-names-keep-working).

> **FileBrowser 2.63.23 is archived.** Never expose it to the internet: Tailscale only (see `SECURITY.md`).
>
> **Tested on real hardware: Windows and Android phones, with version 3.0. The macOS, Linux and iOS builds are produced and checked by the automated CI pipeline (build and automated test suite), but have not been tested on a real device yet. Android TV has not been tested on a real TV yet.**

## Downloads

| Platform | File |
|---|---|
| Android and Android TV | `CeleauCloud-android.apk` |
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

- **Android TV is not tested on a real TV.** The administration pages can be reached with the remote but are not designed for a TV. Many TVs have no file picker: upload, download and opening documents may not work there.
- Subtitles made of pictures (PGS, VobSub) are not shown.
- The place where you stopped a video is kept on the device, not on the server.
- Tested on the real NAS and Pi in December 2026, with 3.0: USB import and backup (with restore), automatic shutdown, the Pi scripts, Express and Force sync, the Alerts and the file versions. Not tried yet: per-account SSH settings after App Lock changes, and a few edge cases.
- A FAT32 drive cannot hold files over 4 GiB: the USB backup warns before copying. Prefer exFAT, NTFS or ext4.
- A file replaced by another program than the app has no version history.
- iOS: phone backup runs only while the app is open; updates are installed by hand.
- Quotas and the trash apply to CeleauCloud, not to the FileBrowser web page.
- **Privacy:** members cannot see each other's files, but the server administrator can technically access everything.
- The parity indicator is updated when an administrator uses the app.
- FileBrowser 2.63.23 is archived and receives no security fixes: keep it reachable only inside your tailnet.

## License

PolyForm Noncommercial License 1.0.0: personal and non-commercial use only.
