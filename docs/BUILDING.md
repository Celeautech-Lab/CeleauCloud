# Building and developing

For developers. To only use [CeleauCloud](../README.md), download it from the [Releases page](https://github.com/Celeautech-Lab/CeleauCloud/releases).

Project rules (no personal data, UI constraints, data safety first) are in [`docs/dev/CLAUDE.md`](dev/CLAUDE.md).

## Contents

- [Requirements](#requirements)
- [Quick start](#quick-start)
- [Local release builds](#local-release-builds)
- [Tests](#tests)
- [GitHub Actions](#github-actions)
- [Releasing](#releasing)
- [Signing secrets](#signing-secrets)
- [Stack and project structure](#stack-and-project-structure)
- [Branding: logos and app icon](#branding-logos-and-app-icon)

## Requirements

* **Flutter**, stable channel. CI uses **3.50.x** (Dart 3.14); `material_ui` requires Flutter 3.47 or newer.
* Per target platform, the usual Flutter toolchain:
  * Android: Android SDK + JDK 17–21 (the app runs on Android 7.0 / API 24 and newer).
  * Linux: `clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libstdc++-12-dev libsecret-1-dev libjsoncpp-dev libmpv-dev`.
  * Windows: Visual Studio 2022 with *Desktop development with C++*.
  * macOS / iOS: Xcode + CocoaPods (iOS 13 or newer at runtime).

## Quick start

```bash
git clone https://github.com/Celeautech-Lab/CeleauCloud.git
cd CeleauCloud

# 1. Generate the native platform folders (+ launcher icons).
bash scripts/bootstrap.sh                 # Linux / macOS
# powershell -ExecutionPolicy Bypass -File scripts\bootstrap.ps1   # Windows

# 2. Run
flutter run -d linux      # or windows, macos, an Android or iOS device id
```

The platform folders are not committed. `bootstrap` runs `flutter create`, which never overwrites a file already in the repository (`AndroidManifest.xml`, macOS entitlements, window titles are kept). On macOS the `ios/` folder is generated too and its `Info.plist` completed (display name, photo library and local network usage strings).

To generate only some platforms: `bash scripts/bootstrap.sh android,linux` (PowerShell: `-Platforms "windows,android"`).

`.gitignore` ignores everything `flutter create`, `flutter pub get` and the builds write in the platform folders. Only the hand-written files listed there are tracked: add a line for a new one. `pubspec.lock` is not tracked.

`flutter pub get` adds `android/**`, `ios/**`, `linux/**`, `macos/**` or `windows/**` to the analyzer exclusions of `analysis_options.yaml` when one is missing for a folder that exists: all are already listed, so the file stays untouched.

## Local release builds

```bash
bash scripts/bootstrap.sh          # once (or after `flutter upgrade`)
flutter build apk --release        # build/app/outputs/flutter-apk/app-release.apk
flutter build linux --release      # build/linux/x64/release/bundle/
flutter build windows --release    # build/windows/x64/runner/Release/
flutter build macos --release      # build/macos/Build/Products/Release/*.app
flutter build ios --release        # needs your Apple ID / team in Xcode for signing
```

* **Android signing**: a local release APK is signed with the debug key so it installs directly. For a real signature, create a keystore (`keytool -genkey -v -keystore ~/celeaucloud.jks -keyalg RSA -keysize 2048 -validity 10000 -alias celeaucloud`) and follow <https://docs.flutter.dev/deployment/android#sign-the-app>. Never commit the keystore (`.gitignore` already excludes `*.jks`, `*.keystore`, `key.properties`).
* **Windows installer**: `ISCC /DAppVersion=x.y.z installer\celeaucloud.iss` (Inno Setup 6), after the Windows build.
* **macOS**: builds are not notarized. For distribution, sign with a Developer ID and notarize.
* **iOS**: open `ios/Runner.xcworkspace` in Xcode, choose your team under *Signing & Capabilities*, then run on your device.

## Tests

```bash
flutter analyze                                   # must stay clean
flutter test
for t in server/*/test_*.sh; do bash "$t"; done   # NAS and Pi scripts, fake commands
shellcheck -s bash -S error server/*/*.sh
```

`test/` covers parsers, crontab, shell quoting, FileBrowser models, the log sanitizer, services with fakes (`test/fakes/`) and widgets.

## GitHub Actions

[`.github/workflows/build.yml`](../.github/workflows/build.yml) runs on:

* pushes to any branch, unless they only change the documentation (`**/*.md`, `docs/**`);
* pull requests;
* tags `v*`;
* *Run workflow* (manual).

Every run builds the five platforms (the repository is public, so the minutes are free). Only a `v*` tag creates a release.

| Job | When | Output (artifact) |
| --- | --- | --- |
| **Analyze & test** (`flutter analyze`, `flutter test`, server script tests, ShellCheck) | always | |
| **Windows (x64)** | always | `CeleauCloud-windows-x64`: ZIP and installer |
| **Android (APK)** (also checks that the APK runs on Android TV) | always | `CeleauCloud-android` |
| **Linux (x64)** | always | `CeleauCloud-linux-x64` |
| **macOS (universal)** | always | `CeleauCloud-macos` |
| **iOS (unsigned)** | always | `CeleauCloud-ios-unsigned` |
| **GitHub release** | tags, when Android, Linux, Windows and macOS succeeded | the release |

Each build job generates its platform folder with the bootstrap script and uploads its artifact to the run page. A newer run on the same ref cancels the previous one.

**Supply chain.** Actions are pinned to commit SHAs. The token is read-only everywhere except in the release job, which has `contents: write`, `id-token: write` and `attestations: write`, and in `screenshots.yml`, which only runs by hand and commits the pictures of the documentation (`contents: write`). The Windows job installs Inno Setup from Chocolatey when the runner lacks it; when it lacks `unzip`, which the Flutter setup action calls, `scripts/ci/unzip` stands in for it.

## Releasing

1. Set the new version in **both** `pubspec.yaml` and `lib/core/constants.dart` (a test checks that they match).
2. Write `RELEASE_NOTES_vX.Y.Z.md`: its content becomes the release text (otherwise GitHub generates notes).
3. Tag and push:

```bash
git tag vX.Y.Z && git push origin vX.Y.Z
```

The release job gathers every artifact, writes `SHA256SUMS.txt`, creates [build provenance attestations](guide/03-install-the-app.md#32-verify-your-download) for all published files and publishes the release. Tags containing a `-` are published as **pre-releases**, which the in-app update check does not offer. The iOS build never blocks a release. Attestations need a public repository (or a GitHub plan that offers them for private ones).

## Signing secrets

The only repository secrets are the optional Android signing key:

| Secret | Content |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | the keystore file, base64 encoded |
| `ANDROID_KEYSTORE_PASSWORD` | its password (**the key password must equal it**) |
| `ANDROID_KEY_ALIAS` | the alias of the key |

An update installs over the app only if both APKs are signed with the same key. **Without the secrets**, CI only warns: the APK keeps the throwaway debug signature of the runner, which changes at every build, so in-app updates fail ("package conflicts") and the app must be reinstalled. Keep a backup of the keystore: if it is lost, existing installations cannot be updated.

Nothing signs the Windows, macOS, iOS or Linux files.

## Stack and project structure

**Stack:** Flutter (Dart null safety) · `material_ui` (the Material library, split out of the framework since Flutter 3.47) · `flutter_riverpod` 3 · `dartssh2` (SSH, exec) · `dart:io` HTTP client (FileBrowser API) · `xterm` · `flutter_secure_storage` · `shared_preferences` · `file_picker` · `media_kit` (libmpv).

How the app reaches the server:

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
test/                         # unit and widget tests
server/nas/                   # idle auto shutdown installed on the NAS (with its shell tests)
server/pi/                    # wake service, night sync script and their examples (with shell tests)
installer/celeaucloud.iss     # Windows installer (Inno Setup)
scripts/bootstrap.sh|.ps1     # flutter create + launcher icons (+ iOS Info.plist via ios_setup.dart)
.github/workflows/build.yml   # CI: analyze, test, build 5 platforms, release
CHANGELOG.md, RELEASE_NOTES_v*.md       # release notes
SECURITY.md                   # security model, how to report a problem
docs/guide/                   # the step by step tutorial
docs/BUILDING.md              # this page
docs/dev/                     # CLAUDE.md (project rules)
docs/screenshots/             # generated screenshots (see its README)
tool/screenshots/             # draws them from the real screens, with made-up data
```

## Branding: logos and app icon

The logos of CeleauTech and CeleauCloud (the CeleauTech mark in a cloud) are already included:

| File | Used for |
| --- | --- |
| `assets/images/logo_wide.png` | Navigation rail header (wide screens), About, onboarding |
| `assets/images/logo_square.png` | CeleauCloud: lock screen, compact rail, app bars on phones |
| `assets/icon/app_icon.png` | Icon of Android before 8 and of iOS (1024×1024, logo on white) |
| `assets/icon/app_icon_rounded.png` | The same with round corners: macOS, README |
| `windows/runner/resources/app_icon.ico` | Windows: app, shortcuts and `.celeaucloud` files (16 to 256 px, simpler at 32 px and less) |
| `assets/icon/app_icon.svg`, `app_icon_small.svg` | Where the icons come from |
| `assets/icon/app_icon_foreground.png` | Android adaptive icon foreground (transparent) |

They belong to their owner and are not covered by the PolyForm license. To replace them:

1. Export **black artwork on a transparent background** as PNG. The app tints the logos with the theme color, so the same file works in dark (white logo) and light (black logo) mode.
2. Overwrite `assets/images/logo_wide.png` (wide, about 4:1) and `assets/images/logo_square.png` (up to 1.6 times wider than high).
3. Update `assets/icon/app_icon.png` (1024×1024, opaque) and `assets/icon/app_icon_foreground.png` (1024×1024, logo inside the central 66 %), then run `dart run flutter_launcher_icons`. Replace the `.ico` of Windows too: it is not generated.

`pubspec.yaml` declares the whole `assets/images/` folder, so a missing logo never breaks the build: the app draws a monochrome "C/" monogram instead.
