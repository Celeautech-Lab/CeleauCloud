# Screenshots

Every image of this folder is **drawn from the real screens of the app, with
made-up data**: no real server, file, member name, address or disk. They are used
by the [README](../../README.md) and the [guide](../guide/README.md).

| File | What |
|---|---|
| `cloud-desktop.png` | Cloud of an administrator, grid view, with the left menu |
| `cloud-desktop-dark.png` | The same in the dark theme |
| `cloud-phone.png` | Cloud of a member on a phone |
| `menu-phone.png` | Menu of an administrator on a phone |
| `wake-phone.png` | Wake panel of a member, NAS off |
| `dashboard.png` | Dashboard: health, auto shutdown, NAS and Pi cards, disks |
| `dashboard-dark.png` | The same in the dark theme |
| `alerts.png` | Alerts, read and unread |
| `snapraid.png` | SnapRAID page: Express Sync, parity and scrub, sync log, schedule |
| `family.png` | Family & quotas |
| `versions.png` | The Versions dialog of a file |
| `share.png` | Sharing a folder by link |
| `settings.png` | Settings: cloud, server storage, appearance |
| `tv-player.png` | Player on an Android TV, with a drawn picture as the film |

## Generate them again

From the repository root:

```bash
flutter pub get
flutter test tool/screenshots/screenshots_test.dart
```

It also writes `docs/images/logo_wide_light.png`, the logo shown on GitHub in the
dark theme, from `assets/images/logo_wide.png`, and the banner of the Android TV
home screen (`android/app/src/main/res/drawable-xhdpi/tv_banner.png`).

* The tool is in [`tool/screenshots/`](../../tool/screenshots/): `demo.dart`
  holds the made-up server, files, pictures and command outputs,
  `screenshots_test.dart` the screens to draw. It talks to a fake FileBrowser on
  the loopback address only.
* It is **not** part of `flutter test` (which runs `test/`) nor of CI: rendering
  differs from one system to another, so the images are not compared.
* The pictures of the gallery are drawn by the tool: no photograph.
* The fonts come from the Flutter SDK; the monospace one from the system.
* Dates on screen are relative to the day of the run, so the images change from
  one run to the next.
* **Look at every image before committing it.**
