import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/storage/secure_store.dart';
import '../services/cloud/cloud_backend.dart';
import '../services/family/quota.dart';
import '../services/family/session.dart';
import 'cloud_providers.dart';
import 'core_providers.dart';

/// Who is signed in. [session] is null while loading or signed out.
class SessionState {
  const SessionState({this.session, this.loading = false, this.error});

  final CloudSession? session;
  final bool loading;
  final Object? error;
}

final sessionProvider = NotifierProvider<SessionNotifier, SessionState>(
  SessionNotifier.new,
);

/// Gates every administration feature.
final isAdminProvider = Provider<bool>(
  (ref) => ref.watch(sessionProvider).session?.isAdmin ?? false,
);

final quotaGuardProvider = Provider<QuotaGuard?>((ref) {
  final backend = ref.watch(cloudBackendProvider);
  final session = ref.watch(sessionProvider).session;
  return backend == null || session == null
      ? null
      : QuotaGuard(backend, session);
});

class SessionNotifier extends Notifier<SessionState> {
  static const cacheKey = 'cloud.session';

  int _generation = 0;

  @override
  SessionState build() {
    final backend = ref.watch(cloudBackendProvider);
    final generation = ++_generation;
    if (backend == null) return const SessionState();
    unawaited(Future(() => _load(backend, generation)));
    return const SessionState(loading: true);
  }

  /// Asks the server again for everything.
  Future<void> refresh() async {
    final backend = ref.read(cloudBackendProvider);
    if (backend != null) await _load(backend, ++_generation);
  }

  /// Reads the rights of the account again: an administrator may have changed
  /// them while this app was open. The session only changes when they did.
  Future<void> refreshPermissions() async {
    final backend = ref.read(cloudBackendProvider);
    final session = state.session;
    if (backend == null || session == null) return;
    final generation = _generation;
    try {
      final user = await backend.currentUser();
      if (_stale(generation) || !identical(state.session, session)) return;
      // Another role means other folders and screens: start over.
      if (user.isAdmin != session.isAdmin) return await refresh();
      final updated = session.withRights(user);
      if (updated.canShare == session.canShare &&
          updated.canRename == session.canRename) {
        return;
      }
      state = SessionState(session: updated);
      await ref
          .read(secureStoreProvider)
          .write(cacheKey, jsonEncode(updated.toJson()));
    } catch (_) {
      // Server asleep or out of reach: what is known stays.
    }
  }

  bool _stale(int generation) => !ref.mounted || generation != _generation;

  Future<void> _load(CloudBackend backend, int generation) async {
    CloudSession? cached;
    try {
      final store = ref.read(secureStoreProvider);
      final username = await store.read(
        SecureStore.fileBrowserKey(FileBrowserSecret.username),
      );
      if (_stale(generation)) return;
      if (username == null || username.isEmpty) {
        state = const SessionState();
        return;
      }
      // The last answer of the server for this very account keeps the app
      // usable while the NAS sleeps. It is checked again below.
      cached = CloudSession.fromCache(
        await store.read(cacheKey),
        backend.baseUrl.toString(),
        username,
      );
      if (_stale(generation)) return;
      if (cached != null) state = SessionState(session: cached);
      final session = await CloudSession.resolve(backend, username);
      if (_stale(generation)) return;
      await store.write(cacheKey, jsonEncode(session.toJson()));
      if (_stale(generation)) return;
      state = SessionState(session: session);
    } on CloudAuthException catch (e) {
      if (_stale(generation)) return;
      state = SessionState(error: e);
      await ref.read(secureStoreProvider).delete(cacheKey);
    } catch (e) {
      if (_stale(generation)) return;
      state = cached != null
          ? SessionState(session: cached)
          : SessionState(error: e);
    }
  }
}
