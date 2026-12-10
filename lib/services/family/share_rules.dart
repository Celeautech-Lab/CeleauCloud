/// What may be shared by link, and when a link has to go.
library;

import '../cloud/cloud_backend.dart';
import 'family_layout.dart';
import 'session.dart';

/// Why [path] cannot be shared by [session], or null when it can.
String? shareProblem(CloudSession session, String path) {
  final p = normalizeFbPath(path);
  if (p == '/') {
    return 'The whole Cloud cannot be shared. Share a file or a folder inside '
        'it.';
  }
  if (p == FamilyLayout.usersRoot ||
      p == session.home ||
      fbPath.dirname(p) == FamilyLayout.usersRoot) {
    return 'A whole personal folder cannot be shared: it holds the trash. Share '
        'a file or a folder inside it.';
  }
  if (!session.canBrowse(p)) return 'This cannot be shared.';
  return null;
}

/// Removes the links to [paths] and to what is below them, as far as the
/// account may. A link follows a path, not a file: after a rename, whatever
/// takes the old name would be served. Returns how many were removed.
Future<int> revokeSharesUnder(
  CloudBackend backend,
  Iterable<String> paths,
) async {
  final gone = paths.map(normalizeFbPath).toList();
  if (gone.isEmpty) return 0;
  final List<CloudShare> shares;
  try {
    shares = await backend.listShares();
  } on CloudException catch (e) {
    // An account that may not share has no link to remove.
    if (e.isForbidden) return 0;
    rethrow;
  }
  if (shares.isEmpty) return 0;
  // An administrator also gets the links of others, whose paths start at the
  // root of their own account.
  final me = await backend.currentUser();
  final scopes = <int, String>{
    if (me.isAdmin)
      for (final u in await backend.listUsers()) u.id: u.scope,
  };
  String global(String? scope, String path) {
    final root = normalizeFbPath(scope == null || scope == '.' ? '/' : scope);
    final p = normalizeFbPath(path);
    return root == '/' ? p : normalizeFbPath('$root$p');
  }

  final targets = [for (final p in gone) global(scopes[me.id], p)];
  var removed = 0;
  for (final share in shares) {
    // A link of a deleted account serves nothing any more.
    if (me.isAdmin && !scopes.containsKey(share.userId)) continue;
    final at = global(scopes[share.userId], share.path);
    if (!targets.any((t) => FamilyLayout.isWithinOrEqual(t, at))) continue;
    try {
      await backend.deleteShare(share.hash);
      removed++;
    } on CloudException catch (e) {
      if (!e.isNotFound) rethrow;
    }
  }
  return removed;
}
