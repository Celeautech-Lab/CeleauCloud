import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../providers/cloud_providers.dart';
import '../../providers/cloud_root_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/usb_provider.dart';
import '../../services/cloud/cloud_backend.dart';
import '../../services/ssh/ssh_errors.dart';
import '../../services/usb/usb_service.dart';

/// Checks that [root] is the folder FileBrowser serves.
Future<void> verifyCloudRoot(WidgetRef ref, {String? root}) async {
  final backend = ref.read(cloudBackendProvider);
  if (backend == null) {
    throw const CloudException('No FileBrowser server configured.');
  }
  final listing = await backend.list('/');
  await ref
      .read(usbServiceProvider)
      .checkCloudRoot(listing.items.map((i) => i.name), root: root);
}

/// Asks where the cloud files are on the NAS. The folder is saved only once
/// it is confirmed to be the one FileBrowser serves.
Future<void> chooseCloudRoot(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => const _CloudRootDialog(),
);

class _CloudRootDialog extends ConsumerStatefulWidget {
  const _CloudRootDialog();

  @override
  ConsumerState<_CloudRootDialog> createState() => _CloudRootDialogState();
}

class _CloudRootDialogState extends ConsumerState<_CloudRootDialog> {
  late final _path = TextEditingController(
    text: ref.read(settingsProvider).cloudRootOnNas,
  );
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  Future<void> _work(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _detect() => _work(() async {
    final found = await ref.read(usbServiceProvider).detectCloudRoots();
    if (found.isEmpty) {
      throw const UsbException(
        'No running FileBrowser container was found. Enter the folder by hand.',
      );
    }
    _path.text = found.first;
  });

  Future<void> _save() => _work(() async {
    final root = _path.text.trim();
    await verifyCloudRoot(ref, root: root);
    await ref
        .read(settingsProvider.notifier)
        .change((s) => s.copyWith(cloudRootOnNas: root));
    if (mounted) Navigator.pop(context);
  });

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Cloud folder on the NAS'),
    content: SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'The folder that FileBrowser serves: the left side of ":/srv" in '
            'its Docker configuration.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _path,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'Folder',
              errorText: _error,
              errorMaxLines: 5,
            ),
          ),
          if (_busy) const LinearProgressIndicator(minHeight: 2),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : _detect,
        child: const Text('Detect'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _busy ? null : _save,
        child: const Text('Check and save'),
      ),
    ],
  );
}

/// Warns when the saved cloud folder is not the one FileBrowser serves, with
/// the button that switches to the right one. Nothing when all is well or
/// cannot be known.
class CloudRootWarning extends ConsumerWidget {
  const CloudRootWarning({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final check = ref.watch(cloudRootCheckProvider).value;
    final suggestion = check?.suggestion;
    if (check == null || suggestion == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InfoBanner(
            icon: Icons.warning_amber_outlined,
            strong: true,
            text: check.message,
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              onPressed: () => _useServed(context, ref, suggestion),
              icon: const Icon(Icons.build_outlined),
              label: Text('Use $suggestion'),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _useServed(
    BuildContext context,
    WidgetRef ref,
    String folder,
  ) async {
    final saved = await runWithProgress<bool>(
      context,
      'Checking the folder…',
      () async {
        await verifyCloudRoot(ref, root: folder);
        await ref
            .read(settingsProvider.notifier)
            .change((s) => s.copyWith(cloudRootOnNas: folder));
        return true;
      },
      errorTitle: 'The folder was not changed',
    );
    if (saved == true) ref.invalidate(cloudRootCheckProvider);
  }
}
