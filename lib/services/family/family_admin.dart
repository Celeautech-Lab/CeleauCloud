import '../cloud/cloud_backend.dart';
import 'family_layout.dart';
import 'quota.dart';

class FamilyMember {
  const FamilyMember({
    required this.user,
    required this.isolation,
    required this.used,
    required this.quota,
  });

  final CloudUser user;
  final Isolation isolation;

  /// Bytes in the personal folder. Only the total is shown, never the files.
  final int used;
  final int? quota;
}

class FamilyOverview {
  const FamilyOverview({
    required this.members,
    required this.sharedUsed,
    required this.sharedQuota,
    required this.allocation,
  });

  final List<FamilyMember> members;
  final int sharedUsed;
  final int? sharedQuota;
  final Allocation allocation;
}

/// The personal folder of a new account already holds data.
class FolderNotEmpty implements Exception {
  const FolderNotEmpty(this.path);
  final String path;

  @override
  String toString() =>
      'The folder $path already contains files. The new account would get them.';
}

/// Account management, for a FileBrowser administrator whose scope is the
/// server root.
class FamilyAdmin {
  FamilyAdmin({
    required this.backend,
    required this.adminName,
    required this.signInAs,
  });

  final CloudBackend backend;
  final String adminName;

  /// A new connection as another account, to verify what it can see.
  final CloudBackend Function(String username, String password) signInAs;

  Future<void> setUp() async {
    final me = await backend.currentUser();
    final scope = me.scope.trim();
    if (!me.isAdmin || (scope != '/' && scope != '.' && scope.isNotEmpty)) {
      throw const CloudException(
        'Family & quotas needs an administrator whose scope is the root of '
        'FileBrowser.',
      );
    }
    await backend.createFolder(FamilyLayout.shared);
    await backend.createFolder(FamilyLayout.adminData);
    if (FamilyLayout.validateUsername(adminName) == null) {
      await backend.createFolder(FamilyLayout.homeOf(adminName));
    }
  }

  /// The quotas and the margin kept on the server.
  Future<QuotaBook> readBook() => _book();

  Future<QuotaBook> _book() async {
    try {
      return QuotaBook.decode(await backend.readBytes(FamilyLayout.quotaBook));
    } on CloudException catch (e) {
      if (e.isNotFound) return QuotaBook();
      rethrow;
    }
  }

  Future<void> _saveBook(QuotaBook book) => backend.writeBytes(
    FamilyLayout.quotaBook,
    book.encode(),
    overwrite: true,
  );

  Future<int> _sizeOf(String path) async {
    try {
      return totalSize(await backend.listRecursive(path));
    } on CloudException catch (e) {
      if (e.isNotFound) return 0;
      rethrow;
    }
  }

  /// Capacity, margin and quotas given. The capacity is read each time: a
  /// disk added to the pool counts at once.
  Future<Allocation> _allocation(QuotaBook book, List<CloudUser> users) async =>
      Allocation(
        capacity: (await backend.usage('/')).total,
        margin: book.margin ?? defaultQuotaMargin,
        assigned: book.assignedTo(users.map((u) => u.username)),
      );

  Future<Allocation> allocation() async =>
      _allocation(await _book(), await backend.listUsers());

  Future<FamilyOverview> overview() async {
    final users = await backend.listUsers();
    final book = await _book();
    return FamilyOverview(
      allocation: await _allocation(book, users),
      members: [
        for (final user in users)
          FamilyMember(
            user: user,
            isolation: isolationOf(user),
            used: FamilyLayout.validateUsername(user.username) == null
                ? await _sizeOf(FamilyLayout.homeOf(user.username))
                : 0,
            quota: book.users[user.username],
          ),
      ],
      sharedUsed: await _sizeOf(FamilyLayout.shared),
      sharedQuota: book.family,
    );
  }

  /// Writes the quota copy each member's app reads, keeping its parity date.
  Future<void> publish(String username, QuotaBook book, {DateTime? parity}) async {
    final home = FamilyLayout.homeOf(username);
    if (!await backend.exists(home)) return;
    await _writeMember(home, username, book, parity);
  }

