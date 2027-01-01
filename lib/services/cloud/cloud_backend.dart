import 'dart:io';
import 'dart:typed_data';

import '../../core/utils/cancel_token.dart';
import '../filebrowser/fb_models.dart';
import 'cloud_share.dart';
import 'cloud_user.dart';

export '../../core/utils/cancel_token.dart';
export '../filebrowser/fb_models.dart';
export 'cloud_errors.dart';
export 'cloud_share.dart';
export 'cloud_user.dart';

/// Everything the app needs from the file server. Screens and services use
/// this interface only, so the server software can be replaced later (today:
/// FileBrowser, see `services/filebrowser/`).
///
/// Paths are absolute inside the account's root (`normalizeFbPath`). Failures
/// are `CloudException`s. The item models are the app's own, despite their
/// historical `Fb` prefix.
abstract interface class CloudBackend {
  Uri get baseUrl;

  /// True when the server answers (no authentication needed).
  Future<bool> isHealthy({Duration timeout});

  /// Clock of the server, for anything that deletes data by age.
  Future<DateTime> serverTime();

  // --- Account -----------------------------------------------------------------

  /// Authenticates now (requests also do it on their own when needed).
  Future<void> signIn();

  /// Signs in again and lists the root folder.
  Future<FbListing> testConnection();

  /// The signed-in account as the server describes it, never from a cache.
  Future<CloudUser> currentUser();

  /// Lets the account reach dot files (trash, app data). The app hides them.
  Future<void> showDotFiles(CloudUser user);

  // --- Browsing ----------------------------------------------------------------

  Future<FbListing> list(String path);

  Future<FbItem> stat(String path);

  /// SHA-256 of a file computed by the server, as lowercase hex.
  Future<String?> sha256(String path);

  Future<bool> exists(String path);

  /// Every file and folder below [path] (not [path] itself), with sizes.
  Future<List<FbItem>> listRecursive(String path);

  Stream<FbItem> search(String scope, String query);

  Future<FbUsage> usage(String path);

  // --- Changes -------------------------------------------------------------------

  /// Like `mkdir -p`.
  Future<void> createFolder(String path);

  Future<void> rename(String path, String newName);

  /// Moves into [folder], keeping the name. Never overwrites.
  Future<void> move(String path, String folder);

  /// Copies into [folder]; a suffix is added if the name is taken.
  Future<void> copy(String path, String folder);

  /// Moves [from] to exactly [to]. Never overwrites.
  Future<void> moveTo(String from, String to);

  /// **Permanent** deletion, folders included. Only the trash, the app's own
  /// temporary files and the deletion of a member's folder may call it.
  Future<void> delete(String path);

  /// Writes a small file. Fails with 409 when it exists, unless [overwrite].
  Future<void> writeBytes(
    String path,
    List<int> bytes, {
    bool overwrite = false,
  });

  // --- Resumable uploads -----------------------------------------------------

  /// Bytes already received for an unfinished upload at [path], or null when
  /// the server has no resumable upload there.
  Future<int?> uploadOffset(String path);

  /// Creates [path] and opens an upload of [length] bytes into it.
  Future<void> createUpload(
    String path, {
    required int length,
    bool overwrite = false,
  });

  /// Sends [length] bytes at [offset] and returns the new offset.
  Future<int> appendUpload(
    String path, {
    required int offset,
    required int length,
    required Stream<List<int>> data,
    required void Function(int sentBytes) onProgress,
    required CancelToken cancel,
  });

  // --- Content ---------------------------------------------------------------------

  Future<void> download({
    required String path,
    required File target,
    required void Function(int receivedBytes) onProgress,
    required CancelToken cancel,
  });

  /// A ZIP of [names] (files or folders, relative to [folder]), built by the
  /// server. An empty list means the whole folder.
  Future<void> downloadArchive({
    required String folder,
    required List<String> names,
    required File target,
    required void Function(int receivedBytes) onProgress,
    required CancelToken cancel,
  });

  /// Whole content of a small file.
  Future<Uint8List> readBytes(String path, {int maxBytes});

  /// Server-generated preview, or null when there is none.
  Future<Uint8List?> preview(String path, {bool big, int maxBytes});

  /// Raw response for the media proxy (supports `Range`).
  Future<HttpClientResponse> openRaw(String path, {String? range});

  // --- Public links --------------------------------------------------------------

  /// The links of the account; an administrator gets everyone's.
  Future<List<CloudShare>> listShares();

  /// A public link to [path]. No [lifetime] = permanent.
  Future<CloudShare> createShare(
    String path, {
    Duration? lifetime,
    String password = '',
  });

  Future<void> deleteShare(String hash);

  /// The page the link opens.
  Uri shareUrl(CloudShare share);

  // --- Accounts (administrators) -------------------------------------------------

  Future<List<CloudUser>> listUsers();

  /// [actingPassword] is the password of the signed-in administrator, required
  /// by the server for account changes.
  Future<void> createUser(
    CloudUser user, {
    required String password,
    required String actingPassword,
  });

  /// [allowOwnChange] (administrators only) lets the account change its
  /// password itself afterwards.
  Future<void> setUserPassword(
    CloudUser user, {
    required String password,
    required String actingPassword,
    bool allowOwnChange = false,
  });

  /// Rewrites scope, rules, permissions and the dot file setting of [user].
  Future<void> setUserAccess(CloudUser user, {required String actingPassword});

  Future<void> deleteUser(CloudUser user, {required String actingPassword});

  void close();
}
