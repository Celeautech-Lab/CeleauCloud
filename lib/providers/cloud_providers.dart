import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/models/log_entry.dart';
import '../data/storage/secure_store.dart';
import '../services/cloud/cloud_backend.dart';
import '../services/filebrowser/fb_client.dart';
import '../services/filebrowser/fb_media_proxy.dart';
import '../services/filebrowser/thumbnail_cache.dart';
import '../services/security/app_lock.dart';
import 'core_providers.dart';
import 'lock_provider.dart';
import 'log_provider.dart';

/// FileBrowser server URL. Not a secret: kept in shared_preferences. The
/// username and password live in secure storage only.
final fileBrowserUrlProvider = NotifierProvider<FileBrowserUrlNotifier, String>(
  FileBrowserUrlNotifier.new,
);

class FileBrowserUrlNotifier extends Notifier<String> {
  static const prefsKey = 'filebrowser.url';

  @override
  String build() => ref.read(sharedPreferencesProvider).getString(prefsKey) ?? '';

  Future<void> save(String url) async {
    final value = url.trim().replaceFirst(RegExp(r'/+$'), '');
    if (value == state) return;
    state = value;
    final prefs = ref.read(sharedPreferencesProvider);
    if (value.isEmpty) {
      await prefs.remove(prefsKey);
    } else {
      await prefs.setString(prefsKey, value);
    }
  }
}

/// Bumped whenever the stored credentials change, so the client (and its
/// in-memory JWT) is rebuilt.
final fileBrowserCredentialsRevisionProvider =
    NotifierProvider<_Counter, int>(_Counter.new);

class _Counter extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

/// Stored username, for display (the password is never read by the UI).
final fileBrowserUsernameProvider = FutureProvider<String?>((ref) async {
  ref.watch(fileBrowserCredentialsRevisionProvider);
  return ref
      .read(secureStoreProvider)
      .read(SecureStore.fileBrowserKey(FileBrowserSecret.username));
});

/// True when a password is stored.
final fileBrowserHasPasswordProvider = FutureProvider<bool>((ref) async {
  ref.watch(fileBrowserCredentialsRevisionProvider);
  final value = await ref
      .read(secureStoreProvider)
      .read(SecureStore.fileBrowserKey(FileBrowserSecret.password));
  return value != null && value.isNotEmpty;
});

/// The FileBrowser client, or null when no server URL is configured.
final cloudBackendProvider = Provider<CloudBackend?>((ref) {
  final url = ref.watch(fileBrowserUrlProvider);
  ref.watch(fileBrowserCredentialsRevisionProvider);
  if (url.isEmpty || FileBrowserClient.validateUrl(url) != null) return null;
  final store = ref.read(secureStoreProvider);
  final sink = ref.read(activitySinkProvider);
  final client = FileBrowserClient(
    baseUrl: Uri.parse(url),
    // Read from secure storage at each sign-in, never kept in a provider.
    credentials: () async {
      final c = await store.readFileBrowserCredentials();
      final user = c.username;
      if (user == null || user.isEmpty) return null;
      return FbCredentials(user, c.password ?? '');
    },
    log: (isError, message) => sink(
      isError ? LogLevel.error : LogLevel.info,
      LogCategory.files,
      message,
    ),
  );
  ref.onDispose(client.close);
  return client;
});

/// Configuration state shown by the Cloud tab.
enum CloudSetupState { notConfigured, ready }

final cloudSetupProvider = Provider<CloudSetupState>((ref) {
  final client = ref.watch(cloudBackendProvider);
  if (client == null) return CloudSetupState.notConfigured;
  final user = ref.watch(fileBrowserUsernameProvider);
  // While secure storage is being read, assume the stored account exists
  // (avoids flashing the setup screen at startup).
  if (!user.hasValue) return CloudSetupState.ready;
  final name = user.value;
  return name == null || name.isEmpty ? CloudSetupState.notConfigured : CloudSetupState.ready;
});

