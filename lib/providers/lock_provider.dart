import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/log_entry.dart';
import '../services/security/app_lock.dart';
import 'core_providers.dart';
import 'log_provider.dart';
import 'ssh_providers.dart';
import 'ssh_vault_provider.dart';

class AppLockState {
  const AppLockState({
    required this.enabled,
    required this.locked,
    this.type,
    this.account,
    this.offerSetup = false,
    this.failedAttempts = 0,
    this.retryAt,
  });

  final bool enabled;
  final bool locked;
  final LockType? type;

  /// The last account signed in on this device (see
  /// [AppLockService.accountId]); its lock is the one asked.
  final String? account;

  /// The signed-in account has no lock and has not refused one.
  final bool offerSetup;
  final int failedAttempts;

  /// After repeated failures, unlocking is refused until this time.
  final DateTime? retryAt;

  AppLockState copyWith({
    bool? enabled,
    bool? locked,
    LockType? type,
    String? account,
    bool? offerSetup,
    int? failedAttempts,
    DateTime? retryAt,
    bool clearRetryAt = false,
  }) => AppLockState(
    enabled: enabled ?? this.enabled,
    locked: locked ?? this.locked,
    type: type ?? this.type,
    account: account ?? this.account,
    offerSetup: offerSetup ?? this.offerSetup,
    failedAttempts: failedAttempts ?? this.failedAttempts,
    retryAt: clearRetryAt ? null : (retryAt ?? this.retryAt),
  );
}

enum UnlockResult { success, wrong, throttled }

final appLockProvider = NotifierProvider<AppLockNotifier, AppLockState>(
  AppLockNotifier.new,
);

/// One lock per account of this device. Which account was last signed in and
/// whether it has a lock are not secrets and live in shared_preferences so the
/// lock screen can be shown synchronously at launch; the credential hash itself
/// is in secure storage. Signing out keeps the lock of the account.
class AppLockNotifier extends Notifier<AppLockState> {
  static const _kAccount = 'applock.account';

  /// The single lock of earlier versions.
  static const _kEnabled = 'applock.enabled';
  static const _kType = 'applock.type';
  static const _freeAttempts = 5;

  static String _typeKey(String account) => 'applock.$account.type';
  static String _declinedKey(String account) => 'applock.$account.declined';

  static LockType? _parse(String? name) =>
      LockType.values.where((t) => t.name == name).firstOrNull;

  @override
  AppLockState build() {
    final prefs = ref.read(sharedPreferencesProvider);
    if (prefs.getBool(_kEnabled) ?? false) {
      return AppLockState(
        enabled: true,
        locked: true,
        type: _parse(prefs.getString(_kType)),
      );
    }
    final account = prefs.getString(_kAccount);
    final typeName = account == null ? null : prefs.getString(_typeKey(account));
    return AppLockState(
      enabled: typeName != null,
      locked: typeName != null,
      type: _parse(typeName),
      account: account,
    );
  }

  AppLockService get _service => ref.read(appLockServiceProvider);

  /// Whose credential is asked: null for the lock of an earlier version.
  String? get _slot =>
      (ref.read(sharedPreferencesProvider).getBool(_kEnabled) ?? false)
      ? null
      : state.account;

  /// An account is signed in. Another account's lock is asked at once.
  Future<void> signedInAs(String account) async {
    final prefs = ref.read(sharedPreferencesProvider);
    if (prefs.getBool(_kEnabled) ?? false) {
      await _service.adopt(account);
      await prefs.setString(
        _typeKey(account),
        prefs.getString(_kType) ?? LockType.pin.name,
      );
      await prefs.setString(_kAccount, account);
      await prefs.remove(_kEnabled);
      await prefs.remove(_kType);
      state = state.copyWith(account: account);
      return;
    }
    final type = _parse(prefs.getString(_typeKey(account)));
    // Switching must never open a locked app.
    if (state.locked && type == null) return;
    final offer = type == null && !(prefs.getBool(_declinedKey(account)) ?? false);
    if (account == state.account) {
      if (offer != state.offerSetup) state = state.copyWith(offerSetup: offer);
      return;
    }
    await prefs.setString(_kAccount, account);
    state = AppLockState(
      enabled: type != null,
      locked: type != null,
      type: type,
      account: account,
      offerSetup: offer,
      failedAttempts: state.failedAttempts,
      retryAt: state.retryAt,
    );
  }

  /// The user wants no lock for this account.
  Future<void> declineSetup() async {
    final account = state.account;
    if (account != null) {
      await ref
          .read(sharedPreferencesProvider)
          .setBool(_declinedKey(account), true);
    }
    state = state.copyWith(offerSetup: false);
  }

