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
