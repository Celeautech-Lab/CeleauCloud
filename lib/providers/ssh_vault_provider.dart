/// The SSH settings of the account signed in, loaded only for an
/// administrator.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/log_entry.dart';
import '../data/models/node.dart';
import '../data/storage/host_key_store.dart';
import '../services/security/app_lock.dart';
import '../services/ssh/ssh_vault.dart';
import 'core_providers.dart';
import 'log_provider.dart';
import 'session_provider.dart';

final sshVaultProvider = Provider<SshVault>(
  (ref) => SshVault(
    ref.watch(secureStoreProvider),
    ref.watch(sharedPreferencesProvider),
  ),
);

/// The account signed in, as far as SSH is concerned.
final sshAccountProvider = Provider<({String id, bool admin})?>((ref) {
  final session = ref.watch(sessionProvider.select((s) => s.session));
  if (session == null) return null;
  return (
    id: AppLockService.accountId(session.server, session.username),
    admin: session.isAdmin,
  );
});

enum SshAccessStatus { closed, loading, open, locked, unreadable }

class SshAccess {
  const SshAccess(this.status, [this.profile = const SshProfile()]);

  final SshAccessStatus status;
  final SshProfile profile;
}

final sshProfileProvider = NotifierProvider<SshProfileNotifier, SshAccess>(
  SshProfileNotifier.new,
);

class SshProfileNotifier extends Notifier<SshAccess> {
  String? _account;
  int _generation = 0;
  Future<void> _loading = Future.value();

  @override
  SshAccess build() {
    final account = ref.watch(sshAccountProvider);
    final vault = ref.watch(sshVaultProvider);
    final changes = vault.changes.listen((changed) {
      if (changed == _account) _loading = _load(vault, ++_generation);
    });
    ref.onDispose(changes.cancel);
    final generation = ++_generation;
    _account = null;
    _loading = Future.value();
    if (account == null) return const SshAccess(SshAccessStatus.closed);
    if (!account.admin) {
      unawaited(Future(() => _eraseDemoted(vault, account.id)));
      return const SshAccess(SshAccessStatus.closed);
    }
    _account = account.id;
    // Not before `build` returned: loading sets the state.
    _loading = Future(() => _load(vault, generation));
    return const SshAccess(SshAccessStatus.loading);
  }

  bool _stale(int generation) => !ref.mounted || generation != _generation;

  Future<void> _load(SshVault vault, int generation) async {
    final account = _account;
    if (account == null || _stale(generation)) return;
    SshAccess next;
    try {
      await vault.adoptLegacy(account);
      next = SshAccess(
        SshAccessStatus.open,
        await vault.read(account) ?? const SshProfile(),
      );
    } on SshVaultLocked {
      next = const SshAccess(SshAccessStatus.locked);
    } catch (_) {
      next = const SshAccess(SshAccessStatus.unreadable);
    }
    if (!_stale(generation)) state = next;
  }

  /// The only automatic erasure: this very account lost its rights.
  Future<void> _eraseDemoted(SshVault vault, String account) async {
    if (!await vault.exists(account)) return;
    await vault.erase(account);
    if (!ref.mounted) return;
    ref.read(activitySinkProvider)(
      LogLevel.info,
      LogCategory.security,
      'SSH settings of this account erased from this device: it is no longer '
      'an administrator',
    );
  }

  /// Waits for the settings being loaded, including a reload that started
  /// meanwhile.
  Future<SshAccess> ready() async {
    Future<void> waited;
    do {
      waited = _loading;
      await waited;
    } while (!identical(waited, _loading));
    return state;
  }

  Future<void> edit(SshProfile Function(SshProfile current) change) async {
    await ready();
    final account = _account;
    if (account == null) {
      throw UnsupportedError(
        'SSH settings require a FileBrowser administrator account.',
      );
    }
    final next = await ref.read(sshVaultProvider).update(account, change);
    if (account == _account) state = SshAccess(SshAccessStatus.open, next);
  }

  Future<NodeSecrets> readNodeSecrets(NodeKind node) async {
    await ready();
    if (state.status == SshAccessStatus.locked) throw const SshVaultLocked();
    if (state.status == SshAccessStatus.unreadable) {
      throw const SshVaultUnreadable();
    }
    return state.profile.secretsOf(node);
  }

  Future<void> writeNodeSecret(
    NodeKind node,
    NodeSecret secret,
    String? value,
  ) => edit((p) => p.withSecret(node, secret, value));
}

/// Trusted host keys of the account signed in.
class _ProfileHostKeys implements HostKeyStore {
  _ProfileHostKeys(this._ref);

  final Ref _ref;

  @override
  TrustedHostKey? get(NodeKind node) =>
      _ref.read(sshProfileProvider).profile.hostKeys[node];

  @override
  Future<void> save(NodeKind node, TrustedHostKey key) => _ref
      .read(sshProfileProvider.notifier)
      .edit((p) => p.withHostKey(node, key));

  @override
  Future<void> forget(NodeKind node) => _ref
      .read(sshProfileProvider.notifier)
      .edit((p) => p.withHostKey(node, null));
}

final hostKeyStoreProvider = Provider<HostKeyStore>(_ProfileHostKeys.new);
