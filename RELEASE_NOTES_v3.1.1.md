**License notices patch.** CeleauCloud 3.1.1 adds the license notices of the media libraries it bundles. The app works exactly like 3.1.0.

Your server needs no change.

## What changed

- **Media library licenses.** The Android, Windows, macOS and iOS builds bundle libmpv (LGPL-2.1-or-later) and FFmpeg (LGPL-3.0-or-later) through `media_kit`, for the video and audio player. **Settings › About › Third-party licenses** now shows their notice, the links to their exact source code, and the full texts of the GNU LGPL 2.1, LGPL 3.0 and GPL 3.0. The same files are in [`assets/licenses/`](https://github.com/Celeautech-Lab/CeleauCloud/tree/main/assets/licenses).
- These are the "default" builds of `media_kit`, made without any GPL component and linked dynamically. CeleauCloud's own code stays under the PolyForm Noncommercial License 1.0.0.
- **Documentation:** Android TV has now been tested on an Android TV box, and the README and the install guide say so.

## Upgrading from 3.0 or 3.1

Use **Settings › Check for updates**, or install 3.1.1 over the previous version: settings, saved paths and App Lock are kept. If you come from 3.0, read the [3.1.0 notes](https://github.com/Celeautech-Lab/CeleauCloud/releases/tag/v3.1.0) for the new names of the night script (the old ones keep working).

> **FileBrowser 2.63.23 is archived.** Never expose it to the internet: Tailscale only (see `SECURITY.md`).
>
> **Tested on real hardware: Windows, Android phones and one Android TV box. The macOS, Linux and iOS builds are produced and checked by the automated CI pipeline (build and automated test suite), but have not been tested on a real device yet.**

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

## Limitations

The limitations of 3.1.0 still apply: see the [3.1.0 notes](https://github.com/Celeautech-Lab/CeleauCloud/releases/tag/v3.1.0#limitations).

## License

PolyForm Noncommercial License 1.0.0: personal and non-commercial use only. The bundled libraries keep their own licenses (see the README and the app's license page).
