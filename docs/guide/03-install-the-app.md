# 3. Install the app

> * **You will need:** the server of steps [1](01-nas.md) and [2](02-raspberry-pi.md), and the device that will run the app, with Tailscale.
> * **Result:** CeleauCloud installed from a file you have verified.
> * **Time:** about 10 minutes per device.

**Tailscale must be installed and signed in to your tailnet on the device that runs the app** (<https://tailscale.com/download>).

## 3.1 Download

*Why: the releases are the files built by the CI of this repository.*

Files are published on the [Releases page](https://github.com/Celeautech-Lab/CeleauCloud/releases) (a release marked *Pre-release* is listed there too). To build from source instead, see [docs/BUILDING.md](../BUILDING.md).

| Platform | File |
| --- | --- |
| Windows (installer) | `CeleauCloud-windows-x64-setup.exe` |
| Windows (portable) | `CeleauCloud-windows-x64.zip` |
| Android 7.0 or newer | `CeleauCloud-android.apk` |
| Linux x64 | `CeleauCloud-linux-x64.tar.gz` |
| macOS | `CeleauCloud-macos.zip` |
| iOS 13 or newer | `CeleauCloud-ios-unsigned.ipa` |
| Checksums | `SHA256SUMS.txt` |

Only Windows and Android have been [tested on real devices](../../README.md#what-has-been-tested).

✅ Check: you have the file of your platform and `SHA256SUMS.txt`, from the same release.

## 3.2 Verify your download

*Why: none of these binaries carry a certificate that Apple or Microsoft recognises, so check the file yourself before your system warns you about it.*

Download `SHA256SUMS.txt` from the same release.

**Windows** (PowerShell, in the download folder):

```powershell
$file = "CeleauCloud-windows-x64-setup.exe"
$expected = (Select-String -Path SHA256SUMS.txt -SimpleMatch "  $file").Line.Split(" ")[0]
(Get-FileHash $file -Algorithm SHA256).Hash -eq $expected
```

✅ Check: it prints `True`.

**Linux**:

```bash
sha256sum -c SHA256SUMS.txt --ignore-missing
```

✅ Check: your file is reported `OK`.

**macOS**:

```bash
shasum -a 256 CeleauCloud-macos.zip
grep CeleauCloud-macos.zip SHA256SUMS.txt
```

✅ Check: the two sums are identical.

**Build provenance** (any system, with the [GitHub CLI](https://cli.github.com/) signed in):

```bash
gh attestation verify CeleauCloud-windows-x64-setup.exe --repo Celeautech-Lab/CeleauCloud
```

A successful verification proves that this exact file was built by the CI of this public repository, from its code. It does not replace a signature that Windows or macOS recognises, and says nothing about the quality of the code.

✅ Check: the command reports a successful verification.

## 3.3 Windows

1. Run `CeleauCloud-windows-x64-setup.exe`. It installs for the current user only and needs no administrator rights.
2. The binaries are **not code-signed** (this is a non-commercial project with no code-signing certificate), so Microsoft Defender SmartScreen shows **"Windows protected your PC"**: click **More info**, then **Run anyway**.

Portable alternative: extract `CeleauCloud-windows-x64.zip` anywhere and run `celeau_cloud.exe`.

If Windows reports a missing `MSVCP140.dll` or `VCRUNTIME140.dll`, install the [Microsoft Visual C++ Redistributable (x64)](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist).

✅ Check: CeleauCloud opens on *Welcome to CeleauCloud*.

## 3.4 Android

1. Download `CeleauCloud-android.apk` and open it. Android asks you to allow installation from the app you opened it with (browser, file manager): allow it for that source.
2. Play Protect may warn about an app it does not know.

The released APK is signed with the project's own key, so a new version installs **over** the old one and keeps your settings, as long as both are signed with that key. An APK you build yourself is signed with a different key: it cannot be installed over the released one without uninstalling it.

> **Android developer verification.** Google is progressively requiring Android developers to register, starting in a few countries and announced as global in 2027. **This app is not registered.** Where the requirement applies to your device, installing or updating it may need Android's *advanced flow* for unverified apps, or ADB from a computer (`adb install CeleauCloud-android.apk`). The rules can change: check Google's page on [developer verification](https://developer.android.com/developer-verification) and its [FAQ](https://developer.android.com/developer-verification/guides/faq).

✅ Check: CeleauCloud opens on *Welcome to CeleauCloud*.

### Android TV

The same `CeleauCloud-android.apk` runs on Android TV (Android 7.0 or newer), to browse the Cloud and play films with the remote. It has been tested on one Android TV box (Xiaomi); other TVs may behave differently.

1. **Install Tailscale on the TV** from the Play Store of the TV, and sign in to your tailnet.
2. **Sideload the APK.** A TV usually has no browser, so bring the file to it:
   * from a computer with ADB: on the TV, enable the developer options (usually by pressing OK seven times on the build number, under *About*), then turn on network debugging; on the computer, run `adb connect <address of the TV>`, accept the request on the TV, then `adb install CeleauCloud-android.apk`;
   * or copy the APK to a USB stick, plug it into the TV and open the file with a file manager app, allowing that app to install unknown apps.

   The names of these menus differ from one TV to another.
3. Open **CeleauCloud** from the apps of the TV's home screen and type the server address, user name and password with the on-screen keyboard.

Sign in with the account of a **family member**: it is all that films need, and an administrator account would leave the access to your server on a screen the whole house uses. The administration pages can be reached with the remote, but are not designed for a TV.

Limits on a TV:

* Subtitles made of pictures (PGS, VobSub) are not shown; text subtitles are.
* Many TVs have no file picker and no application for documents: *Upload*, *Download* and opening a PDF may do nothing useful. *Send file* is not offered.
* The in-app update may be refused by the TV: sideload the new APK the same way instead (it installs over the old one).

✅ Check: you reach your files with the arrows and OK, and a film plays.

## 3.5 Linux

```bash
sudo apt install libmpv2 libsecret-1-0 gnome-keyring   # libmpv1 on older releases
tar -xzf CeleauCloud-linux-x64.tar.gz                  # creates the folder "bundle"
./bundle/celeau_cloud
```

* `libmpv` plays video and audio; it is not bundled.
* A **Secret Service** (GNOME Keyring or KWallet), unlocked, is required: that is where passwords and keys are stored.
* The archive is built on the current Ubuntu runner of GitHub Actions: an older distribution may not run it. If it does not start, `ldd bundle/celeau_cloud bundle/lib/*.so | grep "not found"` names the missing libraries.

Not tested on a real Linux desktop.

✅ Check: the window opens on *Welcome to CeleauCloud*.

## 3.6 macOS

Not tested on a real Mac. The app is **neither signed nor notarized**, so Gatekeeper blocks the first launch.

1. Unzip `CeleauCloud-macos.zip` and move the application to *Applications*.
2. Open it once: macOS refuses.
3. Open **System Settings › Privacy & Security**, scroll down to *Security* and click **Open Anyway** (offered for about an hour after the attempt), then confirm.

On macOS 14 and earlier, right-click the app › **Open** also works. See [Apple's instructions](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac).

✅ Check: the app opens on *Welcome to CeleauCloud*.

## 3.7 iOS

Not tested on a real device. The `.ipa` is **unsigned**: it cannot be installed as it is. Sign and install it with a sideloading tool (AltStore, Sideloadly…) and **your own Apple ID**, or build from source with Xcode. With a free Apple ID the signature expires after a few days and the app has to be re-signed.

✅ Check: the app opens on *Welcome to CeleauCloud*.

## 3.8 Updates

At launch the app asks GitHub for the latest **stable** release of this repository (pre-releases are not offered). If it is newer, it shows what changed, with **Install** or **Later**; nothing is downloaded or installed without confirmation. You can also use **Settings › About › Check for updates**.

* **Android**: downloads the APK and opens the system installer (Android asks once to allow it).
* **Windows**: downloads and starts the installer. With the portable ZIP, download the new ZIP yourself instead if you want to stay portable.
* **iOS, macOS, Linux**: shows how to update by hand, with a link to the release.

Every download is verified against the `SHA256SUMS.txt` published by CI; a file that does not match is deleted. The checksum protects against damaged or truncated downloads, not against someone who controls the GitHub repository.

---

[← Previous step: 2. The Raspberry Pi](02-raspberry-pi.md) · [Guide index](README.md) · [Next step: 4. First setup →](04-first-setup.md)