/// Loopback proxy feeding the media player (keeps the JWT out of URLs).
final fileBrowserMediaProxyProvider = Provider<FbMediaProxy?>((ref) {
  final client = ref.watch(cloudBackendProvider);
  if (client == null) return null;
  final proxy = FbMediaProxy(client);
  ref.onDispose(() => unawaited(proxy.stop()));
  return proxy;
});

/// Preview cache in the app's private cache folder.
final thumbnailCacheProvider = Provider<ThumbnailCache>(
  (ref) => ThumbnailCache(
    directory: () async =>
        Directory(p.join((await getApplicationCacheDirectory()).path, 'thumbnails')),
  ),
);

final thumbnailLoaderProvider = Provider<FbThumbnailLoader?>((ref) {
  final client = ref.watch(cloudBackendProvider);
  if (client == null) return null;
  return FbThumbnailLoader(
    client: client,
    cache: ref.watch(thumbnailCacheProvider),
    namespace: client.baseUrl.toString(),
  );
});

/// Saves URL and credentials. A changed server or account invalidates the
/// session and the thumbnail cache (so previews of one account are never
/// shown to another).
Future<void> saveFileBrowserSettings(
  WidgetRef ref, {
  required String url,
  required String username,
  String? newPassword,
}) async {
  final store = ref.read(secureStoreProvider);
  final previousUrl = ref.read(fileBrowserUrlProvider);
  final previous = await store.readFileBrowserCredentials();
  final userChanged = (previous.username ?? '') != username.trim();
  await store.writeFileBrowserSecret(FileBrowserSecret.username, username.trim());
  if (newPassword != null && newPassword.isNotEmpty) {
    await store.writeFileBrowserSecret(FileBrowserSecret.password, newPassword);
  }
  await ref.read(fileBrowserUrlProvider.notifier).save(url);
  final urlChanged = ref.read(fileBrowserUrlProvider) != previousUrl;
  if (urlChanged || userChanged) {
    await ref.read(thumbnailCacheProvider).clear();
  }
  ref.read(fileBrowserCredentialsRevisionProvider.notifier).bump();
  final host = Uri.tryParse(url)?.host ?? '';
  ref.read(activitySinkProvider)(
    LogLevel.info,
    LogCategory.security,
    'FileBrowser settings updated (${host.isEmpty ? 'no server' : host}'
    '${newPassword != null && newPassword.isNotEmpty ? ', password changed' : ''})',
  );
}

/// Forgets the password and the cached role; the address and user name stay.
Future<void> signOutFileBrowser(WidgetRef ref) async {
  final store = ref.read(secureStoreProvider);
  await store.writeFileBrowserSecret(FileBrowserSecret.password, null);
  await store.delete('cloud.session');
  await ref.read(thumbnailCacheProvider).clear();
  ref.read(fileBrowserCredentialsRevisionProvider.notifier).bump();
}

/// The account stored on this device, as the session and the App Lock name it.
Future<String?> storedAccountId(WidgetRef ref) async {
  final url = ref.read(fileBrowserUrlProvider);
  final user = (await ref.read(secureStoreProvider).readFileBrowserCredentials())
      .username;
  if (url.isEmpty || user == null || user.isEmpty) return null;
  return AppLockService.accountId(
    FileBrowserClient.normalizeBaseUrl(Uri.parse(url)).toString(),
    user,
  );
}

/// Forgets the server and the credentials, clears the preview cache. The SSH
/// settings of [account] go with its App Lock, unless [keepSsh] keeps them
/// encrypted.
Future<void> removeFileBrowserSettings(
  WidgetRef ref, {
  String? account,
  bool keepSsh = false,
}) async {
  await ref
      .read(appLockProvider.notifier)
      .forgetAccount(account: account, keepSsh: keepSsh);
  await ref.read(secureStoreProvider).deleteFileBrowserCredentials();
  await ref.read(secureStoreProvider).delete('cloud.session');
  await ref.read(fileBrowserUrlProvider.notifier).save('');
  await ref.read(thumbnailCacheProvider).clear();
  ref.read(fileBrowserCredentialsRevisionProvider.notifier).bump();
  ref.read(activitySinkProvider)(
    LogLevel.info,
    LogCategory.security,
    'FileBrowser server and credentials removed',
  );
}
