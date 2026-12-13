# 1. The NAS

> * **You will need:** the PC and disks of [step 0](00-prerequisites.md#02-hardware), a Tailscale account, and a backup of any file already on those disks.
> * **Result:** a NAS with parity, a cloud folder served by FileBrowser on your tailnet, that can be woken and turns itself off.
> * **Time:** half a day, not counting the first parity sync.

> **For experienced self-hosters.** This guide assumes you know what a command does before you type it, and that you **keep a backup of your files elsewhere**: parity is not a backup.
>
> **Every value here is an example.** Replace `nas-user`, `100.x.y.z`, `AA:BB:CC:DD:EE:FF`, `<uuid>`, `enp3s0` and the paths with yours, and never commit your real ones.

> **OpenMediaVault rule.** What OMV manages (network, SSH, disks, file systems, shares, SnapRAID, mergerfs) is configured **in the OMV web interface**. A configuration file edited by hand is overwritten by OMV. This guide gives no OMV screen labels it cannot guarantee for your version: see the [OMV documentation](https://docs.openmediavault.org/) and the [omv-extras wiki](https://wiki.omv-extras.org/).

All commands of this page are typed **on the NAS**, unless said otherwise.

## 1.1 Hardware and BIOS

*Why: the NAS must be able to start without anyone pressing its button.*

* A PC-type machine that can stay off most of the day and be woken over the network.
* A system drive, and for the data **at least 2 data disks + 1 parity disk** (recommended). The parity disk must be at least as large as the largest data disk.
* **Wired Ethernet**, on the same local network as the Raspberry Pi: Wake-on-LAN does not go through Tailscale.
* In the BIOS/UEFI: enable **Wake-on-LAN** (the name varies: *Wake on LAN*, *Power on by PCI-E*…). The Linux side is [section 1.11](#111-wake-on-lan).

✅ Check: the setting is saved in the BIOS/UEFI, and the machine is cabled to the router.

## 1.2 Operating system

*Why: OpenMediaVault gives a web interface for disks, SnapRAID and mergerfs.*

Install [OpenMediaVault](https://www.openmediavault.org/) (recommended: the app understands its SnapRAID and mergerfs plugins) or a plain Debian with the same tools. For the plugins used below (SnapRAID, mergerfs, Compose) on OMV, add [omv-extras](https://wiki.omv-extras.org/).

✅ Check: the machine boots, and you can log in (OMV web interface, or a Debian shell).

## 1.3 Disks and file systems

*Why: one file system per disk keeps every disk readable on its own.*

Create one file system per disk (ext4 is a common choice) and mount them (in OMV: through its file system pages, so that each one gets a stable `/srv/dev-disk-by-uuid-<uuid>` path). Always refer to disks by UUID: `sda`, `sdb`… can change between boots.

✅ Check: `df -h` lists every data disk and the parity disk, each mounted on its own path.

## 1.4 SnapRAID

*Why: parity rebuilds the files of a disk that fails.*

[SnapRAID](https://www.snapraid.it/manual) computes parity **on demand**: a file added after the last `sync` is **not protected** until the next one.

* **OMV**: install the SnapRAID plugin (`openmediavault-snapraid`), declare the data disks, the parity disk and the content files (keep several copies, on different disks), then apply.
* **Debian**: `sudo apt install snapraid` and write `/etc/snapraid.conf` as the SnapRAID manual describes.

Run a first sync (from OMV, or `sudo snapraid -c <config> sync`).

✅ Check: `sudo snapraid -c <config> status` reports no error.

### Which configuration file the app uses

OMV does not write `/etc/snapraid.conf`, so every SnapRAID command of the app passes `-c <file>`:

1. the file you chose in the app (*SnapRAID › Configuration file*), if you chose one;
2. otherwise `/etc/snapraid.conf` if it exists;
3. otherwise the file of `/etc/snapraid/*.conf`, which is where the OMV plugin writes it (a link such as `array1.conf` and the file it points to count as one);
4. if several real files remain, the only `omv-snapraid-*.conf` is used, else you have to choose.

Find yours with `ls -l /etc/snapraid.conf /etc/snapraid/ 2>/dev/null`: you will need its full path on the Pi.

A custom *Express sync* command that names its own script, or already has `-c`, runs unchanged.

### One scheduler only

The nightly sync is run by the [Raspberry Pi](02-raspberry-pi.md#26-night-sync-script), which can wake the NAS. Do not also schedule one in OMV: two syncs at the same time make one of them fail.

✅ Check: no SnapRAID job is scheduled on the NAS itself.

### The FileBrowser database and SnapRAID

Skip this if the [FileBrowser stack](#110-filebrowser-in-docker) lives on the system drive, outside the array.

When its folder is on a SnapRAID **data disk**, `database/filebrowser.db` changes whenever someone logs in or a setting changes. A file that changed since the last sync has no valid parity, and it also weakens the recovery of the **other** disks' blocks that share its parity. A scrub reports it as a *file error* (`snapraid -c <config> diff` lists it as `update`). So exclude the database folder, and protect it with dated copies instead (below).

**Exclude it.** With OMV: *Services › SnapRAID › Rules*, add a rule:

* *Rule*: the folder from the root of the data disk, with a slash at both ends, for example `/docker/filebrowser/database/`;
* *Prepend*: **unchecked** when the rule already starts with `/`. Checked, it adds a second one: `//docker/…` is refused by SnapRAID (*Invalid 'exclude' specification*) and **every** sync fails until it is fixed;
* *Type*: *Exclusion*.

Save, then **apply** the pending changes: OMV writes the configuration file only then. Do not edit the file by hand, OMV rewrites it. On Debian, add `exclude /docker/filebrowser/database/` to `/etc/snapraid.conf`.

```bash
grep -n exclude <config>
sudo snapraid -c <config> diff      # expected: "remove …/filebrowser.db" and nothing else
sudo snapraid -c <config> sync
```

✅ Check: `grep` shows the rule with a single leading `/`, and `snapraid diff` then says *No differences*.

**Back it up before every night sync.** [`snapraid_db_backup.sh`](../../server/nas/snapraid_db_backup.sh) wraps `snapraid`: before a `sync`, it stops the container for a few seconds (the database must not be written while it is copied), copies the database to a dated file, starts the container again, then runs `snapraid` with the same arguments. Any other command (`scrub`, `status`…) goes straight through. The copies never change once written, so the sync that follows protects them. A failed copy never blocks the sync: it writes a `db backup ERROR (…)` line to the night journal.

Copy `server/nas/` to the NAS as in [1.12](#112-automatic-shutdown), then on the NAS:

```bash
cd ~/celeau-nas
sudo install -m 755 snapraid_db_backup.sh /usr/local/sbin/celeau-snapraid
sudo install -d -m 755 /etc/celeau
sudo install -m 644 db_backup.conf.example /etc/celeau/db_backup.conf
sudo nano /etc/celeau/db_backup.conf         # DB_FILE, BACKUP_DIR, CONTAINER, SNAPRAID_BIN
```

`BACKUP_DIR` must be on a disk of the array and **not** under the excluded folder, for example `/docker/filebrowser/backup/` next to it. `KEEP` copies are kept (14 by default). The script and its configuration run as root: keep both owned by root and writable by root only.

Then make the night script use it: on the Pi, set [`SNAPRAID_CMD`](02-raspberry-pi.md#every-key-of-night_syncconf) to `sudo -n /usr/local/sbin/celeau-snapraid` (add the [`NOPASSWD` rule](#sudo) for it), or to `/usr/local/sbin/celeau-snapraid` if `NAS_SSH` logs in as `root`.

```bash
sudo /usr/local/sbin/celeau-snapraid -c <config> sync
sudo ls -l /srv/…/docker/filebrowser/backup/     # your BACKUP_DIR
sudo docker ps --format '{{.Names}} {{.Status}}'
```

✅ Check: the output starts with `db backup done: …`, the copy has the size of the database, and the container is `Up` again. After the next night, the journal shows `db backup done` just before `sync OK`.

Express Sync and *Start sync* in the app run `snapraid` directly: they make no copy, which is fine, as the night sync does. To restore a copy, see [7.5](07-maintenance.md#75-filebrowser).

## 1.5 mergerfs pool

*Why: the family sees one big folder instead of several disks.*

[mergerfs](https://trapexit.github.io/mergerfs/) shows the data disks as one folder. It is optional, and recommended with more than one data disk.

* **OMV**: install the mergerfs plugin (`openmediavault-mergerfs`) and create a pool of the **data disks only** (never the parity disk). The pool appears under `/srv/mergerfs/<pool-name>`.
* **Create policy** (which disk gets a new file): this project does not depend on a particular one. Read the [policy documentation](https://trapexit.github.io/mergerfs/) before choosing; in particular, *path preserving* policies (`ep…`) only create files on disks that already hold the parent folder.

**The cloud folder must be on the pool, never on one of its disks** (a *branch*). A container that serves a branch only sees that disk and its size: uploads fill one disk, quotas are computed on the wrong capacity, and the app refuses a cloud folder that lies on a branch of the pool for USB imports.

✅ Check: `df -h /srv/mergerfs/<pool-name>` shows a size close to the sum of the data disks.

## 1.6 The cloud folder

*Why: FileBrowser must see this folder and nothing else.*

One folder, on the pool, that FileBrowser serves and nothing else needs, for example:

```
/srv/mergerfs/pool/cloud                     with mergerfs
/srv/dev-disk-by-uuid-<uuid>/cloud           with a single data disk
```

Create it (as an OMV shared folder if you wish) and note two things:

* its **full path** (`<cloud folder>` below);
* the **numeric user and group** that own it, which FileBrowser will run as: `id -u <user>` and `id -g <user>`. Use an unprivileged user (on OMV, the `users` group is usually GID `100`).

```bash
sudo chown <uid>:<gid> <cloud folder>
```

The app creates `Family/`, `users/` and `.celeau-admin/` inside it ([roles and folders](05-family.md#51-roles-and-folders)).

✅ Check: `ls -ldn <cloud folder>` shows your `<uid>` and `<gid>`.

## 1.7 Tailscale

*Why: it is the only way in, from home or away.*

Create a tailnet (a free personal plan exists) at <https://login.tailscale.com>, then on the NAS:

```bash
curl -fsSL https://tailscale.com/install.sh | sh
sudo tailscale up
tailscale ip -4          # note the 100.x.y.z address
```

* In the admin console, **disable key expiry** for the NAS (and the Pi), otherwise they drop off the tailnet every 180 days ([key expiry](https://tailscale.com/kb/1028/key-expiry)).
* Enable [MagicDNS](https://tailscale.com/kb/1081/magicdns) and [HTTPS certificates](https://tailscale.com/kb/1153/enabling-https) if you will use `tailscale serve` (recommended, [section 1.10](#110-filebrowser-in-docker)).
* Tailscale SSH is not required: the app uses the normal OpenSSH server through the tailnet (if you enabled Tailscale SSH, it also works as long as it accepts your key).

✅ Check: `tailscale status` lists the NAS.

## 1.8 SSH user, key and sudo

*Why: the administrator app and the Pi act on the NAS over SSH.*

### SSH

* **OMV**: *Services › SSH*: enabled, with *Public key authentication* on. The user must belong to the **`_ssh`** group (*Users › Users › edit › Groups*).
* **Debian**: `sudo apt install openssh-server`.

Use a dedicated user (`nas-user` below). It needs a home folder for `~/.ssh/authorized_keys`, or, on OMV, register its public keys in the user's settings (see the OMV documentation).

✅ Check: from another device of the tailnet, `ssh nas-user@100.x.y.z` opens a session.

### Keys

Two keys must be accepted by `nas-user`. You install them later:

1. the **app's** (administrator devices), in [step 4](04-first-setup.md#45-ssh-connections-to-the-nas-and-the-pi);
2. the **Pi's** (night sync and Express Sync), in [step 2](02-raspberry-pi.md#24-ssh-key-from-the-pi-to-the-nas).

### sudo

Two independent needs.

**The app** runs reboot, shutdown, updates, SnapRAID, health checks and USB work as root, wrapped in `sh -c '…'`. Either store the sudo password in the app, or allow passwordless sudo for everything ([details and consequences](04-first-setup.md#47-root-actions-and-sudo)):

```
nas-user ALL=(ALL) NOPASSWD: ALL
```

**The Pi scripts** use `sudo -n` (they cannot type a password), so each command they run needs a `NOPASSWD` rule. If you did not allow everything above, add only what you use, with `sudo visudo -f /etc/sudoers.d/celeaucloud-pi`:

```
# night sync and Express Sync
nas-user ALL=(root) NOPASSWD: /usr/bin/snapraid
# only with the database backup wrapper (section 1.4)
nas-user ALL=(root) NOPASSWD: /usr/local/sbin/celeau-snapraid
# only if SMART_DISKS is set in night_sync.conf
nas-user ALL=(root) NOPASSWD: /usr/sbin/smartctl
# only without the automatic shutdown (AUTOSHUTDOWN_INSTALLED="no")
nas-user ALL=(root) NOPASSWD: /usr/bin/systemctl poweroff
```

✅ Check: check the paths on your system with `command -v snapraid smartctl systemctl`, then, as `nas-user`, `sudo -n snapraid -c <config> status` runs without asking for a password.

## 1.9 Packages

*Why: disk health, USB drives and backups rely on them.*

```bash
sudo apt install smartmontools rsync exfatprogs ntfs-3g psmisc ethtool
```

| Package | Used for |
| --- | --- |
| `smartmontools` | disk health on the Dashboard and in the Alerts |
| `rsync` | USB backup, and progress during USB imports (`cp` is used without it) |
| `exfatprogs`, `ntfs-3g` | exFAT and NTFS USB drives |
| `psmisc` | `fuser`, for the package-lock check of the automatic shutdown |
| `ethtool` | Wake-on-LAN |

USB drives need nothing mounted by hand: the app [mounts them itself](06-everyday-use.md#610-usb-drives).

✅ Check: `sudo sh -c 'command -v smartctl rsync fuser ethtool'` prints four paths.

## 1.10 FileBrowser in Docker

*Why: it serves the files the app shows.*

The *Cloud* tab talks to [FileBrowser](https://github.com/filebrowser/filebrowser) (`filebrowser/filebrowser`, Apache-2.0), a small web file manager. CeleauCloud uses its REST API; you can also keep using its web page.

> [!WARNING]
> **FileBrowser was archived on 2026-09-01: v2.63.23 is its last release and it receives no security fixes any more.** Its README lists known issue classes that will never be fixed (command execution / hooks, and JWT sessions that cannot be revoked). CeleauCloud therefore expects it to be reachable **only inside your tailnet**: never forward its port on your router, never use Tailscale *Funnel* for it, keep the command runner disabled, and give every person their own account.

### Run the container

Use the Compose plugin of OMV (omv-extras), or plain [Docker Compose](https://docs.docker.com/compose/) on Debian. Create a folder for the stack (for example on the system drive) with this `compose.yaml`, replacing the data path and the user / group IDs:

```yaml
services:
  filebrowser:
    image: filebrowser/filebrowser:v2.63.23   # last release: pin it
    container_name: filebrowser
    # Unprivileged NAS user that owns the cloud folder (`id -u` / `id -g`).
    user: "1000:100"
    ports:
      # Loopback only: published to the tailnet by `tailscale serve`.
      - "127.0.0.1:8080:80"
    volumes:
      # ONLY the folder CeleauCloud may see (not / and not the whole disk).
      - /srv/mergerfs/pool/cloud:/srv
      - ./database:/database
      - ./config:/config
    environment:
      FB_TOKEN_EXPIRATION_TIME: "1h"   # short sessions; CeleauCloud renews them
      FB_DISABLE_EXEC: "true"          # command runner off (already the default)
    security_opt:
      - no-new-privileges:true
    cap_drop: [ALL]
    restart: unless-stopped
```

```bash
mkdir -p database config && sudo chown 1000:100 database config   # same IDs as `user:`
docker compose up -d
docker logs filebrowser    # shows the generated password of the "admin" user (once)
```

If you put this folder on a SnapRAID data disk rather than on the system drive, exclude its `database` folder from SnapRAID and back it up as described in [The FileBrowser database and SnapRAID](#the-filebrowser-database-and-snapraid).

Keep the word `filebrowser` in the image or container name: the app finds the cloud folder (*Detect*) by looking for it and reading what is mounted on `/srv`.

FileBrowser resizes JPEG, PNG, BMP and TIFF pictures itself (256 px thumbnails for the grid, 1080 px previews for the viewer; *Original* in the viewer loads the full file). Other formats (GIF, WebP…) are sent as they are, so very large ones show an icon instead of a thumbnail. Keep thumbnails enabled: do not set `FB_DISABLE_THUMBNAILS`.

✅ Check: `docker ps` shows the `filebrowser` container as `Up`.

### Reach it through Tailscale

**Recommended: HTTPS with [`tailscale serve`](https://tailscale.com/kb/1242/tailscale-serve).** With MagicDNS and HTTPS certificates enabled, on the NAS:

```bash
sudo tailscale serve --bg 8080
tailscale serve status
```

FileBrowser is then available, inside your tailnet only, at `https://<nas-name>.<tailnet-name>.ts.net`. Use that URL in the app.

*Alternative: plain HTTP on the Tailscale address.* Publish the port on the NAS Tailscale address instead of loopback (`"100.x.y.z:8080:80"`) and use `http://100.x.y.z:8080`. Traffic is still encrypted by WireGuard between your devices, but the container fails to start if Tailscale is not up yet. CeleauCloud warns you if a plain `http://` URL points outside Tailscale (for example a LAN address), because the password would then travel unencrypted.

✅ Check: the FileBrowser login page opens from another device of the tailnet, and not from a device outside it.

### Create the accounts

1. Open the URL in a browser and log in as `admin` with the password from `docker logs`. Change it immediately (*Settings › Profile* of FileBrowser; at least 12 characters).
2. In CeleauCloud ([step 4](04-first-setup.md)), sign in with an **administrator** account whose scope is the root (the `admin` account, or another administrator). This unlocks the NAS tools.
3. Create every other person from the app ([step 5](05-family.md)). Do not create family accounts by hand: the app sets the server rules that keep them apart and checks them.

✅ Check: you can log in to the web page with the new `admin` password.

### After a reboot

The container must start **after** the pool is mounted, otherwise it serves an empty folder. This repository ships no unit for that. After a reboot, open FileBrowser and check that your files are there. If they are not, `docker restart filebrowser` fixes it once; for a lasting fix, make the Docker service wait for the mount (the systemd directive `RequiresMountsFor=` in a drop-in of `docker.service`), in the way that suits your OMV version.

✅ Check: after `sudo reboot`, the web page still shows your files and the size of the pool.

## 1.11 Wake-on-LAN

*Why: it lets the Pi start the NAS.*

Enabled in the BIOS/UEFI ([section 1.1](#11-hardware-and-bios)), it must also be enabled on the network card, **and stay enabled after a reboot**.

```bash
ip link                               # interface name (here enp3s0) and MAC address
sudo ethtool -s enp3s0 wol g          # enable now
sudo ethtool enp3s0 | grep Wake-on    # "Wake-on: g"
```

The `ethtool` setting alone can be lost at the next boot. On **OMV**, tick *Wake-on-LAN* on the interface (*Network › Interfaces › edit*). On plain **Debian**, make it persistent with your network configuration ([Debian wiki](https://wiki.debian.org/WakeOnLan)).

Note the **MAC address**: the Pi needs it. Test once the Pi is set up: power the NAS off, then `wakeonlan AA:BB:CC:DD:EE:FF` from the Pi.

✅ Check: after a reboot, `sudo ethtool enp3s0 | grep Wake-on` still shows `Wake-on: g`.

## 1.12 Automatic shutdown

*Why: the NAS only uses power while someone needs it.*

Members can wake the NAS but cannot turn it off. This script, run every minute by a systemd timer, powers the NAS off once it has been idle for **20 minutes** (adjustable), whether or not any app is open. Files: [`server/nas/`](../../server/nas/).

### When is the NAS idle?

Only when **all** of this holds, at every check, for the whole delay:

* average network traffic below `NET_THRESHOLD_KBPS`;
* no process of `BUSY_PROCESSES` running (a waiting `rsync --daemon` does not count);
* no package manager lock held;
* no open SSH connection on `SSH_PORT`;
* no keep-awake file: `sudo touch /run/celeau-keepawake` blocks the shutdown until you remove it or reboot;
* **no member signals a transfer** (`ACTIVITY_ROOT`).

If a check cannot be made, the NAS stays on (except the transfer signal). After a boot the count starts from zero, so the nightly sync has the whole delay to connect, and it keeps the NAS on while its SSH session or `snapraid` runs.

### Install

Copy the folder to the NAS (**on your computer**, from a clone of this repository):

```bash
scp -r server/nas nas-user@100.x.y.z:celeau-nas
```

Then on the NAS:

```bash
cd ~/celeau-nas
sudo install -m 755 celeau-autoshutdown.sh /usr/local/sbin/celeau-autoshutdown
sudo install -d -m 755 /etc/celeau
sudo install -m 644 autoshutdown.conf.example /etc/celeau/autoshutdown.conf
sudo install -m 644 celeau-autoshutdown.service celeau-autoshutdown.timer /etc/systemd/system/
sudo nano /etc/celeau/autoshutdown.conf        # set DRY_RUN=1 and ACTIVITY_ROOT first
sudo systemctl daemon-reload
sudo systemctl enable --now celeau-autoshutdown.timer
```

It needs `ps` and `ss` (installed on Debian / OMV); `fuser` (package `psmisc`) adds the lock check.

✅ Check: `systemctl status celeau-autoshutdown.timer` shows the timer as active.

### Test it before trusting it

With `DRY_RUN=1`, it only writes what it would do:

```bash
cat /run/celeau-autoshutdown/status        # after a couple of minutes
journalctl -u celeau-autoshutdown -f       # "(dry run, not powering off)"
```

Leave a transfer running, open an SSH session, and check that the reasons show up. Then set `DRY_RUN=0` (in the file, or in the app).

✅ Check: the status file names your SSH session as a reason to stay on.

### Configuration keys

`/etc/celeau/autoshutdown.conf`, one `KEY=value` per line, read and never executed. A missing key keeps its default; a number that is not a number is ignored.

| Key | Default | Meaning |
| --- | --- | --- |
| `ENABLED` | `1` | `1` on, `0` off. Changed by the app. |
| `IDLE_MINUTES` | `20` | Idle time before powering off. Changed by the app (5 to 720). |
| `NET_THRESHOLD_KBPS` | `20` | Average traffic (KiB/s, received + sent) from which the NAS counts as used. |
| `SSH_PORT` | `22` | An open connection to this port keeps the NAS on. Tailscale SSH sessions do not go through `sshd` and are not seen. |
| `BUSY_PROCESSES` | `snapraid rsync cp mv apt apt-get aptitude dpkg` | The NAS stays on while one of these runs. |
| `NET_INTERFACES` | empty | Empty: every physical interface. Otherwise names, space separated. |
| `DRY_RUN` | `0` | `1`: only log, never power off. Changed by the app. |
| `ACTIVITY_ROOT` | empty | Folder(s) holding the accounts, for the transfer signal. See below. |
| `ACTIVITY_MAX_AGE` | `120` | Seconds during which a signal file counts as a running transfer. |

The example file contains example values: **change `ACTIVITY_ROOT`** to your own path.

### The transfer signal (`ACTIVITY_ROOT`)

While an app transfers files it rewrites `<account folder>/.celeau/activity.json` every 30 seconds (no file name inside, see [wake, power and automatic shutdown](06-everyday-use.md#67-wake-power-and-automatic-shutdown)). Any `<ACTIVITY_ROOT>/<account>/.celeau/activity.json` modified less than `ACTIVITY_MAX_AGE` seconds ago (the date the NAS gave the file, not the phone's clock) keeps the NAS on, with the reason `transfer:<account>`.

Set it to the `users` folder of the cloud folder. Several folders are separated by a colon; add the cloud folder itself, where an administrator without a folder under `users` keeps their signal:

```
ACTIVITY_ROOT="/srv/mergerfs/pool/cloud/users:/srv/mergerfs/pool/cloud"
```

**An absent key, a missing folder or an unreadable one is ignored**, so a wrong path never keeps the NAS on for ever (it also never protects a transfer: check the status file during an upload). A signal older than the limit, or dated in the future, is ignored too.

✅ Check (once the app is set up): during an upload, the status file shows `transfer:<account>`.

### The state file

`/run/celeau-autoshutdown/status`, read by the app:

```
state=busy                    disabled | busy | idle | poweroff
reasons=ssh transfer:example  what keeps it on
idle_minutes=20
remaining_seconds=1200
```

Reasons include `starting`, `network`, process names, `package-lock`, `ssh`, `keepawake`, `transfer:<account>`, and the `…-unreadable` forms when a check failed.

The script has its own tests: `bash server/nas/test_autoshutdown.sh` on a Linux machine.

## 1.13 Final checks

- [ ] `tailscale status` shows the NAS; key expiry is disabled.
- [ ] `ssh nas-user@100.x.y.z` works from another tailnet device.
- [ ] `sudo snapraid -c <config> status` reports no error.
- [ ] FileBrowser opens at its tailnet address and shows the pool's size, also after a reboot.
- [ ] Nothing is forwarded to the NAS on your router.
- [ ] `sudo ethtool <interface> | grep Wake-on` shows `g` after a reboot.
- [ ] `cat /run/celeau-autoshutdown/status` changes as expected.

Later, once the app is set up ([step 4](04-first-setup.md)):

- [ ] *Test connection* of the NAS, *SnapRAID › Configuration file › Check*, *Settings › Server storage › Cloud folder on the NAS › Detect*.

## 1.14 Troubleshooting

| Symptom | Fix |
| --- | --- |
| SSH: *permission denied* | The key is not in the user's `authorized_keys`, or on OMV the user is not in the `_ssh` group. |
| *sudo: a password is required* | A `NOPASSWD` rule is missing ([section 1.8](#18-ssh-user-key-and-sudo)). |
| SnapRAID: *Invalid 'exclude' specification '//…'* | A rule of *Services › SnapRAID › Rules* was saved with *Prepend* checked and a leading `/`: uncheck *Prepend* (or remove the `/`), save and apply. Every sync fails until then ([section 1.4](#the-filebrowser-database-and-snapraid)). |
| A scrub reports *file errors*, but no data or I/O error | A file changed since the last sync. `sudo snapraid -c <config> diff` lists it as `update`: the next sync fixes it. If it keeps changing (a database), exclude it ([section 1.4](#the-filebrowser-database-and-snapraid)). If `diff` does not list it, it is real corruption: `sudo snapraid -c <config> -e fix`, **before** any sync. |
| `db backup ERROR (…)` in the night journal | The database copy of `celeau-snapraid` failed for the reason given; the sync itself still ran. Check `/etc/celeau/db_backup.conf` and `sudo docker ps`. |
| The NAS does not wake | Wake-on-LAN off in the BIOS or on the card (`ethtool` must show `g`), wrong MAC, or the Pi is not on the same LAN segment. |
| The NAS never turns off by itself | `cat /run/celeau-autoshutdown/status` names what keeps it on; check `systemctl status celeau-autoshutdown.timer`. |
| FileBrowser shows an empty or small cloud | It started before the pool, or serves a branch instead of the pool. |
| *TLS error* with a `ts.net` address | HTTPS certificates are not enabled in the tailnet, or `tailscale serve` is not running (`tailscale serve status`). |
| FileBrowser cannot write | The cloud folder is not owned by the `user:` of `compose.yaml`. |
| No USB drive detected | The drive is not seen as USB by `lsblk`, or the NAS uses it (system, SnapRAID, mergerfs, RAID, cloud folder): such disks are never listed. |

---

[← Previous step: 0. Prerequisites](00-prerequisites.md) · [Guide index](README.md) · [Next step: 2. The Raspberry Pi →](02-raspberry-pi.md)
