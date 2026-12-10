import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/wake/wake_service.dart';
import 'core_providers.dart';

/// Secure storage key of the wake service token.
const wakeTokenKey = 'wake.token';

final wakeUrlProvider = NotifierProvider<WakeUrlNotifier, String>(
  WakeUrlNotifier.new,
);

class WakeUrlNotifier extends Notifier<String> {
  static const prefsKey = 'wake.url';

  @override
  String build() => ref.read(sharedPreferencesProvider).getString(prefsKey) ?? '';

  Future<void> save(String url) async {
    final value = url.trim().replaceFirst(RegExp(r'/+$'), '');
    state = value;
    final prefs = ref.read(sharedPreferencesProvider);
    if (value.isEmpty) {
      await prefs.remove(prefsKey);
    } else {
      await prefs.setString(prefsKey, value);
    }
  }
}

/// The wake service, or null when no valid address is set.
final wakeServiceProvider = Provider<WakeService?>((ref) {
  final url = WakeService.parseUrl(ref.watch(wakeUrlProvider));
  if (url == null) return null;
  final store = ref.watch(secureStoreProvider);
  return WakeService(baseUrl: url, token: () => store.read(wakeTokenKey));
});

Future<void> saveWakeSettings(WidgetRef ref, String url, String newToken) async {
  if (newToken.trim().isNotEmpty) {
    await ref.read(secureStoreProvider).write(wakeTokenKey, newToken.trim());
  }
  await ref.read(wakeUrlProvider.notifier).save(url);
}

Future<void> removeWakeSettings(WidgetRef ref) async {
  await ref.read(secureStoreProvider).delete(wakeTokenKey);
  await ref.read(wakeUrlProvider.notifier).save('');
}