  /// Tells every member the idle delay of the NAS auto shutdown (0 = off).
  Future<void> publishAutoShutdown(int minutes) async {
    final book = await _book();
    for (final user in await backend.listUsers()) {
      final name = user.username;
      if (FamilyLayout.validateUsername(name) != null) continue;
      final home = FamilyLayout.homeOf(name);
      if (await backend.exists(home)) {
        await _writeMember(home, name, book, null, shutdownMinutes: minutes);
      }
    }
  }

  /// A parity date only ever moves forward.
  Future<void> _writeMember(
    String home,
    String username,
    QuotaBook book,
    DateTime? parity, {
    int? shutdownMinutes,
    bool? mustChangePassword,
  }) async {
    MemberFile current;
    try {
      current = await MemberFile.read(backend, home);
    } on CloudException {
      current = const MemberFile();
    }
    final known = current.lastParitySync;
    final next = current.copyWith(
      quota: () => book.users[username],
      familyQuota: () => book.family,
      lastParitySync: known == null || (parity?.isAfter(known) ?? false)
          ? parity
          : null,
      autoShutdownMinutes: shutdownMinutes,
      mustChangePassword: mustChangePassword,
    );
    if (next.sameAs(current)) return;
    await backend.createFolder(FamilyLayout.appData(home));
    await backend.writeBytes(
      FamilyLayout.memberFile(home),
      next.encode(),
      overwrite: true,
    );
  }

  /// Publishes the start of the last successful sync to every member.
  Future<void> publishParity(DateTime start, {required String ownHome}) async {
    // An administrator without family folders keeps the date at the root.
    if (ownHome == '/') {
      await _writeMember('/', adminName, QuotaBook(), start);
    }
    await publishAll(parity: start);
  }

  Future<void> publishAll({DateTime? parity}) async {
    final book = await _book();
    for (final user in await backend.listUsers()) {
      if (FamilyLayout.validateUsername(user.username) == null) {
        await publish(user.username, book, parity: parity);
      }
    }
  }

  Future<void> setQuota(String username, int? bytes) async {
    await setUp();
    final book = await _book();
    ensureAllocatable(
      await _allocation(book, await backend.listUsers()),
      previous: book.users[username],
      next: bytes,
    );
    if (bytes == null) {
      book.users.remove(username);
    } else {
      book.users[username] = bytes;
    }
    await _saveBook(book);
    await publish(username, book);
  }

  Future<void> setFamilyQuota(int? bytes) async {
    await setUp();
    final book = await _book();
    ensureAllocatable(
      await _allocation(book, await backend.listUsers()),
      previous: book.family,
      next: bytes,
    );
    book.family = bytes;
    await _saveBook(book);
    await publishAll();
  }

  Future<void> setMargin(int bytes) async {
    await setUp();
    final book = await _book();
    book.margin = bytes;
    await _saveBook(book);
  }

  /// Creates an isolated member and proves the isolation by signing in as
  /// them. The account is removed again when the proof fails.
  Future<void> createMember({
    required String username,
    required String password,
    required String actingPassword,
    int? quota,
    bool useExistingFolder = false,
  }) async {
    final invalid = FamilyLayout.validateUsername(username);
    if (invalid != null) throw CloudException(invalid);
    await setUp();
    final users = await backend.listUsers();
    if (users.any((u) => u.username.toLowerCase() == username.toLowerCase())) {
      throw const CloudException('This user name already exists.');
    }
    final home = FamilyLayout.homeOf(username);
    final folders = (await backend.list(FamilyLayout.usersRoot).catchError(
      (Object e) => const FbListing(
        folder: FbItem(path: FamilyLayout.usersRoot, name: 'users', isDir: true),
        items: [],
      ),
      test: (e) => e is CloudException && e.isNotFound,
    )).items;
    if (folders.any(
      (i) => i.name.toLowerCase() == username.toLowerCase() && i.name != username,
    )) {
      throw const CloudException(
        'A folder with the same name but different capitals exists.',
      );
    }
    if (!useExistingFolder && await _sizeOf(home) > 0) throw FolderNotEmpty(home);
    // Checked before anything is created.
    ensureAllocatable(
      await _allocation(await _book(), users),
      previous: null,
      next: quota,
    );
    await backend.createFolder(home);
    await backend.createUser(
      CloudUser(
        id: 0,
        username: username,
        permissions: CloudPermissions.member,
        scope: '/',
        rules: FamilyLayout.memberRules(username),
      ),
      password: password,
      actingPassword: actingPassword,
    );
    try {
      await verifyIsolation(username, password);
    } catch (e) {
      final created = (await backend.listUsers())
          .where((u) => u.username == username)
          .firstOrNull;
      if (created != null) {
        await backend.deleteUser(created, actingPassword: actingPassword);
      }
      throw CloudException(
        'The account could not be proven isolated, so it was removed. $e',
      );
    }
    await setQuota(username, quota);
    await _requirePasswordChange(username);
  }

