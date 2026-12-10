# CeleauCloud — project notes for AI assistants and contributors

Flutter app (Android, iOS unsigned, Windows, macOS, Linux) built by GitHub
Actions. It administers a personal NAS (OpenMediaVault) and its Raspberry Pi
companion over SSH, and serves the NAS files through FileBrowser v2.63.23.
Everything goes through Tailscale.

## Absolute rules

1. **No personal data** in code, tests, docs or commits: no real IP, host name,
   MAC address, user name, password, token or key. Everything is entered in the
   app. Fixtures use only loopback, `100.x.y.z`, Tailscale range boundaries,
   RFC 5737 documentation addresses and `example` names. (The licence contact
   already in the repository stays.) Check the staged diff before every commit.
2. **Never connect to the real Pi, NAS or FileBrowser** and never run SSH
   commands from a development session. Only this repository is modified.
3. Work on a feature branch, one commit per feature, messages in English; merge
   into `main` and release only when everything is done.
4. **UI in English only.** Strict monochrome: only
   `#FAFAFA` and `#222222` and mixes of them (never pure white or black),
   theme switchable in Settings,
   responsive on phones and desktop. New screens, including manual instructions
   (iOS...), look like the rest of the app.
5. **Keep existing behaviour**: App Lock (PIN or password) at launch; shutting
   down the Pi requires typing exactly `SHUTDOWN PI`.
6. **Priorities**: data safety > features > ergonomics > code elegance.
7. No LAN detection: the network is Tailscale only.

## Architecture

```
lib/
├── main.dart, app.dart
├── core/          constants, theme, utils (shell quoting, formats), widgets
├── data/          models + storage (SecureStore, HostKeyStore, LogFileStore)
├── services/
│   ├── cloud/        CloudBackend interface and its errors
│   ├── filebrowser/  FileBrowser implementation, models, thumbnails, media proxy
│   ├── ssh/ cron/ stats/ usb/ security/ logging/   administration
│   └── family/ trash/ wake/ backup/ parity/ health/ update/ config/
├── providers/     Riverpod providers
└── features/      UI, one folder per area (cloud/, control/, dashboard/...)
test/              unit and widget tests (fakes in test/fakes/)
scripts/           bootstrap (generates platform folders), iOS Info.plist
```

* State: `flutter_riverpod` 3 (`Notifier` / `AsyncNotifier`, no code
  generation). `retry: (_, _) => null` — failures are never retried in a loop.
* UI: import `package:material_ui/material_ui.dart`, **not**
  `flutter/material.dart`. Reuse `core/widgets` (SectionCard, PageScaffold,
  PageBody, EmptyState, InfoBanner, dialogs).
* **All file server calls go through `CloudBackend`.** Only
  `services/filebrowser/` knows FileBrowser URLs and JSON.
* Services have no Flutter widget imports and are unit tested with fakes.
* Secrets only in `SecureStore`; other preferences in `shared_preferences`.
* Every log message goes through `LogSanitizer`; never log a secret.
* SSH is for administrators only (guard in `SshService`). Never make a
  standard-user feature depend on SSH.
* Errors shown to users go through `describeError`.

## FileBrowser v2.63.23 facts (read in its source; the project is archived)

* Auth: `POST /api/login` returns a JWT, sent as `X-Auth`. Bad login: 403.
  Expired token: 401. `POST /api/renew`. `GET /health` needs no auth.
* The account is `GET /api/users/{id}` (self or admin), id in the JWT claims.
* Account changes need `current_password` (password of the acting user).
  Minimum password length: 12 by default.
* `PATCH /api/resources/<from>?action=rename|copy&destination=`: destination is
  decoded **twice**. 409 if it exists and `override` is not `true`.
* TUS `/api/tus/<path>` (POST, HEAD, PATCH, DELETE) writes straight to the
  target path. An upload idle for 3 minutes is deleted; after a server restart
  it is forgotten and the partial file stays.
* `GET /api/resources/recursive/<dir>`: flat list with full paths and sizes.
* No quotas, no recursive folder size. Symlinks leaving a scope are refused.
* Rules: evaluated in order, last match wins, whole path segments, default
  allow, a `/` rule matches everything.
* Previews exist for images only.

## Documentation

* `README.md`: the app (presentation, install, configuration, use).
* `docs/NAS.md`, `docs/RASPBERRY-PI.md`: server setup, step by step. A change in
  `server/` (file, configuration key, HTTP contract, log line) goes there too.
* `docs/BUILDING.md`: build, CI, release. `SECURITY.md`: security model.
* In-app messages that point to the documentation name the file (for example
  `docs/NAS.md`).
* Example values only (rule 1), and only commands, paths and interface labels
  that exist in the code.

## Commands

```bash
flutter pub get
flutter analyze        # must stay clean
flutter test
bash scripts/bootstrap.sh <platforms>   # platform folders are not committed
```

`flutter pub get` / `analyze` rewrite `analysis_options.yaml` and create
`linux/flutter/generated_*`: never commit those. `pubspec.lock` is not tracked.