  Future<UnlockResult> unlock(String secret) async {
    final retryAt = state.retryAt;
    if (retryAt != null && DateTime.now().isBefore(retryAt)) {
      return UnlockResult.throttled;
    }
    final slot = _slot;
    final ok = await _service.verify(slot, secret);
    // The account may have changed while hashing.
    if (slot != _slot) return UnlockResult.wrong;
    if (ok) {
      // Opens the SSH settings encrypted with this PIN. Queued before the app
      // unlocks, so that whoever reads them next waits for it.
      if (slot != null) {
        unawaited(
          ref.read(sshVaultProvider).unlock(slot, secret).catchError((Object _) {
            ref.read(activitySinkProvider)(
              LogLevel.error,
              LogCategory.security,
              'The SSH settings of this account could not be opened',
            );
          }),
        );
      }
      state = state.copyWith(locked: false, failedAttempts: 0, clearRetryAt: true);
      return UnlockResult.success;
    }
    final failures = state.failedAttempts + 1;
    DateTime? next;
    if (failures >= _freeAttempts) {
      // 30 s, 60 s, 120 s ... capped at 15 minutes.
      final seconds = (30 * (1 << (failures - _freeAttempts))).clamp(30, 900);
      next = DateTime.now().add(Duration(seconds: seconds));
    }
    state = state.copyWith(failedAttempts: failures, retryAt: next);
    ref.read(activitySinkProvider)(
      LogLevel.error,
      LogCategory.security,
      'Wrong App Lock ${state.type?.label ?? 'credential'} ($failures failed attempt${failures > 1 ? 's' : ''})',
    );
    return UnlockResult.wrong;
  }

  void lock() {
    if (state.enabled) state = state.copyWith(locked: true);
  }

  /// Sets the lock of the current account.
  Future<void> enable(LockType type, String secret) async {
    final prefs = ref.read(sharedPreferencesProvider);
    final account = state.account;
    // SSH settings encrypted with a former lock move to the new one first; a
    // copy under the former one stays until the new lock is saved.
    if (account != null) {
      await ref.read(sshVaultProvider).rekey(account, secret);
    }
    await _service.setCredential(account, type, secret);
    if (account == null) {
      await prefs.setBool(_kEnabled, true);
      await prefs.setString(_kType, type.name);
    } else {
      await prefs.setString(_typeKey(account), type.name);
      await prefs.remove(_declinedKey(account));
    }
    if (account != null) {
      await ref.read(sshVaultProvider).unlock(account, secret);
    }
    state = AppLockState(enabled: true, locked: false, type: type, account: account);
    ref.read(activitySinkProvider)(
      LogLevel.info,
      LogCategory.security,
      'App Lock enabled (${type.label})',
    );
  }

  Future<void> disable() async {
    final prefs = ref.read(sharedPreferencesProvider);
    final account = state.account;
    if (account != null) await ref.read(sshVaultProvider).removeLock(account);
    await _service.clear(_slot);
    await prefs.remove(_kEnabled);
    await prefs.remove(_kType);
    if (account != null) {
      await prefs.remove(_typeKey(account));
      await prefs.setBool(_declinedKey(account), true);
    }
    state = AppLockState(enabled: false, locked: false, account: account);
    ref.read(activitySinkProvider)(
      LogLevel.info,
      LogCategory.security,
      'App Lock disabled',
    );
  }

  Future<bool> hasLock(String account) => _service.isConfigured(account);

  /// Encrypts the SSH settings of [account] with its lock, given [secret].
  /// False when the secret is wrong or nothing ends up encrypted.
  Future<bool> sealFor(String account, String secret) async {
    if (!await _service.verify(account, secret)) return false;
    final vault = ref.read(sshVaultProvider);
    await vault.unlock(account, secret);
    return vault.isSealed(account);
  }

  /// [account] (the current one by default) is removed from this device.
  ///
  /// Its SSH settings are erased with its lock, unless [keepSsh]: they then
  /// stay encrypted, and the lock stays too, to open them at the next sign-in.
  /// They are never left in clear.
  Future<void> forgetAccount({String? account, bool keepSsh = false}) async {
    final prefs = ref.read(sharedPreferencesProvider);
    final target = account ?? state.account;
    final vault = ref.read(sshVaultProvider);
    if (keepSsh) {
      if (target == null ||
          !await _service.isConfigured(target) ||
          !await vault.isSealed(target)) {
        throw StateError(
          'The SSH settings are not encrypted: they cannot be kept.',
        );
      }
      vault.forgetKey(target);
    } else if (target != null) {
      await vault.erase(target);
      await _service.clear(target);
      await prefs.remove(_typeKey(target));
      await prefs.remove(_declinedKey(target));
    }
    // The single lock of earlier versions, never given to an account.
    if (prefs.getBool(_kEnabled) ?? false) await _service.clear(null);
    await prefs.remove(_kEnabled);
    await prefs.remove(_kType);
    await prefs.remove(_kAccount);
    state = const AppLockState(enabled: false, locked: false);
  }

  Future<bool> verify(String secret) async {
    final slot = _slot;
    final ok = await _service.verify(slot, secret);
    if (ok && slot != null) {
      await ref.read(sshVaultProvider).unlock(slot, secret);
    }
    return ok;
  }

  /// Forget everything about the lock (used by "Reset app").
  void resetState() {
    ref.read(sshVaultProvider).forgetKeys();
    state = const AppLockState(enabled: false, locked: false);
  }
}
