import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/constants.dart';
import 'core/theme/app_theme.dart';
import 'core/widgets/tv.dart';
import 'data/models/app_settings.dart';
import 'features/root_gate.dart';
import 'providers/core_providers.dart';
import 'providers/settings_provider.dart';

class CeleauCloudApp extends ConsumerWidget {
  const CeleauCloudApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(settingsProvider.select((s) => s.themeMode));
    return MaterialApp(
      title: AppInfo.name,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: switch (themeMode) {
        AppThemeMode.system => ThemeMode.system,
        AppThemeMode.light => ThemeMode.light,
        AppThemeMode.dark => ThemeMode.dark,
      },
      // A remote control needs a visible focus and its own key handling.
      builder: ref.watch(isTvProvider)
          ? (context, child) => TvShell(child: child!)
          : null,
      home: const RootGate(),
    );
  }
}