  /// The password just set is provisional.
  Future<void> _requirePasswordChange(String username) async {
    await _writeMember(
      FamilyLayout.homeOf(username),
      username,
      await _book(),
      null,
      mustChangePassword: true,
    );
  }

  Future<void> verifyIsolation(String username, String password) async {
    final member = signInAs(username, password);
    try {
      for (final path in [
        '/',
        FamilyLayout.usersRoot,
        FamilyLayout.adminData,
        FamilyLayout.homeOf('isolation-probe-$username'),
      ]) {
        try {
          await member.list(path);
        } on CloudException catch (e) {
          if (e.isForbidden) continue;
          rethrow;
        }
        throw CloudException('The account can open $path.');
      }
      await member.list(FamilyLayout.homeOf(username));
      await member.list(FamilyLayout.shared);
    } finally {
      member.close();
    }
  }

  /// Applies the member rules to an account that is not isolated. Files stay
  /// where they are.
  Future<void> isolate(CloudUser user, {required String actingPassword}) async {
    if (user.isAdmin) throw const CloudException('Administrators are not isolated.');
    final invalid = FamilyLayout.validateUsername(user.username);
    if (invalid != null) throw CloudException(invalid);
    await setUp();
    await backend.createFolder(FamilyLayout.homeOf(user.username));
    await backend.setUserAccess(
      user.copyWith(
        scope: '/',
        rules: FamilyLayout.memberRules(user.username),
        permissions: CloudPermissions.member,
        hideDotfiles: false,
      ),
      actingPassword: actingPassword,
    );
    final now = (await backend.listUsers()).where((u) => u.id == user.id).first;
    if (isolationOf(now) != Isolation.isolated) {
      throw const CloudException('The server did not apply the isolation rules.');
    }
    await publish(user.username, await _book());
  }

  /// Whether [user] may make public links. Their existing links stop working
  /// while it is forbidden.
  Future<void> setSharing(
    CloudUser user, {
    required bool allowed,
    required String actingPassword,
  }) => backend.setUserAccess(
    user.copyWith(permissions: user.permissions.withSharing(allowed)),
    actingPassword: actingPassword,
  );

  /// For a member this password is provisional, and the account is allowed to
  /// change it.
  Future<void> setPassword(
    CloudUser user, {
    required String password,
    required String actingPassword,
  }) async {
    final member = !user.isAdmin && user.username != adminName;
    await backend.setUserPassword(
      user,
      password: password,
      actingPassword: actingPassword,
      allowOwnChange: member,
    );
    if (member &&
        FamilyLayout.validateUsername(user.username) == null &&
        await backend.exists(FamilyLayout.homeOf(user.username))) {
      await _requirePasswordChange(user.username);
    }
  }

  /// Removes the account only: its files stay on the server.
  Future<void> deleteMember(CloudUser user, {required String actingPassword}) async {
    if (user.username == adminName) {
      throw const CloudException('You cannot delete your own account.');
    }
    final users = await backend.listUsers();
    if (user.isAdmin && users.where((u) => u.isAdmin).length <= 1) {
      throw const CloudException('The last administrator cannot be deleted.');
    }
    await backend.deleteUser(user, actingPassword: actingPassword);
    await _revokeSharesOf(user);
    final book = await _book();
    if (book.users.remove(user.username) != null) await _saveBook(book);
  }

  /// The links of a deleted account serve nothing: tidied up when possible.
  Future<void> _revokeSharesOf(CloudUser user) async {
    try {
      for (final share in await backend.listShares()) {
        if (share.userId == user.id) await backend.deleteShare(share.hash);
      }
    } on CloudException {
      // They stay listed in "My shared links", where they can be revoked.
    }
  }
}
