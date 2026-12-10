import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/log_entry.dart';
import '../data/models/node.dart';
import 'log_provider.dart';
import 'ssh_providers.dart';
import 'ssh_vault_provider.dart';

final nodeConfigsProvider =
    NotifierProvider<NodeConfigsNotifier, Map<NodeKind, NodeConfig>>(
      NodeConfigsNotifier.new,
    );

/// Connection settings of both nodes, as stored for the administrator signed
/// in. Empty for anyone else.
class NodeConfigsNotifier extends Notifier<Map<NodeKind, NodeConfig>> {
  @override
  Map<NodeKind, NodeConfig> build() {
    final configs = ref.watch(
      sshProfileProvider.select((s) => s.profile.configs),
    );
    return {
      for (final node in NodeKind.values)
        node: configs[node] ?? const NodeConfig(),
    };
  }

  NodeConfig of(NodeKind node) => state[node] ?? const NodeConfig();

  Future<void> save(NodeKind node, NodeConfig config) async {
    final previous = of(node);
    await ref
        .read(sshProfileProvider.notifier)
        .edit((p) => p.withConfig(node, config));
    if (previous != config) {
      ref.read(sshServiceProvider).disconnect(node);
      ref.read(activitySinkProvider)(
        LogLevel.info,
        LogCategory.app,
        'Connection settings of the ${node.label} updated '
        '(${config.username}@${config.address})',
      );
    }
  }
}
