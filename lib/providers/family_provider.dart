import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/family/family_admin.dart';
import '../services/family/quota.dart';
import '../services/filebrowser/fb_client.dart';
import 'cloud_providers.dart';
import 'session_provider.dart';

/// Account management. Null unless an administrator is signed in.
final familyAdminProvider = Provider<FamilyAdmin?>((ref) {
  final backend = ref.watch(cloudBackendProvider);
  final session = ref.watch(sessionProvider.select((s) => s.session));
  if (backend == null || session == null || !session.isAdmin) return null;
  return FamilyAdmin(
    backend: backend,
    adminName: session.username,
    signInAs: (user, password) => FileBrowserClient(
      baseUrl: backend.baseUrl,
      credentials: () async => FbCredentials(user, password),
    ),
  );
});

/// Whether the signed-in member still uses the password chosen for them. The
/// flag is on the server; an unreachable server asks nothing.
final mustChangePasswordProvider = FutureProvider<bool>((ref) async {
  final backend = ref.watch(cloudBackendProvider);
  final session = ref.watch(sessionProvider.select((s) => s.session));
  if (backend == null || session == null) return false;
  if (session.isAdmin || !session.hasFamilyHome) return false;
  return (await MemberFile.read(backend, session.home)).mustChangePassword;
});

/// A warning when the quotas no longer fit on the server (a disk removed).
Future<String?> quotaWarning(Ref ref) async {
  final admin = ref.watch(familyAdminProvider);
  if (admin == null) return null;
  try {
    final allocation = await admin.allocation();
    return allocation.overcommitted ? allocation.overcommitWarning : null;
  } catch (_) {
    return null;
  }
}

/// The administrator password, only for an account that has none stored. It
/// is asked once and kept in memory until the app closes.
class AdminPassword extends Notifier<String?> {
  @override
  String? build() {
    ref.watch(cloudBackendProvider);
    return null;
  }

  void remember(String password) => state = password;
}

final adminPasswordProvider = NotifierProvider<AdminPassword, String?>(
  AdminPassword.new,
);
