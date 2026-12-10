import '../cloud/cloud_backend.dart';
import 'family_layout.dart';
import 'quota.dart';

/// Minimum of FileBrowser's default settings.
String? passwordRule(String value) =>
    value.length < 12 ? 'At least 12 characters' : null;

/// Replaces the password of the signed-in account, then forgets that it was
/// provisional. [remember] stores the new password on this device as soon as
/// the server accepted it.
Future<void> changeOwnPassword(
  CloudBackend backend, {
  required String current,
  required String next,
  required String home,
  required Future<void> Function(String password) remember,
}) async {
  await backend.setUserPassword(
    await backend.currentUser(),
    password: next,
    actingPassword: current,
  );
  await remember(next);
  // Only family folders have a status file.
  if (home == '/') return;
  final status = await MemberFile.read(backend, home);
  if (!status.mustChangePassword) return;
  await backend.writeBytes(
    FamilyLayout.memberFile(home),
    status.copyWith(mustChangePassword: false).encode(),
    overwrite: true,
  );
}
