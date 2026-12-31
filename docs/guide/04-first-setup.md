# 4. First setup (administrator)

> * **You will need:** the app installed ([step 3](03-install-the-app.md)), the NAS and the Pi running.
> * **Result:** the app signed in and connected to FileBrowser, the NAS, the Pi and the wake service.
> * **Time:** about 30 minutes.

The sections follow the order of the screens.

## 4.1 Before you start

Have ready:

* the Tailscale address (`100.x.y.z`) or MagicDNS name of the NAS and of the Pi;
* the FileBrowser address and administrator account ([step 1](01-nas.md#110-filebrowser-in-docker));
* the wake service address and token ([step 2](02-raspberry-pi.md#28-wake-service));
* your SSH user names on both machines.

✅ Check: the FileBrowser web page opens from the device that runs the app.

## 4.2 Tailscale on this device

*Why: nothing of your server is reachable without it.*

Install Tailscale on the device that runs the app and sign in to the same tailnet as the NAS and the Pi. In the app you can use either the `100.x.y.z` address or the MagicDNS name (`my-nas.your-tailnet.ts.net`).

✅ Check: Tailscale shows as connected, and lists the NAS and the Pi.

## 4.3 Sign in

*Why: the server decides who you are: administrators get the NAS tools, family members get their cloud.*

The first screen, *Welcome to CeleauCloud*, holds two cards. A sun / moon button at the top switches the theme.

1. **Wake service (optional)**: *Wake service address* (for example `http://100.x.y.z:8787`) and *Wake service token*, then *Save*. *Test* tells whether the server is on. With it, a sleeping server can be woken before signing in (*Wake up server*). *Skip* if you have none.
2. **FileBrowser server**: *Server URL* (`https://my-nas.your-tailnet.ts.net` or `http://100.x.y.z:8080`), *Username*, *Password*, then *Save*. *Test connection* shows the role and personal folder of the account.

Sign in with an **administrator** account whose scope is the root. A family member can instead press **Import a settings file** ([step 5](05-family.md#57-a-members-first-sign-in)).

✅ Check: *Test connection* answers *Connection successful* with *Role: administrator*.

## 4.4 Protect the account (App Lock)

*Why: for an administrator, the lock also encrypts the SSH settings.*

Right after signing in, the app asks **Protect this account?** Choose *Set up*, then *PIN* (4 to 12 digits) or *Password* (6 characters at least), type it twice and *Turn on*. *No PIN* refuses; you can turn it on later in *Settings*, section *App Lock*.

The lock belongs to this account on this device only. Only a salted hash is stored, in secure storage.

✅ Check: close and reopen the app: it asks for your PIN or password.

## 4.5 SSH connections to the NAS and the Pi

*Why: the dashboard, power actions, SnapRAID and the consoles work over SSH.*

An administrator now gets the setup wizard, in five steps: *Welcome* (*Get started*), *NAS Server*, *Raspberry Pi*, *SnapRAID sync*, *Ready* (*Open the dashboard*). **Press *Save* before *Next*.** Everything can be skipped (*Skip setup*) and changed later from the Dashboard.

For the **NAS Server**, then the **Raspberry Pi**: *Tailscale IP or hostname*, *SSH username*, *SSH port*, then *Private key* or *Password*, *Save* and *Test connection*. Later, the same screen is at **Dashboard › ⋮ of the NAS or Raspberry Pi card › SSH connection**.

Key authentication is recommended:

* **Generate Ed25519** creates a new key pair on the device (secure random, OpenSSH format). The private key goes straight to secure storage; the dialog shows the public key with *Copy command* and *Copy public key* buttons, and a one-liner that installs it:
  ```bash
  umask 077; mkdir -p ~/.ssh && touch ~/.ssh/authorized_keys && chmod 700 ~/.ssh && chmod 600 ~/.ssh/authorized_keys && (grep -qxF 'ssh-ed25519 AAAA… celeaucloud-nas' ~/.ssh/authorized_keys || echo 'ssh-ed25519 AAAA… celeaucloud-nas' >> ~/.ssh/authorized_keys)
  ```
* **Install on device**: if the device still accepts passwords, choose *Password* authentication, save, then press *Install on device*: the app appends the public key to `authorized_keys` for you. Switch back to *Private key* afterwards.
* **Paste key / Import file**: use an existing private key (`id_ed25519`, RSA or ECDSA, OpenSSH or PEM format). Encrypted keys are supported: the passphrase is asked once and stored in secure storage.
* **Use Pi key / Use NAS key**: reuse the key of the other device.

To create a dedicated key on a computer instead:

```bash
ssh-keygen -t ed25519 -C celeaucloud -f ~/.ssh/celeaucloud
ssh-copy-id -i ~/.ssh/celeaucloud.pub nas-user@100.x.y.z     # once per device
# then import ~/.ssh/celeaucloud (the private file, not .pub) in the app
```

**Host keys:** the first successful connection records the server's host key fingerprint (`SHA256:…`, same format as `ssh-keygen -lf`). Later connections are refused if it changes, with an explicit warning. After a reinstall, use *Forget trusted host key*.

✅ Check: *Test connection* answers *Connection successful* for both devices, with *Private key* selected.

## 4.6 SnapRAID sync paths

*Why: the app reads the journal of the night script on the Pi.*

In the *SnapRAID sync* step (later: **Dashboard › ⋮ of the Raspberry Pi card › Sync script**), with absolute paths or `~/…`:

* *SnapRAID sync script*: for example `/usr/local/bin/night_sync.sh`;
* *Sync log file (night_sync.log)*: the `LOG_FILE` of [`night_sync.conf`](02-raspberry-pi.md#every-key-of-night_syncconf), **written the same way**;
* *Run the Pi script as root*: only if your script needs it;
* *Schedule lives in the root crontab*: if the job is in `sudo crontab -e`.

✅ Check: once the wizard is done, the *SnapRAID* page shows your sync log.

## 4.7 Root actions and sudo

*Why: the SSH user is not root.*

Reboot, shutdown, updates, SnapRAID and (optionally) Pi scripts and USB transfers run as root. For each device, choose **one** of:

* **Log in as root** (not recommended).
* **Store the sudo password** in the app (*Dashboard › ⋮ of the device › SSH connection › Set sudo password*). It is kept in secure storage and passed to `sudo -S` through the SSH channel's stdin, never on a command line and never logged.
* **Passwordless sudo** for the SSH user. The app wraps every root command in `sh -c '…'`, so the rule must allow it, for example `/etc/sudoers.d/celeaucloud` (edit with `sudo visudo -f /etc/sudoers.d/celeaucloud`):
  ```
  nas-user ALL=(ALL) NOPASSWD: ALL
  ```
  This grants full root to whoever holds the SSH key: protect the app with the App Lock.

Without any of these, root actions fail fast with `sudo: a password is required` instead of hanging. The Pi scripts have their own needs on the NAS: see [SSH user, key and sudo](01-nas.md#18-ssh-user-key-and-sudo).

✅ Check: the *SnapRAID* page shows *Never scrubbed* and *Oldest block checked* (it reads them as root), with no sudo error.

## 4.8 After the wizard

*Why: a few settings live on the page they belong to.*

| Where | What to set |
| --- | --- |
| **Settings › Server storage › Cloud folder on the NAS** | The folder FileBrowser serves (the left side of `:/srv` in its Docker configuration). Press *Detect*, then *Check and save*. Needed for USB drives and USB backup. |
| **SnapRAID › Configuration file** | *Check* shows which SnapRAID configuration the app uses; *Change* if it picked none or the wrong one. |
| **SnapRAID › Nightly sync schedule** | The cron job of the Pi, if you did not add it by hand. |
| **Dashboard › ⋮ of the NAS card › Commands & folders** | The express sync and update commands, running them as root, the USB pop-up. |
| **Dashboard**, *Auto shutdown* card | Delay and test mode, once [installed on the NAS](01-nas.md#112-automatic-shutdown). |
| **Family & quotas › New member** | One account per person ([step 5](05-family.md)). |

<p><img src="../screenshots/settings.png" alt="Settings of an administrator" width="700"></p>

✅ Check: the *Dashboard* shows both devices *Online*, with your disks.

## 4.9 Export and import settings

*Why: to set up another device without typing everything again.*

**Settings › Export & import** writes a `.celeaucloud` file encrypted with a passphrase of at least 10 characters (AES-256-GCM, key derived with PBKDF2-HMAC-SHA256, 600,000 iterations). A lost passphrase cannot be recovered.

| Export | Contains |
|---|---|
| **Export Admin (full)** (administrators) | Every setting, SSH connections, keys and passwords, trusted host keys, FileBrowser account and password, wake service. Whoever opens it controls your servers. |
| **Export Family profile** | Only the FileBrowser address, the member's user name, the wake service address and token, and display preferences. Never SSH data nor administrator credentials. |

*Import* (also **Import a settings file** on the sign-in screen) shows a summary before anything changes. On Windows, with the installer, a double-click on the file opens the app, which asks for the passphrase and shows the same summary. The App Lock is not exported. A file exported by version 3.1.1 or earlier ends with `.celeau`: on a computer, rename it to `.celeaucloud` first. Note that the wake token in a family profile lets its holder wake the server.

✅ Check: the app says *Settings exported*, and the `.celeaucloud` file is where you saved it.

## 4.10 SSH settings and accounts

Each administrator account keeps its own SSH settings on the device, encrypted with its App Lock (without a lock, only the secure storage of the system protects them; turning the lock off says so first). Removing the FileBrowser server asks what to do with them: delete them too (default), or keep them encrypted, which needs the PIN or password and keeps the App Lock of that account for its next sign-in.

> **Upgrading from 2.x:** if CeleauCloud used a non-administrator FileBrowser account, you now get the Standard role. Sign in with an administrator account to get the NAS tools back: the SSH settings already on the device are given to the first administrator who signs in.

---

[← Previous step: 3. Install the app](03-install-the-app.md) · [Guide index](README.md) · [Next step: 5. Add the family →](05-family.md)
