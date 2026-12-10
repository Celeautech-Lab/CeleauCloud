# Security

CeleauCloud administers one person's home server. This page says what it relies
on, what it does not protect against, and how to report a problem.

## Reporting a problem

Write to **celeautech.contact@gmail.com** (the contact of the [licence](LICENSE)).
Please do not open a public issue for a vulnerability. Describe what you saw and
how to reproduce it, **without real addresses, tokens or files**: use made-up values.

## Read this first: FileBrowser is archived

The file server the app talks to, **FileBrowser v2.63.23, is archived by its
authors and will get no more fixes**, security fixes included. Treat it as a
program with unknown future vulnerabilities:

* **never expose it to the internet** (no port forward, no public reverse proxy,
  no Funnel / public tunnel);
* reach it only through **Tailscale**, bound to the NAS's Tailscale address or to
  loopback with `tailscale serve`;
* the same goes for SSH on the NAS and the Pi, and for the wake service (it
  listens on the Pi's Tailscale address only).

## What the app does

* No telemetry, no analytics, no account on any server of ours.
* Connection details, keys and passwords are entered in the app and kept in the
  system keychain / keystore. The repository contains none (no address, host
  name, user name, MAC, token or disk identifier); the examples in `server/` use
  made-up values.
* SSH host keys are recorded at the first connection and refused if they change.
* SSH is for administrators only; members never need it.
* App Lock (PIN or password) at launch; shutting down the Pi needs the exact
  phrase `SHUTDOWN PI`; forcing a SnapRAID sync needs `FORCE`; mirroring
  deletions to a USB backup needs `MIRROR`.
* No secret goes to the logs (every message is sanitised).
* Members' files are isolated by FileBrowser rules **and** by the app, which
  never shows another member's folder, the administrator included.

How to set up the server side this way: [NAS guide](docs/guide/01-nas.md) and
[Raspberry Pi guide](docs/guide/02-raspberry-pi.md).

## Security model in detail

* **SSH settings belong to one account.** Addresses, user names, keys, passwords
  and trusted host keys are stored per account (server address + user name) and
  loaded only while that account is signed in as an administrator. A member
  signing in on the same device neither sees nor erases them. When the account
  has an App Lock, they are encrypted with AES-256-GCM under a key derived from
  its PIN or password (PBKDF2-HMAC-SHA256, separate salt); without a lock they
  rely on the secure storage of the system. They are erased only when that same
  account is no longer an administrator on the server, or by *Reset app*. A
  short PIN resists a stolen copy of the storage poorly: use a password if that
  matters. Changing the server address makes a different account: the settings
  stay under the old address.
* **No secrets in code or in shared_preferences.** SSH settings (with their
  private keys, passphrases, SSH and sudo passwords), the FileBrowser username
  and password, the wake service token, the last role confirmed by the server
  and the App Lock hash live only in `flutter_secure_storage`: Android Keystore,
  iOS / macOS Keychain (iOS: *this device only*, never synced or restored
  elsewhere), Windows Credential Manager (DPAPI), Linux Secret Service (GNOME
  Keyring / KWallet). Non-sensitive preferences (theme, paths, URLs) are in
  `shared_preferences`.
* **Roles** come from the server. SSH tools are refused to non-administrator
  accounts. When the server cannot be reached, the last role it confirmed for
  that very server and account is used.
* **FileBrowser session**: the JWT returned by `/api/login` is kept in memory
  only (never written to disk, never put in a URL), sent in the `X-Auth` header,
  renewed with `/api/renew` before it expires, and dropped when the settings
  change. A wrong password is reported once, without retry loops. A URL that
  embeds credentials (a user name and password before an `@`) is refused.
* **Preview cache**: thumbnails live in the app's private cache folder, under
  SHA-256 names (no file names or paths on disk), capped at 200 MB (oldest
  first), never backed up, cleared when the server or account changes and from
  *Settings › Connections › FileBrowser › Clear cache*.
* **App Lock**: PIN (4–12 digits) or password, **one per account** (server
  address + user name) on each device, stored as PBKDF2-HMAC-SHA256 (120,000
  iterations, random 16-byte salt). At launch the lock of the last signed-in
  account is asked before any SSH connection is opened; signing in to another
  account asks for its own, or offers to create one. Signing out keeps it;
  removing the account from the device (*FileBrowser > Remove*) deletes it (its
  SSH settings stay, no longer encrypted, until the same account signs in again
  or the app is reset). Optional re-lock after one minute in the background;
  progressive delay after 5 wrong attempts. *Forgot?* only offers a full reset
  of the app's data.
* **Host key pinning** (trust on first use) with a clear refusal when the key
  changes.
* **Shell safety**: every path or name sent to the server is single-quoted; sudo
  commands start with `exec </dev/null` so the password line can never reach the
  actual command.
* **Logs**: messages never include secrets (no password, passphrase, key, PIN,
  token or user-defined command is ever logged), and a sanitizer additionally
  redacts anything that looks like a private key, `password=…`, a JSON password
  field, URL credentials, bearer tokens, JWTs (`eyJ…`), `X-Auth` headers or a
  password piped into sudo before writing or exporting. Exported logs do contain
  host names, user names and file paths: review them before sharing.
* **Network**: only SSH, the FileBrowser and wake service addresses you
  configured, the GitHub update check, and a loopback-only HTTP proxy for media
  playback: the player never sees the JWT (FileBrowser only accepts it in a
  header), each file gets a random URL under a random per-session token, and the
  socket listens on `127.0.0.1` only. The app warns when a server URL is plain
  `http://` outside Tailscale. No analytics, no crash reporting.
* **No copies left behind**: on Android and iOS, files picked with the system
  picker (an imported private key, uploads) are copied to the app cache by
  `file_picker`; the app deletes those copies as soon as they are read or
  uploaded. Mobile downloads go through a temporary private file that is deleted
  once saved. Files you *open* or *share* stay in the app's temporary folder
  until the next start, so the other application can read them.
* **No cloud backup**: Android Auto Backup and device-to-device transfer are
  disabled (`allowBackup="false"` + data extraction rules), so connection
  settings and logs never leave the device. On Linux the app data folder is
  restricted to the user (`chmod 700`).
* **Secret inputs**: password, passphrase, PIN and pasted-key fields disable
  keyboard suggestions and keyboard learning. Editable commands refuse inline
  passwords (`echo … | sudo -S`, `sshpass`, `--password=`): use the secure *sudo
  password* field instead.
* **CI supply chain**: GitHub Actions are pinned to commit SHAs and the token is
  read-only (write access, and attestation, only in the release job of tags).
  The only repository secrets are the optional Android signing key.
* **Platform permissions**: macOS sandbox entitlements for network
  client/server (SSH and FileBrowser, local media proxy), user-selected files
  and Downloads. iOS asks for photo library access (uploads, phone backup) and
  local network access. Android asks for photo access only when phone backup is
  enabled, and for permission to install an update only when you press
  *Install*.
* **Downloads**: the release files are not signed by Apple or Microsoft. They
  come with checksums and build provenance attestations: see
  [Verify your download](docs/guide/03-install-the-app.md#32-verify-your-download).

## What it does not protect against

* Someone who owns the NAS (root there reads every file; there is no
  encryption at rest by the app). The isolation of members is a rule of the app
  and of FileBrowser, not cryptography.
* A compromised device that is signed in as an administrator.
* A vulnerability in FileBrowser 2.63.23 itself, which is why it must stay on
  Tailscale.
* Backups are only as safe as the drive you leave plugged in: keep one drive
  off site or at least unplugged.

## Supported versions

Only the latest release (`v3.x`) gets fixes.
