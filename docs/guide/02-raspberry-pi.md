# 2. The Raspberry Pi

> * **You will need:** the NAS of [step 1](01-nas.md), running; a Raspberry Pi with its storage card on the same local network; a clone of this repository on your computer.
> * **Result:** the Pi wakes the NAS, syncs the parity every night and runs the wake service the app uses.
> * **Time:** about 1 hour.

> **For experienced self-hosters.** This guide assumes you know what a command does before you type it.
>
> **Every value here is an example.** `pi-user` is your user on the Pi, `nas-user` your user on the NAS; replace `100.x.y.z`, `AA:BB:CC:DD:EE:FF` and the paths with yours. Nothing of your network is in the repository: addresses, MAC and paths come from configuration files, and only `*.example` files with made-up values are provided. Never commit your real ones.

All commands of this page are typed **on the Pi**, unless said otherwise.

## 2.1 Raspberry Pi OS

*Why: a small system with SSH is all it needs.*

Install **Raspberry Pi OS Lite** with [Raspberry Pi Imager](https://www.raspberrypi.com/software/), connect the Pi to the **same local network as the NAS** (wired preferably), and enable SSH (in the imager, or `sudo raspi-config` › *Interface Options* › *SSH*).

The app connects to the Pi over SSH too (dashboard, updates, SnapRAID page, console): you will install its key in [step 4](04-first-setup.md#45-ssh-connections-to-the-nas-and-the-pi).

✅ Check: from your computer, `ssh pi-user@<local address of the Pi>` opens a session.

## 2.2 Tailscale

*Why: the app reaches the Pi through your tailnet.*

```bash
curl -fsSL https://tailscale.com/install.sh | sh
sudo tailscale up
tailscale ip -4          # note the 100.x.y.z address of the Pi
```

Disable key expiry for the Pi in the Tailscale admin console ([key expiry](https://tailscale.com/kb/1028/key-expiry)).

✅ Check: `tailscale status` lists the Pi and the NAS.

## 2.3 Get the scripts

*Why: the Pi runs two small programs of this repository.*

Everything is in [`server/pi/`](../../server/pi/):

| File | What |
| --- | --- |
| `night_sync.sh`, `night_sync.conf.example` | night SnapRAID sync |
| `wake_api.py`, `celeau-wake.service`, `celeau-wake.override.conf.example`, `wake.env.example` | wake service |
| `test_night_sync.sh` | tests of the night script |

**On your computer**, from a clone of this repository:

```bash
scp -r server/pi pi-user@100.x.y.z:celeau-pi
```

✅ Check: on the Pi, `ls ~/celeau-pi` lists the files above.

## 2.4 SSH key from the Pi to the NAS

*Why: the sync runs at night, when nobody can type a password.*

Both the night script and Express Sync log in to the NAS with a key of the Pi, without a password prompt. As `pi-user`:

```bash
ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519      # no passphrase: it runs unattended
ssh-copy-id -i ~/.ssh/id_ed25519.pub nas-user@100.x.y.z
ssh -o BatchMode=yes nas-user@100.x.y.z exit && echo OK
```

The first manual connection records the NAS host key: without it, the unattended `ssh` fails. A key without passphrase gives whoever holds the Pi's files access to `nas-user`: keep the sudo rules of that user narrow if you can.

✅ Check: the last command prints `OK` without asking anything.

On the NAS, `nas-user` needs the [`NOPASSWD` rules for the Pi scripts](01-nas.md#sudo). Check from the Pi:

```bash
ssh -o BatchMode=yes nas-user@100.x.y.z sudo -n snapraid -c /etc/snapraid.conf status
```

(Use the path of [your SnapRAID configuration](01-nas.md#14-snapraid); with OMV it is under `/etc/snapraid/`.)

✅ Check: SnapRAID prints its status, with no password prompt and no `a password is required`.

## 2.5 Wake-on-LAN tool

*Why: the night script wakes the NAS with it.*

```bash
sudo apt install wakeonlan
```

The night script calls `wakeonlan`. The wake service needs no tool: it sends the packet itself. (`etherwake`, which needs root, only matters if you use a script of your own.)

✅ Check: power the NAS off, run `wakeonlan AA:BB:CC:DD:EE:FF` (its MAC address), and it starts.

## 2.6 Night sync script

*Why: parity only protects what has been synced.*

**The script can be installed wherever you like**, as long as the crontab and the app's setting point to it. The paths below are a suggestion.

```bash
cd ~/celeau-pi
sudo install -d -m 755 /etc/celeau
sudo install -m 755 night_sync.sh /usr/local/bin/night_sync.sh
sudo install -m 600 night_sync.conf.example /etc/celeau/night_sync.conf   # then edit it
sudo chown pi-user /etc/celeau/night_sync.conf                            # the user cron runs as
mkdir -p ~/scripts                                                        # folder of LOG_FILE
nano /etc/celeau/night_sync.conf
```

✅ Check: `NAS_SSH`, `NAS_MAC`, `SNAPRAID_CONF` and `LOG_FILE` hold your own values.

> **Already running CeleauCloud 3.0?** Skip this step: see [upgrading from v3.0](#upgrading-from-v30-the-old-names-keep-working).

### Every key of night_sync.conf

The file is read **as a shell file**: `KEY="value"`, no space around `=`. Only `NAS_SSH` and `NAS_MAC` are mandatory.

| Key | Default | Meaning |
| --- | --- | --- |
| `NAS_SSH` | none | The NAS as `ssh` reaches it: `nas-user@100.x.y.z` (or MagicDNS name). |
| `NAS_MAC` | none | MAC address of the NAS, for Wake-on-LAN. |
| `SNAPRAID_CONF` | `/etc/snapraid.conf` | SnapRAID configuration **on the NAS**. No spaces. With OMV, set it to the file under `/etc/snapraid/`. |
| `SNAPRAID_CMD` | `sudo -n snapraid` | How to run SnapRAID there. `snapraid` alone when `NAS_SSH` logs in as `root`. To back up the FileBrowser database before each sync: `sudo -n /usr/local/sbin/celeau-snapraid` ([details](01-nas.md#the-filebrowser-database-and-snapraid)). |
| `LOG_FILE` | `$HOME/night_sync.log` | The journal the app reads. Its folder must exist. |
| `SSH_KEY` | empty | Private key `ssh` must use (`-i`). Empty: the default keys of the user. Set it if the script runs as another user, root included. |
| `SSH_OPTS` | `-o BatchMode=yes -o ConnectTimeout=5` | Other `ssh` options. |
| `WAKE_WAIT_MAX` | `900` | Seconds to wait for the NAS to answer `ssh` after waking it. |
| `WAKE_POLL` | `3` | Seconds between two tries. |
| `AUTOSHUTDOWN_INSTALLED` | `yes` | `yes`: the script never powers the NAS off, the [automatic shutdown](01-nas.md#112-automatic-shutdown) does. `no`: it powers it off at the end, only if it woke it. |
| `NAS_POWEROFF_CMD` | `sudo -n systemctl poweroff` | Command used with `no`. |
| `SCRUB_DAY` | `7` | Weekly scrub after a good sync: `1` Monday … `7` Sunday, `0` never. |
| `SCRUB_ARGS` | `-p 5 -o 10` | 5 % of the array, blocks at least 10 days old. During the first 10 days after the first sync, no block is old enough: SnapRAID answers *Nothing to do* and the journal still says `scrub OK`. |
| `LOCK_FILE` | `${TMPDIR:-/tmp}/celeau-synchro.lock` | Prevents two runs at once. The default keeps its 3.0 name, so that an old and a new copy of the script never run together. |
| `LOCK_METHOD` | `auto` | `auto` uses `flock`; `dir` locks with a folder. |
| `DISK_MOUNTS` | empty | Mount points **on the NAS** to watch, space separated (no space inside a path), for example `/srv/mergerfs/pool`. |
| `DISK_FULL_PERCENT` | `90` | From this use, a `disk FULL` line is written. |
| `SMART_DISKS` | empty | Device names on the NAS (`sda sdb`) whose SMART verdict and attributes 5, 197, 198 are read. Needs `sudo` for `smartctl`. Names can change between boots: check with `lsblk`. |

**`CELEAU_SYNC_CONF`** is an environment variable, not a key: it points the script at another configuration, to try one without touching the real one:

```bash
CELEAU_SYNC_CONF=~/night-sync-test.conf /usr/local/bin/night_sync.sh
```

Careful: such a test still wakes the NAS and syncs; give the test file its own `LOG_FILE`.

### What a run does

* takes a lock, so that two runs never overlap;
* writes `=== <date> start ===`;
* if the NAS answers `ssh exit`, it is **not woken**; otherwise `wakeonlan <MAC>`, then it asks `ssh exit` again until `WAKE_WAIT_MAX`, and if the NAS never answers writes `sync FAILED (server unreachable)`;
* runs `snapraid -c <config> sync` on the NAS: `sync OK` or `sync FAILED (<code>)`;
* on `SCRUB_DAY`, after a good sync, a small scrub: `scrub OK` or `scrub FAILED (<code>)`;
* checks `DISK_MOUNTS` and `SMART_DISKS`;
* powers the NAS off **only if it woke it and `AUTOSHUTDOWN_INSTALLED=no`**;
* writes `=== <date> end ===`.

Exit code: `0` all good (also when another run was already going), `1` a sync or scrub failed or the NAS did not answer, `2` the configuration cannot be read or lacks `NAS_SSH` / `NAS_MAC`.

### Test it by hand

```bash
/usr/local/bin/night_sync.sh; echo "exit $?"
tail -n 20 ~/scripts/night_sync.log
```

Try it once with the NAS on and once with the NAS off. The script's own tests (fake `ssh` and `wakeonlan`): `bash server/pi/test_night_sync.sh`.

✅ Check: it prints `exit 0`, and the log ends with `sync OK` and an `end` line.

## 2.7 Schedule it

*Why: nobody should have to think about the sync.*

`crontab -e` as `pi-user` (the owner of the configuration and of the SSH key):

```
30 3 * * * /usr/local/bin/night_sync.sh
```

Or let CeleauCloud do it later: *SnapRAID › Nightly sync schedule* writes `<script> >> <log> 2>&1` in the crontab. You tell the app where the script and the log are in [step 4](04-first-setup.md#46-snapraid-sync-paths).

✅ Check: `crontab -l` shows the job (or you will add it from the app).

### Format of the sync log

The app reads these lines (times are the Pi's local time; any other line is ignored). It also shows this list in *Sync script › Format of the sync log*.

```
=== YYYY-MM-DD HH:MM:SS start ===
sync OK                                or: sync FAILED (<code>)
scrub OK                               or: scrub FAILED (<code>)
smart WARNING <disk> <detail>          (only with SMART_DISKS)
smart UNREADABLE <disk>                (smartctl gave no verdict)
disk FULL <mount point> <percent>      (only with DISK_MOUNTS)
disk UNREADABLE <mount point>          (df gave nothing)
=== YYYY-MM-DD HH:MM:SS end ===
```

* `<code>` is the exit code, or a few words (`sync FAILED (server unreachable)`).
* A run without an `end` line was cut short.
* `smart WARNING` means a failed health verdict, or attribute 5, 197 or 198 above zero.
* `smart UNREADABLE` / `disk UNREADABLE`: a listed disk or mount point could not be read at all (wrong name, `smartctl` missing, no `sudo`, a disk that does not answer). It is shown as an alert: silence only ever means that the check was made.

**Your own script keeps working** if it writes the `start` / `end` and `sync OK` / `sync FAILED (<code>)` lines (and `scrub …`). If it powers the NAS off when done, remember that someone may be using it: with the automatic shutdown installed you can remove that step.

### Updating the scripts

After an update of CeleauCloud, copy `server/pi/` again and reinstall (your configuration files are not touched):

```bash
sudo install -m 755 night_sync.sh /usr/local/bin/night_sync.sh   # 3.0: see below
sudo install -m 755 wake_api.py /usr/local/lib/celeau/wake_api.py
sudo systemctl restart celeau-wake
```

### Upgrading from v3.0: the old names keep working

CeleauCloud 3.1 renamed the night script and its files to English names. **A Pi set up with 3.0 needs no change**: the script it already runs, its configuration, its journal and the paths typed in the app stay valid, and the app still understands the line the 3.0 script writes when the NAS does not answer.

| 3.0 name | Name from 3.1 |
| --- | --- |
| `synchro_nuit.sh` | `night_sync.sh` |
| `synchro.conf.example` | `night_sync.conf.example` |
| `/etc/celeau/synchro.conf` | `/etc/celeau/night_sync.conf` |
| `synchro.log` | `night_sync.log` |

To only take the new version of the script, install it over the old one, so that the crontab and the app need no change:

```bash
sudo install -m 755 night_sync.sh /usr/local/bin/synchro_nuit.sh   # the path your crontab uses
```

It reads `/etc/celeau/night_sync.conf` and, when that file does not exist, `/etc/celeau/synchro.conf`. Without `LOG_FILE` in the configuration, it keeps writing to an existing `~/synchro.log`.

If you prefer the new names everywhere, install it as `night_sync.sh`, then change the crontab line and, in the app, the script path of *Dashboard › ⋮ Raspberry Pi › Sync script*. Renaming the configuration and the journal is optional; if you rename the journal, change `LOG_FILE` and the app's *Sync log file* together.

## 2.8 Wake service

*Why: it is how the app wakes the NAS.*

This is the only way the app wakes the NAS: every wake button, for every role, uses a small HTTP service running on the Pi, [`wake_api.py`](../../server/pi/wake_api.py) (Python 3, standard library only, every value from the environment). It also starts **Express Sync**.

### Install

```bash
cd ~/celeau-pi
sudo install -d -m 755 /usr/local/lib/celeau /etc/celeau
sudo install -m 755 wake_api.py /usr/local/lib/celeau/wake_api.py
sudo install -m 600 wake.env.example /etc/celeau/wake.env       # then edit it
sudo install -m 644 celeau-wake.service /etc/systemd/system/
sudo nano /etc/celeau/wake.env
```

Keep `wake.env` owned by root with mode `600`: systemd reads it before starting the service.

✅ Check: `sudo ls -l /etc/celeau/wake.env` shows `-rw-------` and `root`.

### wake.env

systemd reads this file: `KEY=value`, no `export`, no spaces around `=`.

| Key | Default | Meaning |
| --- | --- | --- |
| `WAKE_TOKEN` | required | Long random secret: `openssl rand -hex 32`. |
| `NAS_MAC` | required | MAC address of the NAS. |
| `NAS_IP` | required | Address used to see whether the NAS is up (its Tailscale address if you use `tailscale serve`). |
| `NAS_PORT` | `8080` | TCP port tried on `NAS_IP`. **With `tailscale serve`, FileBrowser's 8080 listens on loopback only: use `443`.** With the port published on the Tailscale address: `8080`. |
| `BROADCAST` | `255.255.255.255` | Where the magic packet goes: the broadcast address of the Pi's LAN. |
| `BIND_IP` | required | **The Tailscale address of the Pi** (`tailscale ip -4`). Never a public interface, never behind a port forward. |
| `PORT` | `8787` | Port of the service. |
| `SYNC_CMD` | empty | Command of Express Sync (one line, run without a shell: no pipes, no `&&`). Empty: `POST /sync` answers `501`. |
| `SYNC_MIN_INTERVAL` | `60` | Seconds between two syncs asked. |
| `SYNC_TIMEOUT` | `21600` | Longest a sync may last (6 hours). |

### Express Sync needs a real user

Skip this if you only want the wake: keep `SYNC_CMD` empty and the default unit.

`SYNC_CMD` runs `ssh` to the NAS, for example:

```
SYNC_CMD=ssh -i /home/pi-user/.ssh/id_ed25519 -o BatchMode=yes -o ConnectTimeout=10 nas-user@100.x.y.z sudo -n snapraid -c /etc/snapraid.conf sync
```

With the unit's default `DynamicUser=yes` the service has no entry in `/etc/passwd` and `ssh` stops with *No user exists for uid …*. Run it as the Pi user that owns the key:

```bash
sudo systemctl edit celeau-wake
```

and paste the lines of [`celeau-wake.override.conf.example`](../../server/pi/celeau-wake.override.conf.example), with your user in place of `<user>`:

```ini
[Service]
DynamicUser=no
User=<user>
# ssh reads ~/.ssh and writes known_hosts.
ProtectHome=read-only
ReadWritePaths=/home/<user>/.ssh
```

That user must have connected to the NAS once ([section 2.4](#24-ssh-key-from-the-pi-to-the-nas)), so that its host key is known.

### Start it

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now celeau-wake
systemctl status celeau-wake
journalctl -u celeau-wake -n 20
```

✅ Check: `systemctl status celeau-wake` shows the service as running.

### Test it

From any tailnet device (or the Pi itself):

```bash
curl -s -H "Authorization: Bearer <token>" http://<pi-tailscale-ip>:8787/status         # {"nas": "up"} or {"nas": "down"}
curl -s -i -X POST -H "Authorization: Bearer <token>" http://<pi-tailscale-ip>:8787/wake
curl -s -H "Authorization: Bearer <token>" http://<pi-tailscale-ip>:8787/sync/status
curl -s -i http://<pi-tailscale-ip>:8787/status                                          # 401 without the token
```

`POST …/sync` really starts a sync.

✅ Check: `/status` answers `up` with the NAS on and `down` with it off, and the request without the token gets `401`.

### HTTP contract

Any service that answers this contract works too.

| Request | Answer |
|---|---|
| `GET /status` | `200 {"nas":"up"}` or `200 {"nas":"down"}` |
| `POST /wake` | `202 {"sent":true}`; `429` if called less than 30 s after the previous one |
| `POST /sync` | `202 {"started":true}`; `409` one is already running; `429` asked again too soon (`SYNC_MIN_INTERVAL`); `503` the NAS is off (wake it first); `501 {"error":"sync_not_configured"}` no `SYNC_CMD` |
| `GET /sync/status` | `200 {"state":"idle\|running\|done\|failed","started":"<ISO 8601 or null>","finished":"<ISO 8601 or null>","exit_code":<int or null>,"detail":"<last lines of SnapRAID's output or null>"}` |
| any of these without the right `Authorization: Bearer <token>` | `401` |
| any other path | `404` |

The traffic is plain HTTP: it is protected because it only travels inside your tailnet.

### Tell the app

On each device: the first card of the sign-in screen, or **Settings › Connections › Wake service**: the address `http://<pi-tailscale-ip>:8787`, the token, then *Test*. The token is kept in the system keychain / keystore. A [*Family profile*](04-first-setup.md#49-export-and-import-settings) export carries both values.

What the app then does with it: [wake, power](06-everyday-use.md#67-wake-power-and-automatic-shutdown) and [Express Sync](06-everyday-use.md#68-snapraid-and-express-sync).

## 2.9 Final checks

- [ ] `tailscale status` shows the Pi and the NAS; key expiry is disabled for both.
- [ ] `ssh -o BatchMode=yes nas-user@100.x.y.z exit` succeeds on the Pi.
- [ ] `wakeonlan <MAC>` wakes the powered-off NAS.
- [ ] A run of the night script ends with `sync OK` and an `end` line.
- [ ] `crontab -l` shows the job.
- [ ] `curl …/status` answers `up` with the NAS on, `down` with it off.
- [ ] The wake service restarts after a reboot of the Pi (`systemctl status celeau-wake`).

Later, once the app is set up ([step 4](04-first-setup.md)):

- [ ] *Test connection* of the Pi, *Test* of the wake service, and the sync log on the SnapRAID page.

## 2.10 Troubleshooting

| Symptom | Fix |
| --- | --- |
| `night_sync: cannot read …` | The configuration file is not readable by the user that runs the script (`chown`). |
| `sync FAILED (server unreachable)` while the NAS is on | The unattended `ssh` fails: run `ssh -o BatchMode=yes <NAS_SSH> exit` as the same user (unknown host key, key not authorised). |
| `sync FAILED (<code>)` | Run the same `snapraid` command by hand: missing `sudo` rule, wrong `SNAPRAID_CONF`, a disk not mounted, or SnapRAID asking for `--force-empty` (see [Force sync](06-everyday-use.md#68-snapraid-and-express-sync)). |
| The wake request is sent but the NAS stays off | Wake-on-LAN disabled in the BIOS or on the card, wrong MAC, wrong `BROADCAST`, or the Pi is not on the same LAN segment. |
| `/status` says `down` while the NAS is on | `NAS_PORT` is not reachable on `NAS_IP` (loopback-only FileBrowser: use `443`). |
| The service does not start | `journalctl -u celeau-wake`: a missing key, or `BIND_IP` is not an address of the Pi yet. |
| Express Sync: *No user exists for uid* | Add the [override](#express-sync-needs-a-real-user). |
| Express Sync *not set up* in the app | `SYNC_CMD` is empty; set it and `sudo systemctl restart celeau-wake`. |
| Cron job never runs | `crontab -l` for the right user; the script must be executable. |

---

[← Previous step: 1. The NAS](01-nas.md) · [Guide index](README.md) · [Next step: 3. Install the app →](03-install-the-app.md)
