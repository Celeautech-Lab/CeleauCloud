# 7. Maintenance and troubleshooting

> * **You will need:** the administrator app, and SSH access to the NAS and the Pi.
> * **Result:** an up-to-date server, and a way out when something fails.
> * **Time:** a few minutes a week; a repair takes what it takes.

## 7.1 Once a week

*Why: the app sends no notification.*

1. Read the [Alerts](06-everyday-use.md#69-alerts).
2. On the *SnapRAID* page, look at *Last successful sync* and the scrub.
3. Plug in the backup drive when the [USB backup](06-everyday-use.md#611-backup-to-a-usb-drive) is due.

✅ Check: no unread alert is left unexplained.

## 7.2 Update the app

The app offers the latest stable release at launch, and in **Settings › About › Check for updates** ([how it works](03-install-the-app.md#38-updates)). [Verify](03-install-the-app.md#32-verify-your-download) a file you download by hand. Read the release notes first: they say whether the server scripts changed.

✅ Check: the version at the bottom of the menu is the one you expected.

## 7.3 Update the NAS and the Pi

**Dashboard › ⋮ of the device card › System update** runs `apt update && apt upgrade -y` with live output; leaving the console does not stop it. OpenMediaVault also manages updates from its web interface. After a reboot of the NAS, check that FileBrowser still shows your files ([after a reboot](01-nas.md#after-a-reboot)).

✅ Check: the console ends with exit code 0.

## 7.4 Update the server scripts

After an update of CeleauCloud, copy the scripts again from an up-to-date clone. Your configuration files are not touched.

* **Pi**: [updating the scripts](02-raspberry-pi.md#updating-the-scripts).
* **NAS** (automatic shutdown): copy `server/nas/` as in [1.12](01-nas.md#112-automatic-shutdown), then reinstall the script and the units only, **not** the configuration:

```bash
cd ~/celeau-nas
sudo install -m 755 celeau-autoshutdown.sh /usr/local/sbin/celeau-autoshutdown
sudo install -m 644 celeau-autoshutdown.service celeau-autoshutdown.timer /etc/systemd/system/
sudo systemctl daemon-reload
# only if you use the database backup wrapper
sudo install -m 755 snapraid_db_backup.sh /usr/local/sbin/celeau-snapraid
```

✅ Check: `systemctl status celeau-wake` on the Pi and `systemctl status celeau-autoshutdown.timer` on the NAS are active.

## 7.5 FileBrowser

Version 2.63.23 is the last one: keep the image pinned. It will get no security fix, so what protects it is that it is reachable only inside your tailnet.

✅ Check: nothing is forwarded to the NAS on your router, and no Tailscale *Funnel* is on.

**Restore the database** (accounts, rules, shares) from a copy made by the [backup wrapper](01-nas.md#the-filebrowser-database-and-snapraid):

```bash
sudo ls -l <BACKUP_DIR>                          # pick a copy: filebrowser-<date>.db
sudo docker stop filebrowser
sudo cp -p <BACKUP_DIR>/filebrowser-<date>.db <stack folder>/database/filebrowser.db
sudo docker start filebrowser
```

Changes made after that copy (new accounts, passwords, shares) are lost.

✅ Check: you can log in to the web page and the app with the accounts of that date.

## 7.6 Scrub

*Why: a scrub finds silent errors while the parity can still repair them.*

The night script scrubs a part of the array every week (`SCRUB_DAY`, `SCRUB_ARGS` in [`night_sync.conf`](02-raspberry-pi.md#every-key-of-night_syncconf)). *Scrub now* on the *SnapRAID* page does it on demand.

* With the default `-o 10`, the first scrubs after the first sync have *Nothing to do*: no block is 10 days old yet. To check everything once right away: `sudo snapraid -c <config> scrub -p new`.
* `snapraid status` tells what is left: *N% of the array is not scrubbed*, the age of the oldest block, and *No error detected*.
* A *file error* with no data or I/O error is usually a file changed since the last sync: run `snapraid diff` **before** any `fix` ([troubleshooting](01-nas.md#114-troubleshooting)). `fix` would bring back the old version of a file that was changed on purpose.

✅ Check: the *SnapRAID* page shows a recent scrub.

## 7.7 A disk fails

*Why: parity can rebuild a disk, as long as it is not updated first.*

1. **Do not run a sync, and never *Force sync…*,** before the files are recovered: a sync updates the parity to what the disks hold now.
2. Stop the nightly job: *SnapRAID › Nightly sync schedule*, disable it.
3. Keep the NAS on while you work: `sudo touch /run/celeau-keepawake` (remove the file, or reboot, when done).
4. Follow the recovery procedure of the [SnapRAID manual](https://www.snapraid.it/manual) for your configuration file. With OMV, replace the disk and update the SnapRAID and mergerfs settings in the web interface.
5. When the files are back and checked, run a sync, enable the schedule again and remove the keep-awake file.

✅ Check: `sudo snapraid -c <config> status` reports no error.

## 7.8 Recover after a loss

Parity only covers disks of the array. A deleted file within 30 days is in the [trash](06-everyday-use.md#64-gallery-trash-and-parity); a replaced one may have a [version](06-everyday-use.md#65-file-versions); everything else comes from your backup: see [restore](06-everyday-use.md#restore) and [after losing the NAS](06-everyday-use.md#after-losing-the-nas).

## 7.9 Troubleshooting: the app

| Symptom | Fix |
| --- | --- |
| *Cannot reach the host* | Tailscale disconnected on the phone/computer, wrong address, or the device is off. `tailscale status` on a computer of the tailnet. |
| *Authentication failed* | Public key not in `~/.ssh/authorized_keys` of that user; on OMV the user is not in the `_ssh` group; wrong user name. |
| *HOST KEY CHANGED* | The device was reinstalled or its SSH keys regenerated. If you trust that, *Dashboard › ⋮ of the device › SSH connection › Forget trusted host key*. Otherwise investigate. |
| *sudo: a password is required* | Store the sudo password or add a NOPASSWD rule (see [root actions and sudo](04-first-setup.md#47-root-actions-and-sudo)). |
| *Secure storage error* on Linux | Install and unlock a keyring: `sudo apt install gnome-keyring libsecret-1-0`. |
| Video does not play on Linux | `sudo apt install libmpv2` (or `libmpv1`). |
| *Cannot reach FileBrowser* | Tailscale disconnected, NAS asleep (*Wake server*), container stopped (`docker ps`), or wrong URL. Check it in a browser of a tailnet device. |
| *FileBrowser rejected the username or password* | Wrong credentials, or the account was changed in FileBrowser. Re-enter them in *Settings › Connections › FileBrowser (Cloud)*. |
| *Permission denied by FileBrowser* | The account lacks the permission (create, rename, delete…) or a rule hides the path. Edit the user in FileBrowser's *User Management*. |
| Grid shows icons instead of thumbnails | FileBrowser does not make previews for that format (videos, HEIC, RAW…), or thumbnails are disabled in its settings. |
| Cron schedule not saved | With *root crontab* on, the Pi needs root (sudo password or NOPASSWD). |

## 7.10 Troubleshooting: the server

* NAS: [SSH, sudo, wake, automatic shutdown, FileBrowser, USB drives](01-nas.md#114-troubleshooting).
* Raspberry Pi: [night sync, wake service, Express Sync, cron](02-raspberry-pi.md#210-troubleshooting).

---

[← Previous step: 6. Everyday use](06-everyday-use.md) · [Guide index](README.md)
