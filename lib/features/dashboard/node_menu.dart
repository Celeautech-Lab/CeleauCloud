import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models/node.dart';
import '../../providers/nodes_provider.dart';
import '../../services/node_actions.dart';
import '../control/action_flows.dart';
import '../settings/node_settings_page.dart';
import '../settings/settings_page.dart';

enum NodeEntry {
  shutdown('Shut down', Icons.power_settings_new),
  reboot('Reboot', Icons.restart_alt),
  update('System update', Icons.system_update_alt),
  syncScript('Sync script', Icons.sync),
  connection('SSH connection', Icons.settings_ethernet),
  commands('Commands', Icons.code);

  const NodeEntry(this.label, this.icon);

  final String label;
  final IconData icon;

  /// The NAS entry also holds its folders and USB settings, not only commands.
  String labelFor(NodeKind node) =>
      this == commands && node == NodeKind.nas ? 'Commands & folders' : label;

  /// Acts on the device itself: needs a connection.
  bool get needsConnection =>
      this == shutdown || this == reboot || this == update;

  /// The menu of each card, most used first. Shutting the Pi down is the rarest
  /// and the most costly to undo: last.
  static List<NodeEntry> of(NodeKind node) => node == NodeKind.nas
      ? const [shutdown, reboot, update, connection, commands]
      : const [update, reboot, syncScript, connection, commands, shutdown];
}

/// The ⋮ menu of a device card: power, updates and the settings of that device.
class NodeMenu extends ConsumerWidget {
  const NodeMenu({super.key, required this.node});

  final NodeKind node;

  Future<void> _run(BuildContext context, WidgetRef ref, NodeEntry entry) async {
    switch (entry) {
      case NodeEntry.shutdown:
        await powerFlow(context, ref, node, PowerAction.shutdown);
      case NodeEntry.reboot:
        await powerFlow(context, ref, node, PowerAction.reboot);
      case NodeEntry.update:
        await updateFlow(context, ref, node);
      case NodeEntry.syncScript:
        await SettingsPage.openSyncSettings(context);
      case NodeEntry.connection:
        await NodeSettingsPage.open(context, node);
      case NodeEntry.commands:
        await NodeCommandsPage.open(context, node);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final configured = ref.watch(
      nodeConfigsProvider.select((m) => m[node]?.isConfigured ?? false),
    );
    return PopupMenuButton<NodeEntry>(
      tooltip: 'Actions on the ${node.label}',
      onSelected: (entry) => _run(context, ref, entry),
      itemBuilder: (_) => [
        for (final entry in NodeEntry.of(node))
          PopupMenuItem(
            value: entry,
            enabled: configured || !entry.needsConnection,
            child: Row(
              children: [
                Icon(entry.icon, size: 20),
                const SizedBox(width: 12),
                Flexible(child: Text(entry.labelFor(node))),
              ],
            ),
          ),
      ],
    );
  }
}
