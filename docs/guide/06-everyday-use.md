# 6. Everyday use

> * **You will need:** the setup of steps [4](04-first-setup.md) and [5](05-family.md).
> * **Result:** you know every feature, and what each one does and does not do.
> * **Time:** a reference, read what you need.

Sections [6.8](#68-snapraid-and-express-sync) (the SnapRAID page) to [6.13](#613-logs) are mostly for administrators.

## 6.1 Navigation and settings

* **Navigation**: a vertical menu, fixed on the left from 800 px; on phones the ☰ button opens it as a panel (closes on an outside tap or a swipe). Administrators: *Cloud*, *Dashboard*, *Power*, *Alerts*, *Family & quotas*, *SnapRAID*, *Logs*, *Consoles*, then *Settings* at the bottom. Members: *Cloud*, *Wake*, *Settings*.
* **Dashboard**: NAS health, automatic shutdown and both devices (CPU, memory, temperature, storage). Pull down or press ⟳ to refresh; choose the auto-refresh period in the app bar. The ⋮ menu of each card holds shutdown, reboot, system update, the SSH connection and the commands of that device (and, on the Pi, the sync script). Updates open a live console with elapsed time, exit code, *Stop* and *Copy*; leaving it does not stop the command.
* **Settings** (everyone): theme, password, wake service, FileBrowser connection, Cloud start folder and layout, preview cache, App Lock, export and import, reset. The settings that only concern an administrator are on the page they belong to (Dashboard menus, *Power*, *Family & quotas*, *SnapRAID*, *Logs*).

<p><img src="../screenshots/dashboard.png" alt="Dashboard with the NAS and Raspberry Pi cards" width="700"></p>
<p><img src="../screenshots/menu-phone.png" alt="Menu of an administrator on a phone" width="260"></p>

✅ Check: the *Dashboard* shows both devices *Online*.

## 6.2 Cloud

*All files* browses folders (breadcrumbs, ↑, pull to refresh); *Photos*, *Videos* and *Documents* list matching files of the current folder and its sub-folders (*Everywhere* widens the search to the whole account); the search field filters by name, results appear as the server finds them. The icon bar above the search field holds, most used first: *Upload* (files, photos & videos from the gallery on mobile, a whole folder on desktop), *New folder*, *Share*, *Select*, *Sort* (name, date, size or type), grid (thumbnails) or list, *Refresh*, *Express Sync* and *Transfers*; each shows its name on hover or long press. ⋮ holds the trash, *My shared links*, gallery by date, start folder, hidden files, quick sort, storage usage and phone backup, plus the icons that do not fit on a narrow screen.

* **Open**: photos (swipe, pinch or double-tap to zoom, ← → on desktop), [videos](#watching-films), music and text open in the app. Everything else (PDF, office documents…) is copied to a temporary file and opened with the application of the system. Programs and scripts are never opened this way: download them.
* **Download**: desktop asks where to save (can be turned off in Settings); phones save to *Downloads* (Android 10+) or through *Save as*, and can send the file to another app (*Send file*). A folder, or several items, arrive as one ZIP built by FileBrowser.
* **Select**: long press on phones; Ctrl+click, Shift+click and Ctrl+A on desktop. Then download, send (phones), copy, move or delete (to the trash).
* **Menus and keys**: ⋮ on every item, right-click on desktop; Delete, F2 (rename), Enter (open), Backspace (parent folder), Escape.
* **Drag and drop** (desktop): from the system file manager into the app to upload into the folder shown; inside the app, onto a folder (or the ↑ button) to move.
* Running transfers show at the bottom with progress and *Cancel*; *Transfers* (⇅) lists them all.

<p><img src="../screenshots/cloud-desktop.png" alt="Cloud in grid view on a computer" width="700"></p>

✅ Check: a file you upload appears in the folder shown.

### Watching films

A video plays straight from the server: nothing has to be downloaded first. Through Tailscale from outside home, the upload speed of your home connection limits what plays without pauses.

* **Controls**: *Back 10 s*, *Play* / *Pause*, *Forward 30 s*, the progress bar and the volume.
* **Subtitles** (the button appears when there are any): the tracks inside the file, and the **`.srt` file with the same name in the same folder** (`Film.srt` next to `Film.mkv`), which is shown at once. Choose another track, or *Off*.
* **Audio track**: shown when the file holds several, for instance two languages.
* **Resume**: the device remembers where you stopped each video, and offers *Resume* or *Start over* the next time. This stays on the device: it does not follow you to another one. A video stopped in its first 30 seconds or in its last minutes is not remembered.
* **Keys** (computer or TV): OK, Enter or Space plays and pauses; ← and → go 10 seconds back or forward, faster when held; ↓ goes to the buttons. The media keys of a keyboard or remote work too.
* The screen does not go to sleep while a video plays.

### With a TV remote

On [Android TV](03-install-the-app.md#android-tv) everything is driven by the arrows, **OK** and **Back**. The outline shows where you are.

* **OK** opens a file or folder; **hold OK** (or press *Menu*) for its menu: details, share, rename, delete…
* In a text field, the keyboard of the TV opens when you press **OK**; the arrows then leave the field.
* **In a film**, the picture fills the screen: OK pauses, ← → seek, ↑ or ↓ show the buttons (subtitles, audio track), and **Back** hides them, then leaves the film.

<p><img src="../screenshots/tv-player.png" alt="Player on a TV, with the remote on the pause button" width="700"></p>

✅ Check: after leaving a film in the middle, opening it again offers *Resume*.

## 6.3 Shared links

*Share* (toolbar: the selected item, else the folder shown) or *Share by link* (menu of a file or folder) makes a FileBrowser public link, for 7 days, 1 day, 30 days, 1 hour or **permanently**, with an optional password. **A link only works for someone with access to your Tailscale network** (the app says so wherever a link is shown). Whoever has the link of a folder sees everything in it, including what is added later. The whole Cloud and whole personal folders cannot be shared (the trash is in them).

*Cloud › ⋮ › My shared links* lists the active links, to copy or revoke them. A member only sees and revokes their own. An administrator also sees the others' and can revoke them, without the names of what is in private folders and without copying them.

A FileBrowser link follows a **path**, not a file, and FileBrowser keeps it after a rename: CeleauCloud therefore removes the links to what you rename, move or delete in the app (below it too), as far as your account may. A change made elsewhere (web page, network share, another member in *Family*) leaves the link: an item given the old name would be shared. *My shared links* points out your links with nothing behind them.

Members need the [share permission](05-family.md#55-the-right-to-share). An account without it sees no *Share*, no *Share by link* and no *My shared links* (the app reads the rights at sign-in and each time it comes back to the front). The server also stops serving the links that account had made, and refuses to let it list or revoke them: they work again if the right is given back, and an administrator can revoke them meanwhile.

<p><img src="../screenshots/share.png" alt="Dialog to share a folder by link" width="700"></p>

✅ Check: the link opens on another device of the tailnet.

## 6.4 Gallery, trash and parity

* **Gallery**: server-generated thumbnails, loaded as they appear and cached on the device; *Gallery by date* shows the photos and videos of a folder and its sub-folders. Videos stream directly.
* **Quick sort**: swipe right to keep, left to move to the trash, *Undo* to go back. On desktop: arrow keys and Backspace.
* **Trash**: every deletion in the app goes to `.trash` in your own folder (also for items deleted from *Family*). Restore never overwrites. Only deleting from the trash is permanent. Items older than 30 days are removed when the app opens. Deleting from the FileBrowser web page does not use this trash.
* **Protected by parity**: a file whose modification date is older than the start of the last successful SnapRAID sync is marked protected, otherwise *Not protected yet (waiting for the next sync)*. Standard users need no SSH: the **administrator app** writes the date into `.celeau/member.json` of every member, after a successful *Express sync* and, when it opens, from the last `sync OK` run of the Pi's `night_sync.log` (lines `=== YYYY-MM-DD HH:MM:SS start ===`). So the date moves only when an administrator opens the app. Without a date nothing is claimed protected; files of the last day show as waiting for the sync. Limits: the app judges by date, so a file copied to the server with an older date (or moved since the sync) may show as protected before the next sync has seen it.

✅ Check: a deleted file is in the trash and *Restore* brings it back.

## 6.5 File versions

Replacing a file from the app keeps its old content: in the Cloud, the menu of a file has **Replace with a new version…** (pick the new file) and **Versions** (date, size and the device that replaced it; *Open* gives a temporary copy to preview or save, *Restore* puts it back and keeps the current content as a version too).

* **Where.** In your own folder: `<your folder>/.versions/<path of the file>/<date>_<name>`, with a small `.json` description next to it. The folder is hidden; it is never shown to anyone else, **the administrator included** (like the trash), is never shared by link and is left out of the USB backup unless you ask for the trash and versions to be included.
* **How long.** Up to **5 versions** per file and **30 days** (Settings › Cloud: *Versions kept per file*, *Keep versions for*). The limits are applied at every replacement and, with the trash purge, when the app opens.
* **Quota.** Versions count toward your quota, like the trash.
* **Limit.** Only a replacement **made from the app** is kept. A file changed by another program (a sync client, WebDAV, the FileBrowser web page...) has no history. The shared `Family` folder has none either: only the files of your own folder do.
* **Safe.** The new content is fully uploaded before it takes the old one's place; if that fails the old content is put back, and no old version is deleted before the limits say so.

<p><img src="../screenshots/versions.png" alt="Versions of a file" width="700"></p>

✅ Check: after *Replace with a new version…*, *Versions* lists the old content.

## 6.6 Phone backup

Off by default; each user turns it on from **Cloud › ⋮ › Phone backup** (or **Settings › Cloud › Phone backup**), for their own account on that phone: *Back up new photos and videos*. New photos and videos (optionally the whole library) go to `Phone backup/<year>/<month>/` in your folder.

* **Never sent twice**: each file is identified by its SHA-256, recorded on the server in `.celeau/backup-index.json`, so renaming it or changing phone does not duplicate it. A file you delete from the server is not sent again.
* **Safe**: uploads resume after an interruption, the size is checked on the server, your quota applies, and **the app never deletes or modifies anything on the phone**. You may delete originals yourself after 24 hours, once the parity sync has passed.
* **Android**: also runs in the background about every hour (WorkManager) when a network is available; battery savers may delay it.
* **iOS limitation**: the app is distributed unsigned, so backup happens only when the app is opened and while it is used.
* **Desktop**: not available; use *Upload a folder*.

✅ Check: after a new photo and *Back up now*, it is in `Phone backup/<year>/<month>/`.

## 6.7 Wake, power and automatic shutdown

**Power** (administrators) or **Wake** (members) opens a small panel with the state of the NAS and *Wake NAS*, through the [wake service](02-raspberry-pi.md#28-wake-service). Administrators also get *Shut down NAS* and the automatic shutdown (on or off, delay).

<p><img src="../screenshots/wake-phone.png" alt="Wake panel of a member, NAS off" width="260"></p>

*Wake server* sends `POST /wake` (a `429` means a request is already on its way), then polls `/status` every 5 s for up to 5 minutes; you can stop waiting at any time. When FileBrowser does not answer, the app asks `/status`, says whether the server is off, offers **Wake up server** and also waits for FileBrowser. If the server goes off during a transfer, wake it and press **Resume** (uploads continue where they stopped) or **Retry** (downloads start again). Resuming works while the app stays open; if FileBrowser restarted, a large upload starts over and the unfinished temporary file is replaced.

✅ Check: with the NAS off, *Wake NAS* ends with the NAS on.

**Automatic shutdown.** Members can wake the NAS but cannot turn it off: the NAS [turns itself off](01-nas.md#112-automatic-shutdown) once idle. Administrators see the state on the Dashboard and in *Power* (*Auto shutdown in 12 min*, *Waiting: <name> is uploading*, *Disabled*, *Test mode (dry run)*), and change the delay and the test mode there: the app reads `/etc/celeau/autoshutdown.conf` and `/run/celeau-autoshutdown/status` over SSH, and rewrites only `ENABLED`, `IDLE_MINUTES` and `DRY_RUN` as root, leaving every other line alone. Members see *The server turns off automatically after N minutes of inactivity*: the administrator app writes that number into their folder each time it reads the state.

**Transfers signalled.** While an app sends or receives files (upload, download, automatic phone backup, USB import) it keeps, in the home folder of its account, a small file `.celeau/activity.json` and rewrites it every 30 seconds: the account, a device type (`phone` or `computer`), the kind of transfer, how many files and bytes are left, and the date. **Never a file name**: it says who is transferring, not what. The file is removed when the transfers end. `.celeau/` is excluded from quotas.

**Shutting down by hand.** Before the administrator app shuts the NAS down or reboots it (Power panel, ⋮ menu of the NAS card, any other entry), it reads the signals of every account (the administrator can read them through FileBrowser) and measures the network rate of the NAS. If someone transfers, it says so (*<name> (phone) is still uploading 37 files (1.2 GB left).*) and offers **Cancel**, **Shut down when transfers finish** and **Shut down anyway** (with one more confirmation). Waiting shows a banner with a countdown: the NAS goes off once nothing has transferred for 2 minutes; the banner can be cancelled. If the app is closed while waiting, nothing happens from the app: the auto shutdown, which respects the same signals, takes over when it is on (the dialog warns when it is off). With no signal but heavy traffic (1 MB/s or more) it says *Heavy network activity (12 MB/s) from an unknown source (web interface?)*: a transfer from the FileBrowser web page is not signalled.

**What keeps it on.** The app stops its periodic requests when nobody uses it: in the background, or after 2 minutes without a click or a key. It then closes the consoles that sit idle at a prompt (a console that runs a program is left alone: closing it would stop the program) and every SSH connection nothing is using. An administrator app in front, used, on the Dashboard with auto refresh, or a console in use, does keep the NAS on.

## 6.8 SnapRAID and Express Sync

The **SnapRAID** page is for administrators only. It shows, from the night journal of the Pi and from `snapraid status`:

* **Last successful sync** and **last failed sync** (date and code, with *a later sync succeeded* when it healed), **last night scrub**. A *health alert* is raised when the last successful sync is older than **48 hours** (adjustable: *Change the limits*) and when nothing has been scrubbed for **30 days** (adjustable). The scrub age is the last `scrub OK` of the journal, or *Scrub now*, or, failing both, the age of the least recently checked block reported by SnapRAID.
* **Never scrubbed**: the part of the array that no scrub has checked, and the age of the oldest block (its last scrub *or sync*: a sync renews the blocks it writes, so this is the age of the least checked block, not the date of the last scrub).
* **Scrub now**: `snapraid -c <config> scrub -p 5 -o 10` over SSH (5 % of the array, blocks at least 10 days old), live output, stoppable. On an array synced for the first time less than 10 days ago it has nothing to check. The regular scrub belongs to the Pi's night script (`scrub OK` / `scrub FAILED (<code>)` in the journal).
* **Express sync** (*Start sync*): `snapraid sync` on the NAS with live output. It does not go through the [database backup wrapper](01-nas.md#the-filebrowser-database-and-snapraid): only the night sync copies the FileBrowser database.
* **Force sync…**: `snapraid -c <config> --force-empty sync` over SSH. SnapRAID refuses to sync when *all* the files of a data disk have vanished, which is what a **disk that is not mounted** looks like; forcing it makes the parity forget those files. The app therefore shows SnapRAID's warning, the mount state of every data disk (`findmnt`), and asks you to type `FORCE`. It is never automatic, never offered to members, and written to the activity log. When an Express Sync fails with that message, the button is offered right in the error.
* **Pi script and log**: run the night script in the background, read `night_sync.log` (last 200/500/2000 lines or whole file; its [format](02-raspberry-pi.md#format-of-the-sync-log)), edit the cron schedule (enable/disable, edit, add, remove).

**Express Sync for everyone** (the ⚡ button of the Cloud) asks the Pi for a SnapRAID sync with `POST /sync`: no SSH from the app. While it runs the button shows progress and the app reads `/sync/status` every 10 s. Without a wake service the button is disabled; a service without these two requests is reported as such, and `501 sync_not_configured` is explained as "Express Sync is not set up on the Raspberry Pi" (set [`SYNC_CMD`](02-raspberry-pi.md#express-sync-needs-a-real-user)). When a sync fails, the administrator sees the exit code and the last lines SnapRAID printed (`detail`) in a block that can be copied, and a *Force sync…* button when SnapRAID asked for `--force-empty`. Members only see that it failed: SnapRAID's output can name files, and members must not see each other's.

<p><img src="../screenshots/snapraid.png" alt="SnapRAID page" width="700"></p>

✅ Check: after *Start sync*, *Last successful sync* or the output shows that it went well.

## 6.9 Alerts

Administrators only: the **Alerts** destination of the menu (a badge on it and on ☰ counts the unread ones). **No notification is ever sent**: nothing wakes your phone, so look at this page once a week.

* **What is listed**, newest first with date, origin and severity: night sync and scrub failures from `night_sync.log` (also the nights when the app was closed: they are found at the next opening), a NAS that did not answer after being woken, a sync that is late (48 h, adjustable) or a scrub that is, Express Sync and Force sync failures, a wake that got no answer, an auto shutdown that could not publish its delay, SMART verdicts and worrying attributes, a disk that could not be read, a disk or the pool above 90 %, a stale USB backup (30 days, adjustable), a missing SnapRAID configuration and a cloud folder that is not the one FileBrowser serves.
* **Read and unread.** Tap an alert to mark it read (or unread); *Mark all as read* in the bar. A problem that is **still there** comes back unread the day after you read it, so one click cannot hide it for good; one that went away and returns is a new alert.
* **History.** Kept 90 days on the device. *Copy* (per alert, or *Copy all*) puts plain text in the clipboard.
* **From the night script.** Disk space and SMART warnings come from the [night script of the Pi](02-raspberry-pi.md#format-of-the-sync-log), if you list disks and mount points in its configuration. After an update of the app, [copy the new script to the Pi](02-raspberry-pi.md#updating-the-scripts).

**NAS health alerts** (administrators, over SSH, while the app is open): disk use above 90 %, disks above 50 °C, CPU above 75 °C, failing SMART status or bad sectors (needs `smartmontools`), and SnapRAID errors.

<p><img src="../screenshots/alerts.png" alt="Alerts page" width="700"></p>

✅ Check: the unread count of the menu goes down when you mark an alert read.

## 6.10 USB drives

For administrators; everything runs on the NAS over SSH, the data never goes through your device.

* **What is listed.** Only disks that `lsblk` reports as USB (`TRAN=usb`). A disk is left out entirely when one of its volumes holds the system or swap, belongs to RAID, LVM, ZFS or an encrypted volume, is named in a SnapRAID configuration (`/etc/snapraid.conf`, `/etc/snapraid/*.conf` or the one chosen on the SnapRAID page: data, parity or content, mounted or not), is a mergerfs branch, or holds the cloud folder. If the SnapRAID configuration cannot be read, nothing is listed.
* **First use.** Set the *Cloud folder on the NAS* (the left side of `:/srv` in the FileBrowser Docker configuration); *Detect* finds it. It is checked against what FileBrowser shows before every copy. Administrators find it in **Settings › Server storage**, with *Backup to a USB drive*; both are also in *Dashboard › ⋮ of the NAS card › Commands & folders*, with the pop-up and root options.
* **With a mergerfs pool** (for example `/srv/mergerfs/pool/cloud`) the folder must be the one **on the pool**: copies go through the pool, never straight onto one of its disks, and the app refuses a cloud folder that lies on a branch of the pool. If the saved folder is no longer the one the FileBrowser container serves (container recreated, pool moved), the app says so in *NAS health*, in the settings and at the top of the USB window, with a button that switches to the right folder after checking it. The disks of the array (every branch of the pool, every data and parity disk of SnapRAID) are never offered as USB drives, even when they hang on USB.
* **Mounting.** The app mounts the drive under `/media/celeau-usb/` (as root, `nosuid,nodev,noexec`): FAT32, exFAT, NTFS, ext2/3/4. OpenMediaVault is not involved. A drive already mounted anywhere is reused, never mounted a second time; when detection starts, the app removes its own duplicate mounts, those of drives unplugged without being ejected, and the empty folders. *Eject* writes pending data and unmounts what the app mounted; if the NAS itself mounted the drive, the app says so and leaves it (unmount it in OpenMediaVault before unplugging).
* **Pop-up.** While you are using the app, it looks every 15 seconds for a new drive. It stops after 2 minutes without input, so that an app left open does not keep the NAS awake.
* **Importing.** *Upload › Import from a USB drive plugged into the server* (administrators), into the cloud folder shown; the destination can be changed in the explorer. Select several files and folders, or drag them (mouse) onto a folder. Copy only: the drive is never changed, and nothing goes from the cloud to a drive.
* **Before copying** the app checks the cloud folder, the quota of the member or Family folder receiving the files (total size of the selection) and the free space of the NAS. One copy at a time.
* **While copying** each item is written under a hidden temporary name, then renamed: an unfinished file never appears as a real one. *Stop* ends the copy on the NAS and removes the unfinished item. Nothing is ever overwritten (`name (1)`). Symbolic links and special files are not copied.
* **Owner and rights.** Copies get the owner, group and group / other rights of the destination folder, so that FileBrowser can read, change and delete them. This is checked, and a copy for which it fails is removed: turn on *USB transfers as root* then.
* **Members' folders** can receive files; their content is not shown.

✅ Check: after plugging a drive into the NAS, the USB window opens and shows it.

## 6.11 Backup to a USB drive

For administrators: **Settings › Server storage › Backup to a USB drive** (also in *Dashboard › ⋮ of the NAS card › Commands & folders*). `rsync` runs on the NAS ([install it](01-nas.md#19-packages)), from the cloud folder to a drive plugged into the NAS; nothing goes through your device. The drive is chosen, mounted and ejected exactly like for an import (real USB drives only, never an array disk, never mounted twice).

* **Where.** Only into the `CeleauCloud-backup/` folder of the drive, which the app creates. Nothing else on the drive is ever written, and the drive cannot be the one holding the cloud.
* **Incremental.** A second backup copies what is new or changed (size and time). **Nothing is deleted from the drive** unless you turn on *Mirror deletions*, which asks you to type `MIRROR`, removes only inside `CeleauCloud-backup/`, only after copying, and skips a source folder that is empty (what a disk that is not mounted looks like).
* **What.** Choose the folders; each member folder is copied as it is and is a line of its own. `.trash/` and `.versions/` are left out unless you turn on *Include the trash and versions*; the app's own folders (`.celeau*`, so the quota book too) are never copied.
* **Safe.** The free space of the drive is checked before copying; *Stop* ends it and removes the temporary files; the report shows totals per folder and **never a file name** (rsync errors are reduced to their cause, e.g. *Permission denied (13)*).
* **FAT32.** A FAT32 (`vfat`) drive holds no file of 4 GiB or more. The app checks before copying, says how many files are concerned (never which), and lets you cancel or copy the rest; the backup is then reported *incomplete* and the date of the last backup does not move. Format the drive in exFAT, NTFS or ext4 to back everything up.
* **Not in the backup.** Only files are copied. The **FileBrowser accounts** and the **shared links** are not (they are in FileBrowser's own database), and neither are the **quotas and member settings** (the `.celeau*` files, left out on purpose).
* **Alert.** The date of the last *complete* backup is remembered; after 30 days (adjustable, or never) the Alerts show it. Nothing is said before the first backup.

✅ Check: the report ends with the totals per folder, and *Settings* shows *Last complete backup* with today's date.

### Restore

Plug the drive into the NAS, mount it, and copy back the folder you need into the cloud folder, for example:

```bash
sudo rsync -rt /media/<drive>/CeleauCloud-backup/users/<member>/ <cloud folder>/users/<member>/
```

then give it back to FileBrowser's user (`sudo chown -R <uid>:<gid> …`). Without a drive format that keeps owners (FAT, exFAT, NTFS), ownership is not in the backup. rsync replaces every file that differs with the copy of the drive, **even a newer one**: over a folder that has been used since the backup, add `--update` to keep the newer files.

✅ Check: the files are visible again in the Cloud of that member.

### After losing the NAS

1. Create the accounts again, with the **same names**, and set their quotas.
2. Copy their folders and the shared ones back with the command above.
3. Give the files back to FileBrowser's user.

Shared links have to be made again.

## 6.12 Consoles

One tab per device; text size, copy selection, paste, clear, interrupt, disconnect, reconnect. Keys go to the tab on screen. They behave like Windows Terminal:

* **right click** pastes, or copies when text is selected (the selection is then dropped);
* **Ctrl+C** copies when text is selected, otherwise it is the interrupt sent to the shell. After a copy the selection is gone, so the next Ctrl+C interrupts; the *Interrupt* button of the toolbar always reaches the shell;
* **Ctrl+Shift+C** always copies (it never reaches the shell), **Ctrl+V** and **Ctrl+Shift+V** always paste; every other Ctrl combination goes to the shell (Ctrl+A is the shell's);
* select with the mouse; **double click** takes a word, **triple click** a whole line (even one that wraps over several rows);
* phones: **long press** selects a word, and *Copy* and *Paste* appear on the console (a long press on an empty spot then *Paste* pastes there);
* macOS and iOS keep Cmd+C and Cmd+V, and Ctrl+C is only the interrupt.

When a program asks for the mouse (vim, tmux, htop with mouse support) the clicks go to it, not to the selection. On desktop, composed input methods (CJK) are not supported.

✅ Check: `hostname` in each tab names the right machine.

## 6.13 Logs

The **Logs** page has two journals, *App logs* and *Activity logs*: filter (*All* / *Info* / *Error*), search, *Export (.log)*, *Clear this journal*. *Recording settings* sets what is recorded and for how long. Secrets are never logged; exported logs do contain host names, user names and file paths, so review them before sharing.

✅ Check: your last actions are listed.

---

[← Previous step: 5. Add the family](05-family.md) · [Guide index](README.md) · [Next step: 7. Maintenance and troubleshooting →](07-maintenance.md)
