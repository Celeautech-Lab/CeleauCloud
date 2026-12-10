# CeleauCloud guide

From a few old disks to a private family cloud: follow the steps **in order**. Each one says what you need, what you get, and ends each action with a **✅ Check** so you never build on something that does not work.

## The steps

| Step | Guide | You get | Rough time |
| --- | --- | --- | --- |
| 0 | [Prerequisites](00-prerequisites.md) | The hardware, accounts and knowledge you need, and the big picture | 15 min |
| 1 | [The NAS](01-nas.md) | Disks protected by parity, a cloud folder, FileBrowser, wake and sleep | half a day |
| 2 | [The Raspberry Pi](02-raspberry-pi.md) | A small always-on companion: nightly sync and wake service | 1 hour |
| 3 | [Install the app](03-install-the-app.md) | A verified install on each device | 10 min per device |
| 4 | [First setup](04-first-setup.md) | The administrator app connected to everything | 30 min |
| 5 | [Add the family](05-family.md) | One private account per person, with quotas | 5 min per person |
| 6 | [Everyday use](06-everyday-use.md) | Every feature, one by one | reference |
| 7 | [Maintenance and troubleshooting](07-maintenance.md) | Updates, disk failure, recovery, fixes | reference |

The times are rough estimates for someone used to Linux, not measurements. The first parity sync, and copying your files, take as long as your data does.

## The final result

* A NAS that **sleeps when nobody uses it** and is **woken on demand**, from anywhere, through the Raspberry Pi.
* Your files, photos and videos in **your own cloud**, reachable only through your private Tailscale network.
* A **private account for each family member**, with a quota, and a shared *Family* folder.
* **One app** to use it all and to watch over the machine: parity, disks, alerts, backups.

## How to read this guide

* Commands are typed where the step says: **on the NAS**, **on the Pi** or **on your computer**.
* **Every value is an example.** Replace `nas-user`, `pi-user`, `100.x.y.z`, `AA:BB:CC:DD:EE:FF`, `<uuid>`, `enp3s0` and the paths with yours. Never commit or publish your real ones.
* Names in *italics* or **bold** such as *Family & quotas* are labels of the app, exactly as written on screen.
* This guide is for **experienced self-hosters**: it gives every step, but assumes you understand what you type.
* Screenshots show made-up data.

---

[Start: 0. Prerequisites →](00-prerequisites.md)
