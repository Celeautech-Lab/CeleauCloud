import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/format.dart';
import '../../core/widgets/dialogs.dart';
import '../../providers/transfers_provider.dart';
import '../../providers/versions_provider.dart';
import '../../services/filebrowser/fb_models.dart';
import '../../services/ssh/ssh_errors.dart';
import '../../services/versions/version_service.dart';

/// The older contents of [file], most recent first. Closes with true when a
/// version was restored (the caller refreshes its listing).
Future<bool> showVersions(BuildContext context, FbItem file) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _VersionsDialog(file: file),
    ) ??
    false;

class _VersionsDialog extends ConsumerStatefulWidget {
  const _VersionsDialog({required this.file});

  final FbItem file;

  @override
  ConsumerState<_VersionsDialog> createState() => _VersionsDialogState();
}

class _VersionsDialogState extends ConsumerState<_VersionsDialog> {
  List<FileVersion>? _versions;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final service = ref.read(versionServiceProvider);
    try {
      final list = await service?.list(widget.file.path) ?? const [];
      if (mounted) setState(() => _versions = list);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _open(FileVersion v) {
    ref
        .read(transfersProvider.notifier)
        .download([
          FbItem(path: v.path, name: v.name, isDir: false, size: v.size),
        ], const OpenTarget());
    showSnack(context, 'Opening this version…');
  }

  Future<void> _restore(FileVersion v) async {
    final service = ref.read(versionServiceProvider);
    if (service == null) return;
    final ok = await confirmDialog(
      context,
      title: 'Restore this version?',
      message:
          'The file goes back to its content of '
          '${v.replacedAt == null ? 'that time' : formatDateTime(v.replacedAt!.toLocal(), seconds: false)}. '
          'The current content becomes a version too.',
      confirmLabel: 'Restore',
      icon: Icons.restore,
    );
    if (!ok || !mounted) return;
    final done = await runWithProgress<bool>(context, 'Restoring…', () async {
      await service.restore(v, device: 'App');
      return true;
    }, errorTitle: 'Could not restore');
    if (done == true && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final versions = _versions;
    final limits = ref.watch(versionServiceProvider);
    return AlertDialog(
      title: const Text('Versions'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(widget.file.name, style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              if (_error != null)
                Text(describeError(_error!))
              else if (versions == null)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (versions.isEmpty)
                const Text(
                  'No older version. A version is kept when you replace this '
                  'file from the app ("Replace with a new version").',
                )
              else
                for (final v in versions)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.history),
                    title: Text(
                      v.replacedAt == null
                          ? 'Unknown date'
                          : formatDateTime(v.replacedAt!.toLocal(), seconds: false),
                    ),
                    subtitle: Text(
                      [
                        if (v.size != null) formatBytes(v.size),
                        if (v.device.isNotEmpty) 'replaced from ${v.device}',
                      ].join(' · '),
                    ),
                    trailing: Wrap(
                      children: [
                        IconButton(
                          tooltip: 'Open (preview or save)',
                          icon: const Icon(Icons.open_in_new),
                          onPressed: () => _open(v),
                        ),
                        IconButton(
                          tooltip: 'Restore',
                          icon: const Icon(Icons.restore),
                          onPressed: () => _restore(v),
                        ),
                      ],
                    ),
                  ),
              if (limits != null) ...[
                const SizedBox(height: 12),
                Text(
                  'Kept: up to ${limits.maxVersions} versions, '
                  '${limits.keepDays} days. They count toward your quota and '
                  'only you can see them.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
