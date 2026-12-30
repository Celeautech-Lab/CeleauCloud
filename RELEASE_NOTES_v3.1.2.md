**Small patch.** Exported settings now end with `.celeaucloud` instead of `.celeau`. The rest of the app works exactly like 3.1.1.

Your server needs no change.

## What changed

- **Settings files.** *Settings › Export & import* writes `celeaucloud-family.celeaucloud` or `celeaucloud-admin.celeaucloud`. The old extension, `.celeau`, is the one of the series of [CeleauSlicer](https://github.com/Celeautech-Lab/CeleauSlicer): with both on a computer, Windows opened the settings with the slicer.
- **Import.** On a computer, only `.celeaucloud` files are listed. To import an older file, rename it from `.celeau` to `.celeaucloud`, or export it again. The content did not change.
- **Optional server script.** `server/nas/snapraid_db_backup.sh` copies the FileBrowser database to a dated file before each SnapRAID sync. See `docs/guide/01-nas.md`.

## Upgrading from 3.0 or 3.1

Use **Settings › Check for updates**, or install 3.1.2 over the previous version: settings, saved paths and App Lock are kept. If you come from 3.0, read the [3.1.0 notes](https://github.com/Celeautech-Lab/CeleauCloud/releases/tag/v3.1.0) for the new names of the night script (the old ones keep working).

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
