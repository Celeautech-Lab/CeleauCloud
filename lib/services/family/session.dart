import 'dart:convert';

import '../cloud/cloud_backend.dart';
import 'family_layout.dart';

enum CloudRole { admin, standard }

/// Who is signed in, as the server said it.
class CloudSession {
  const CloudSession({
    required this.server,
    required this.username,
    required this.role,
    required this.home,
    this.shared,
    this.canRename = true,
    this.canShare = true,
  });

  final String server;
  final String username;
  final CloudRole role;

  /// Personal folder. `/` when the server has no family layout for the account.
  final String home;

  /// The shared "Family" folder, when the account can reach it.
  final String? shared;
  final bool canRename;

  /// Whether the account may make and manage links (the server needs both its
  /// "share" and "download" rights).
  final bool canShare;

  /// The same session with the rights the server gives [user] now.
  CloudSession withRights(CloudUser user) => CloudSession(
    server: server,
    username: username,
    role: role,
    home: home,
    shared: shared,
    canRename: user.permissions.rename,
    canShare: user.permissions.canShare,
  );

  bool get isAdmin => role == CloudRole.admin;
  bool get hasFamilyHome => home != '/';

  /// The folders the user browses from, the same for every role. The whole
  /// server is not one of them: the Cloud is not an administration tool.
  List<({String label, String root})> get views => !hasFamilyHome
      ? const [(label: 'Cloud', root: '/')]
      : [
          (label: 'My files', root: home),
          if (shared != null) (label: 'Family', root: shared!),
        ];

  /// The view root containing [path].
  String rootOf(String path) {
    for (final view in views) {
      if (view.root != '/' && FamilyLayout.isWithinOrEqual(view.root, path)) {
        return view.root;
      }
    }
    return views.any((v) => v.root == '/') ? '/' : home;
  }

  /// Whether the app may show [path] to this user.
  bool canBrowse(String path) =>
      FamilyLayout.isVisible(path, username) &&
      FamilyLayout.isWithinOrEqual(rootOf(path), path);

  Map<String, Object?> toJson() => {
    'server': server,
    'username': username,
    'role': role.name,
    'home': home,
    'shared': shared,
    'canRename': canRename,
    'canShare': canShare,
  };

  /// A cached session, only if it belongs to this very server and account.
  static CloudSession? fromCache(String? raw, String server, String username) {
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, Object?>;
      if (j['server'] != server || j['username'] != username) return null;
      return CloudSession(
        server: server,
        username: username,
        role: j['role'] == CloudRole.admin.name
            ? CloudRole.admin
            : CloudRole.standard,
        home: j['home'] as String? ?? '/',
        shared: j['shared'] as String?,
        canRename: j['canRename'] != false,
        canShare: j['canShare'] != false,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<bool> _reachable(CloudBackend backend, String path) async {
    try {
      return (await backend.stat(path)).isDir;
    } on CloudException catch (e) {
      if (e.isNotFound || e.isForbidden) return false;
      rethrow;
    }
  }

  /// Reads the role and the folders from the server. The role comes from the
  /// server permissions only.
  static Future<CloudSession> resolve(
    CloudBackend backend,
    String username,
  ) async {
    final user = await backend.currentUser();
    if (user.hideDotfiles) {
      try {
        await backend.showDotFiles(user);
      } on CloudException {
        // The trash will report it if it cannot be reached.
      }
    }
    final role = user.isAdmin ? CloudRole.admin : CloudRole.standard;
    final home = FamilyLayout.homeOf(user.username);
    final hasHome =
        FamilyLayout.validateUsername(user.username) == null &&
        await _reachable(backend, home);
    if (!hasHome && role == CloudRole.standard && !await _reachable(backend, '/')) {
      throw const CloudException(
        'This account has no folder on the server yet. Ask your administrator '
        'to set it up in "Family accounts".',
      );
    }
    final shared = hasHome && await _reachable(backend, FamilyLayout.shared);
    return CloudSession(
      server: backend.baseUrl.toString(),
      username: username,
      role: role,
      home: hasHome ? home : '/',
      shared: shared ? FamilyLayout.shared : null,
      canRename: user.permissions.rename,
      canShare: user.permissions.canShare,
    );
  }
}
