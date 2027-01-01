/// Folder layout of the family cloud, and who may see what.
library;

import '../cloud/cloud_backend.dart';

abstract final class FamilyLayout {
  static const usersRoot = '/users';
  static const shared = '/Family';
  static const adminData = '/.celeau-admin';
  static const quotaBook = '$adminData/quotas.json';

  static String homeOf(String username) => '$usersRoot/$username';
  static String appData(String home) => fbPath.join(home, '.celeau');
  static String memberFile(String home) =>
      fbPath.join(appData(home), 'member.json');

  /// Folders the app manages itself and never shows while browsing.
  static const _appFolders = {
    '.trash',
    '.versions',
    '.celeau',
    '.celeau-admin',
  };

  static final _username = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,30}[A-Za-z0-9]$');

  /// Error message, or null when [name] can be a member (and folder) name.
  static String? validateUsername(String name) {
    if (!_username.hasMatch(name) || name.contains('..')) {
      return 'Use 2 to 32 letters, digits, ".", "-" or "_", starting and '
          'ending with a letter or a digit';
    }
    return null;
  }

  /// Server rules of a member: nothing, then their folder and the shared one.
  static List<CloudRule> memberRules(String username) => [
    const CloudRule.deny('/'),
    CloudRule.allow(homeOf(username)),
    const CloudRule.allow(shared),
  ];

  /// The account among [users] that the personal folder [name] belongs to, or
  /// that was given access to it or to a part of it. Null when nobody uses it.
  /// Capitals are ignored: better one folder kept than the wrong one deleted.
  static String? accountUsing(String name, Iterable<CloudUser> users) {
    final folder = homeOf(name).toLowerCase();
    bool inside(String path) =>
        isWithinOrEqual(folder, normalizeFbPath(path).toLowerCase());
    for (final user in users) {
      if (user.username.toLowerCase() == name.toLowerCase()) return user.username;
      final raw = user.scope.trim();
      if (inside(raw == '.' ? '/' : raw)) return user.username;
      if (user.rules.any((r) => r.allow && !r.regex && inside(r.path))) {
        return user.username;
      }
    }
    return null;
  }

  static bool isWithinOrEqual(String parent, String path) =>
      path == parent || fbPath.isWithin(parent, path);

  /// True for the app's own folders and unfinished uploads.
  static bool isAppPath(String path) => path
      .split('/')
      .any((s) => _appFolders.contains(s) || (s.startsWith('.') && s.endsWith('.part')));

  /// Whether [username] browses [path] in the app. Other members' folders are
  /// never shown, even to an administrator (who could technically read them).
  static bool isVisible(String path, String username) {
    final p = normalizeFbPath(path);
    if (isAppPath(p)) return false;
    if (p != usersRoot && !fbPath.isWithin(usersRoot, p)) return true;
    return isWithinOrEqual(homeOf(username), p);
  }
}

enum Isolation {
  administrator('Administrator'),
  isolated('Isolated'),
  restricted('Limited to its own folder scope'),
  exposed('NOT ISOLATED');

  const Isolation(this.label);
  final String label;
}

/// How well an account is kept away from the other members' folders.
Isolation isolationOf(CloudUser user) {
  if (user.isAdmin) return Isolation.administrator;
  final raw = user.scope.trim();
  final scope = normalizeFbPath(raw == '.' ? '/' : raw);
  if (scope == '/') {
    final expected = FamilyLayout.memberRules(user.username);
    final rules = user.rules;
    var same = rules.length == expected.length;
    for (var i = 0; same && i < rules.length; i++) {
      same = rules[i] == expected[i];
    }
    return same ? Isolation.isolated : Isolation.exposed;
  }
  // A narrower scope is fine unless it contains other members' folders.
  if (scope == FamilyLayout.usersRoot) return Isolation.exposed;
  if (fbPath.isWithin(FamilyLayout.usersRoot, scope) &&
      !FamilyLayout.isWithinOrEqual(FamilyLayout.homeOf(user.username), scope)) {
    return Isolation.exposed;
  }
  return user.rules.any((r) => r.allow) ? Isolation.exposed : Isolation.restricted;
}
