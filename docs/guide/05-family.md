# 5. Add the family

> * **You will need:** the administrator app of [step 4](04-first-setup.md), and the NAS on.
> * **Result:** one private account per person, with a quota, signed in on their own device.
> * **Time:** about 5 minutes per person.

## 5.1 Roles and folders

*Why: the server, not the app, keeps people apart.*

The role is decided by the server, from the FileBrowser permissions of the account:

| Role | FileBrowser account | What the app shows |
|---|---|---|
| **Admin** | Administrator | Everything a member has, plus the administration entries of the menu |
| **Standard** | Any other account | *Cloud*, *Wake* and *Settings*: no administration page, SSH, alerts or account management |

Folders on the server:

```
/Family/              shared by everyone
/users/<name>/        personal folder of one member
/.celeau-admin/       master copy of the quotas (administrators)
```

A member account gets three server rules, in this order: deny `/`, allow `/users/<name>`, allow `/Family`. FileBrowser itself refuses everything else, also in its web interface. When it creates an account, the app signs in as that member and verifies it; if the check fails the account is removed. Accounts created outside the app are flagged *NOT ISOLATED* until you press *Isolate*. Deleting an account keeps its files unless you ask otherwise ([5.9](#59-remove-a-member)).

## 5.2 Create a member

1. Open **Family & quotas** and press **New member**.
2. Fill *User name*, *Provisional password* and *Type it again* (12 characters at least), and *Quota (empty = no limit)* in GB or TB.
3. Press **Create**. If the app has no stored password of yours, it asks *Your administrator password*. If a folder of that name already exists on the server, it asks before giving it to the new account.

<p><img src="../screenshots/family.png" alt="Family and quotas page" width="700"></p>

✅ Check: the member appears in the list as *Isolated*.

## 5.3 Quotas

*Why: one person cannot fill the disks of everyone.*

**Quotas** (GB or TB, per member and optionally for `/Family`) are stored on the server, so they apply on every device. FileBrowser has no quotas of its own: **CeleauCloud enforces them** before each upload, copy or move. The trash counts. The FileBrowser web page and other clients are not limited, and a determined member could edit their own quota file.

To change one: ⋮ of the account › **Set quota**; for the shared folder, tap **Family folder**.

**Quota ceiling.** The quotas of all accounts plus the `/Family` quota can never exceed the capacity of the server minus a **safety margin** (32 GB by default, set in *Family & quotas*). The capacity is what FileBrowser sees (the whole pool when its container serves a folder of the pool, not one disk), read each time, so a disk added to a mergerfs pool counts at once. If the Dashboard has read the pool and FileBrowser sees a size that is 10 % or more away from it, *Family & quotas* says so: the container probably serves a folder of a single disk. The margin covers the size differences between disks and the overhead of SnapRAID parity; SnapRAID rounds every file up to its `blocksize` (256 KiB by default), so with many small files the overhead can exceed the margin on a data disk as large as the parity disk. If a disk is removed and the quotas no longer fit, nothing is deleted: the administrator is warned. Accounts without a quota are not counted. Folders left by deleted accounts are: their size is taken off what can still be given.

✅ Check: the first card says how much *can still be given*, and the size *Seen by FileBrowser* is the size of your pool.

## 5.4 Passwords

The password of a new member (typed twice, 12 characters at least) is **provisional**: at the first sign-in the app asks them to choose their own, and again after an administrator reset (⋮ of the account › **Change password**). FileBrowser has no such option, so the flag is kept in the member's `.celeau/member.json`; the FileBrowser web page does not enforce it. Everyone can change their password in *Settings*. The administrator is not asked for their own password again: the one stored on the device is sent to the server, which still checks it.

## 5.5 The right to share

Members need the *share* permission to make [shared links](06-everyday-use.md#63-shared-links): accounts created or isolated by this version have it. For existing ones: ⋮ of the account › **Allow shared links** (or **Forbid shared links**).

✅ Check: the account line no longer says *cannot share*.

## 5.6 Send the family profile

*Why: the member does not have to type addresses and tokens.*

1. **Settings › Export & import › Export Family profile**.
2. *Their user name (optional)*, then a passphrase of at least 10 characters, typed twice.
3. Send the `.celeaucloud` file to the member, and the passphrase and provisional password by another way.

The profile holds only the FileBrowser address, the member's user name, the wake service address and token, and display preferences ([details](04-first-setup.md#49-export-and-import-settings)). Whoever opens it can wake the server.

✅ Check: the app says *Settings exported*.

## 5.7 A member's first sign-in

On the member's device:

1. Install Tailscale and give it access to your tailnet (see the [Tailscale documentation](https://tailscale.com/kb) for inviting or sharing).
2. Install the app ([step 3](03-install-the-app.md)).
3. On the sign-in screen, press **Import a settings file**, pick the profile, type the passphrase, check the summary and press *Import*.
4. Type the provisional password and press *Save*.
5. **Protect this account?** *Set up* a PIN or password, or *No PIN*.
6. **Choose your own password**: *Current password* (the provisional one), the new one twice, *Change password*.

<p><img src="../screenshots/cloud-phone.png" alt="Cloud of a family member on a phone" width="260"></p>

✅ Check: the member sees *My files* and *Family*, and the menu offers only *Cloud*, *Wake* and *Settings*.

## 5.8 What to tell your family

* **The server administrator can technically access every file** (FileBrowser administrator account, SSH, physical access to the disks). The app does not show an administrator the folders of other members, only the space each one uses, but this is a courtesy of the app, **not a technical barrier**.
* Standard members are separated by the server: one member cannot list, open, move or delete the files of another.
* Everything in `/Family/` is visible to all members.

## 5.9 Remove a member

1. **Family & quotas** › ⋮ of the account › **Delete account**.
2. Choose what happens to their personal folder:
   * **Also delete their files** off (default): the folder stays in `/users/<name>` and still takes space.
   * On: type the name of the account to confirm. The whole folder is deleted, trash and old versions included. **This cannot be undone from the app.**

What the member put in `/Family/` is kept in both cases, and their shared links stop working.

**Folders without an account**, at the bottom of the page, lists the folders kept this way, with their size; the bin deletes one after the same confirmation. The app refuses to delete a folder that another account uses.

If you deleted the wrong folder and no SnapRAID sync has run since, `snapraid fix` may still recover the files that were there at the last sync. This is not a guarantee, and not a backup.

✅ Check: the account is gone from the list, and the folder is under *Folders without an account* only if you kept it.

---

[← Previous step: 4. First setup](04-first-setup.md) · [Guide index](README.md) · [Next step: 6. Everyday use →](06-everyday-use.md)
