import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';
import '../../providers/health_provider.dart';
import '../../services/health/health.dart';
import '../../services/ssh/ssh_errors.dart';

/// Temperatures, SMART, SnapRAID errors and disk space of the NAS.
class HealthCard extends ConsumerWidget {
  const HealthCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final health = ref.watch(healthProvider);
    final alerts = health.value;
    if (!health.isLoading && !health.hasError && alerts == null) {
      return const SizedBox.shrink();
    }
    return SectionCard(
      title: 'NAS health',
      icon: Icons.health_and_safety_outlined,
      subtitle:
          'Warns above ${HealthLimits.diskUsagePercent}% disk use, '
          '${HealthLimits.diskTemperature} °C disks, '
          '${HealthLimits.cpuTemperature} °C CPU',
      trailing: IconButton(
        tooltip: 'Check again',
        icon: const Icon(Icons.refresh),
        onPressed: health.isLoading ? null : () => ref.invalidate(healthProvider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (health.isLoading)
            const LinearProgressIndicator()
          else if (health.hasError)
            InfoBanner(
              icon: Icons.help_outline,
              text: 'Health unknown: ${describeError(health.error!)}',
            )
          else if (alerts!.isEmpty)
            const InfoBanner(
              icon: Icons.check_circle_outline,
              text: 'No problem detected.',
            )
          else
            for (final alert in alerts)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: InfoBanner(
                  icon: alert.critical
                      ? Icons.error_outline
                      : Icons.warning_amber_outlined,
                  strong: alert.critical,
                  text: alert.message,
                ),
              ),
        ],
      ),
    );
  }
}
