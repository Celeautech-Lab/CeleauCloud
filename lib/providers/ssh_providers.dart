import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/constants.dart';
import '../data/models/node.dart';
import '../data/models/system_stats.dart';
import '../services/node_actions.dart';
import '../services/security/app_lock.dart';
import '../services/ssh/ssh_errors.dart';
import '../services/ssh/ssh_service.dart';
import '../services/stats/stats_parser.dart';
import 'core_providers.dart';
import 'log_provider.dart';
import 'nodes_provider.dart';
import 'session_provider.dart';
import 'settings_provider.dart';
import 'ssh_vault_provider.dart';

final sshServiceProvider = Provider<SshService>((ref) {
  final service = SshService(
    configOf: (node) => ref.read(nodeConfigsProvider)[node] ?? const NodeConfig(),
    secretsOf: (node) =>
        ref.read(sshProfileProvider.notifier).readNodeSecrets(node),
    hostKeys: ref.read(hostKeyStoreProvider),
    log: ref.read(activitySinkProvider),
    allowed: () => ref.read(isAdminProvider),
  );
  ref.onDispose(service.dispose);
  return service;
});

final nodeActionsProvider = Provider<NodeActions>(
  (ref) => NodeActions(
    ssh: ref.watch(sshServiceProvider),
    settings: () => ref.read(settingsProvider),
    log: ref.read(activitySinkProvider),
  ),
);

final appLockServiceProvider = Provider<AppLockService>(
  (ref) => AppLockService(ref.watch(secureStoreProvider)),
);

/// Live statistics of a node. A failure means "offline" for the dashboard.
final nodeStatsProvider =
    AsyncNotifierProvider.family<NodeStatsNotifier, SystemStats, NodeKind>(
      NodeStatsNotifier.new,
    );

class NodeStatsNotifier extends AsyncNotifier<SystemStats> {
  NodeStatsNotifier(this.node);

  final NodeKind node;

  @override
  Future<SystemStats> build() async {
    final config = ref.watch(nodeConfigsProvider.select((m) => m[node]));
    if (config == null || !config.isConfigured) {
      throw NodeNotConfiguredError(node);
    }
    final result = await ref
        .read(sshServiceProvider)
        .run(node, statsScript, timeout: Timeouts.stats);
    if (!result.stdout.contains('@@END')) {
      throw CommandFailedError(result.exitCode, result.output);
    }
    return StatsParser.parse(result.stdout);
  }

  /// Re-fetches while keeping the previous value visible.
  Future<void> refresh() async {
    ref.invalidateSelf();
    try {
      await future;
    } catch (_) {
      // The error is exposed through the provider state.
    }
  }
}
