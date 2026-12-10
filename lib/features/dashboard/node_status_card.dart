import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/format.dart';
import '../../core/widgets/common.dart';
import '../../data/models/node.dart';
import '../../data/models/system_stats.dart';
import '../../services/storage/storage_layout.dart';
import '../../providers/nodes_provider.dart';
import '../../providers/ssh_providers.dart';
import '../../services/ssh/ssh_errors.dart';
import '../control/action_flows.dart';
import '../settings/node_settings_page.dart';
import 'node_menu.dart';

IconData nodeIcon(NodeKind node) =>
    node == NodeKind.pi ? Icons.developer_board : Icons.dns_outlined;

class NodeStatusCard extends ConsumerWidget {
  const NodeStatusCard({super.key, required this.node});

  final NodeKind node;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(nodeConfigsProvider.select((m) => m[node])) ??
        const NodeConfig();
    final theme = Theme.of(context);

    if (!config.isConfigured) {
      return SectionCard(
        title: node.label,
        icon: nodeIcon(node),
        subtitle: 'No connection configured',
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const StatusPill(status: NodeStatus.unconfigured),
            NodeMenu(node: node),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Add the Tailscale address, the SSH user and a key to monitor '
              'and control this device.',
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => NodeSettingsPage.open(context, node),
              icon: const Icon(Icons.settings_ethernet),
              label: const Text('Set up connection'),
            ),
          ],
        ),
      );
    }

    final stats = ref.watch(nodeStatsProvider(node));
    final status = stats.isLoading
        ? NodeStatus.checking
        : stats.hasError
        ? NodeStatus.offline
        : NodeStatus.online;
    final data = stats.hasError && !stats.isLoading ? null : stats.value;
    final subtitle = [
      if (data?.hostname != null) data!.hostname!,
      '${config.username}@${config.address}',
    ].join(' · ');

    return SectionCard(
      title: node.label,
      icon: nodeIcon(node),
      subtitle: subtitle,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          StatusPill(status: status),
          NodeMenu(node: node),
        ],
      ),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 200),
        alignment: Alignment.topCenter,
        child: switch ((data, stats.error)) {
          (final SystemStats d, _) when !stats.hasError || stats.isLoading =>
            _StatsView(stats: d),
          (_, final Object error) when !stats.isLoading => _OfflineView(
            node: node,
            error: error,
          ),
          _ => Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text(
                'Connecting to ${config.address}…',
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ),
        },
      ),
    );
  }
}

class _StatsView extends StatelessWidget {
  const _StatsView({required this.stats});

  final SystemStats stats;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final load = stats.loadAverage;
    final temp = stats.cpuTemperatureC;
    final tiles = [
      MetricTile(
        icon: Icons.memory,
        label: 'CPU',
        value: formatPercent(stats.cpuUsagePercent),
        detail: [
          if (stats.cpuCores != null) '${stats.cpuCores} cores',
          if (load != null) 'load ${load.map((v) => v.toStringAsFixed(2)).join(' ')}',
        ].join(' · '),
        fraction: stats.cpuUsagePercent == null ? null : stats.cpuUsagePercent! / 100,
      ),
      MetricTile(
        icon: Icons.sd_storage_outlined,
        label: 'Memory',
        value: formatPercent(
          stats.memUsedFraction == null ? null : stats.memUsedFraction! * 100,
        ),
        detail: '${formatBytes(stats.memUsedBytes)} of ${formatBytes(stats.memTotalBytes)}',
        fraction: stats.memUsedFraction,
      ),
      MetricTile(
        icon: Icons.thermostat,
        label: 'CPU temperature',
        value: temp == null ? '—' : '${temp.toStringAsFixed(1)} °C',
        detail: temp == null
            ? 'No sensor found'
            : temp >= 80
            ? 'Hot'
            : temp >= 65
            ? 'Warm'
            : 'Normal',
        fraction: temp == null ? null : (temp / 100).clamp(0.0, 1.0),
      ),
      MetricTile(
        icon: Icons.schedule,
        label: 'Uptime',
        value: stats.uptime == null ? '—' : formatUptime(stats.uptime!),
        detail: stats.swapTotalBytes != null && stats.swapTotalBytes! > 0
            ? 'swap ${formatBytes(stats.swapUsedBytes)} used'
            : 'no swap',
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, c) {
            final columns = c.maxWidth >= 620 ? 4 : 2;
            const gap = 10.0;
            final width = (c.maxWidth - gap * (columns - 1)) / columns;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final t in tiles) SizedBox(width: width, child: t),
              ],
            );
          },
        ),
        if (stats.disks.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'Storage',
            style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          for (final d in stats.disks) _DiskRow(disk: d),
        ],
        const SizedBox(height: 12),
        Text(
          [
            if (stats.osName != null) stats.osName!,
            'updated ${formatTime(stats.fetchedAt)}',
          ].join(' · '),
          style: theme.textTheme.bodySmall?.copyWith(color: muted),
        ),
      ],
    );
  }
}

class _DiskRow extends StatelessWidget {
  const _DiskRow({required this.disk});

  final DiskUsage disk;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final percent = (disk.usedFraction * 100).round();
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
    );
    final isPool = disk.role == DiskRole.pool;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: diskTitle(disk),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    if (disk.role != DiskRole.other)
                      TextSpan(text: '  ${disk.mountPoint}', style: muted),
                  ],
                ),
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                isPool
                    ? '${formatBytes(disk.usedBytes)} used · '
                          '${formatBytes(disk.availableBytes)} free · '
                          '${formatBytes(disk.totalBytes)} · $percent%'
                    : '${formatBytes(disk.usedBytes)} / '
                          '${formatBytes(disk.totalBytes)} · $percent%',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 4),
          UsageBar(value: disk.usedFraction, height: isPool ? 8 : 5),
        ],
      ),
    );
  }
}

class _OfflineView extends ConsumerWidget {
  const _OfflineView({required this.node, required this.error});

  final NodeKind node;
  final Object error;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hostKey = error is HostKeyMismatchError;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InfoBanner(
          icon: hostKey ? Icons.gpp_bad_outlined : Icons.cloud_off_outlined,
          strong: hostKey,
          text: describeError(error),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (node == NodeKind.nas && !hostKey)
              FilledButton.icon(
                onPressed: () => wakeNasFlow(context, ref),
                icon: const Icon(Icons.power_outlined),
                label: const Text('Wake server'),
              ),
            OutlinedButton.icon(
              onPressed: () =>
                  ref.read(nodeStatsProvider(node).notifier).refresh(),
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
            OutlinedButton.icon(
              onPressed: () => NodeSettingsPage.open(context, node),
              icon: const Icon(Icons.settings_outlined),
              label: const Text('Connection settings'),
            ),
          ],
        ),
      ],
    );
  }
}
