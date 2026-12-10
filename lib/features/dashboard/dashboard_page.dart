import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';
import '../../core/widgets/page_scaffold.dart';
import '../../data/models/node.dart';
import '../../providers/auto_shutdown_provider.dart';
import '../../providers/lock_provider.dart';
import '../../providers/presence_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/ssh_providers.dart';
import '../shell/home_shell.dart';
import 'auto_shutdown_card.dart';
import 'health_card.dart';
import 'node_status_card.dart';

const _refreshChoices = [0, 10, 30, 60, 300];

String _refreshLabel(int seconds) => switch (seconds) {
  0 => 'Off',
  < 60 => '$seconds s',
  _ => '${seconds ~/ 60} min',
};

class DashboardPage extends ConsumerStatefulWidget {
  const DashboardPage({super.key});

  @override
  ConsumerState<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends ConsumerState<DashboardPage>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _active = true;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = ActiveTabScope.isActive(context);
    if (active != _active) {
      _active = active;
      if (active) unawaited(_refresh());
      _schedule();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (foreground == _foreground) return;
    _foreground = foreground;
    if (foreground && _active) unawaited(_refresh());
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    final seconds = ref.read(settingsProvider).autoRefreshSeconds;
    if (seconds <= 0 || !_active || !_foreground) return;
    _timer = Timer.periodic(Duration(seconds: seconds), (_) {
      if (ref.read(appLockProvider).locked) return;
      // Nobody is there: reading the NAS again would only keep it awake.
      if (!ref.read(presenceProvider)) return;
      // Another page covers this one: nothing to refresh.
      if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
      unawaited(_refresh());
    });
  }

  Future<void> _refresh() async {
    ref.invalidate(autoShutdownProvider);
    await Future.wait([
      for (final node in NodeKind.values)
        ref.read(nodeStatsProvider(node).notifier).refresh(),
    ]);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(settingsProvider.select((s) => s.autoRefreshSeconds), (_, _) {
      _schedule();
    });
    // Back after a pause: show the present state.
    ref.listen(presenceProvider, (before, present) {
      if (present && before == false && _active && _foreground) {
        unawaited(_refresh());
      }
    });
    if (_timer == null && _active) _schedule();
    final seconds = ref.watch(settingsProvider.select((s) => s.autoRefreshSeconds));

    return PageScaffold(
      title: 'Dashboard',
      actions: [
        PopupMenuButton<int>(
          tooltip: 'Auto refresh',
          initialValue: seconds,
          onSelected: (v) => ref
              .read(settingsProvider.notifier)
              .change((s) => s.copyWith(autoRefreshSeconds: v)),
          itemBuilder: (_) => [
            for (final v in _refreshChoices)
              CheckedPopupMenuItem(
                value: v,
                checked: v == seconds,
                child: Text('Auto refresh: ${_refreshLabel(v)}'),
              ),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Icon(seconds == 0 ? Icons.sync_disabled : Icons.autorenew, size: 20),
                const SizedBox(width: 4),
                Text(_refreshLabel(seconds)),
              ],
            ),
          ),
        ),
        IconButton(
          tooltip: 'Refresh now',
          icon: const Icon(Icons.refresh),
          onPressed: _refresh,
        ),
      ],
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: const PageBody(
          children: [
            HealthCard(),
            SizedBox(height: 16),
            AutoShutdownCard(),
            SizedBox(height: 16),
            ResponsiveWrap(
              minItemWidth: 440,
              children: [
                NodeStatusCard(node: NodeKind.nas),
                NodeStatusCard(node: NodeKind.pi),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
