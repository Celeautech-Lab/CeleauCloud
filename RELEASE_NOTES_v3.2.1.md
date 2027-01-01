**Delete the files of a member together with the account.**

Your server needs no change.

## What changed

- **Deleting an account.** *Family & quotas* › ⋮ › *Delete account* now offers **Also delete their files**, with their size. It is off by default. When it is on, you type the name of the account to confirm: the whole personal folder is permanently deleted, trash and old versions included. Files in *Family* are kept.
- **Folders without an account.** The same page lists the folders left by accounts deleted earlier, with their size, and can delete them.
- **Fixed: space that can still be given.** The files of deleted accounts were not counted, so the quotas could promise more than the disks hold.

## Upgrading from 3.0 or 3.1

Use **Settings › Check for updates**, or install 3.2.1 over the previous version: settings, saved paths and App Lock are kept. If you come from 3.0, read the [3.1.0 notes](https://github.com/Celeautech-Lab/CeleauCloud/releases/tag/v3.1.0) for the new names of the night script (the old ones keep working).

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
