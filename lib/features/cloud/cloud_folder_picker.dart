import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/file_names.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../providers/cloud_providers.dart';
import '../../providers/session_provider.dart';
import '../../services/cloud/cloud_backend.dart';
import '../../services/family/session.dart';
import '../../services/ssh/ssh_errors.dart';
import 'cloud_views.dart';

/// Browses FileBrowser folders and returns the chosen one (Move to, Copy to).
class CloudFolderPicker extends ConsumerStatefulWidget {
  const CloudFolderPicker({
    super.key,
    required this.title,
    required this.initialPath,
    required this.confirmLabel,
  });

  final String title;
  final String initialPath;
  final String confirmLabel;

  static Future<String?> pick(
    BuildContext context, {
    required String title,
    required String initialPath,
    String confirmLabel = 'Select this folder',
  }) => Navigator.of(context).push<String>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => CloudFolderPicker(
        title: title,
        initialPath: initialPath,
        confirmLabel: confirmLabel,
      ),
    ),
  );

  @override
  ConsumerState<CloudFolderPicker> createState() => _CloudFolderPickerState();
}

class _CloudFolderPickerState extends ConsumerState<CloudFolderPicker> {
  late String _path = normalizeFbPath(widget.initialPath);
  List<FbItem>? _folders;
  Object? _error;
  int _request = 0;

  CloudBackend? get _fb => ref.read(cloudBackendProvider);
  CloudSession? get _session => ref.read(sessionProvider).session;

  @override
  void initState() {
    super.initState();
    unawaited(_open(_path));
  }

  Future<void> _open(String path) async {
    final request = ++_request;
    setState(() {
      _path = normalizeFbPath(path);
      _folders = null;
      _error = null;
    });
    try {
      final fb = _fb;
      if (fb == null) throw const CloudException('No FileBrowser server configured.');
      final listing = await fb.list(_path);
      if (!mounted || request != _request) return;
      setState(
        () => _folders = listing.items
            .where((i) => i.isDir && (_session?.canBrowse(i.path) ?? false))
            .toList(),
      );
    } catch (e) {
      if (mounted && request == _request) setState(() => _error = e);
    }
  }

  Future<void> _newFolder() async {
    final name = await promptText(
      context,
      title: 'New folder',
      label: 'Name',
      confirmLabel: 'Create',
      validator: validateFileName,
    );
    if (name == null || !mounted) return;
    final path = fbPath.join(_path, name.trim());
    final ok = await runWithProgress<bool>(context, 'Creating folder…', () async {
      await _fb!.createFolder(path);
      return true;
    }, errorTitle: 'Could not create the folder');
    if (ok == true) await _open(path);
  }

  @override
  Widget build(BuildContext context) {
    final folders = _folders;
    final session = _session;
    if (session == null) return Scaffold(appBar: AppBar());
    final root = session.rootOf(_path);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'New folder',
            icon: const Icon(Icons.create_new_folder_outlined),
            onPressed: _error == null ? _newFolder : null,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          CloudViewChips(session: session, root: root, onSelected: _open),
          Row(
            children: [
              IconButton(
                tooltip: 'Up one level',
                icon: const Icon(Icons.arrow_upward),
                onPressed: _path == root ? null : () => _open(fbPath.dirname(_path)),
              ),
              Expanded(
                child: CloudBreadcrumbs(session: session, path: _path, onTap: _open),
              ),
            ],
          ),
          const Divider(height: 1),
          Expanded(
            child: _error != null
                ? EmptyState(
                    icon: Icons.error_outline,
                    title: 'Cannot open this folder',
                    message: describeError(_error!),
                    action: OutlinedButton(onPressed: () => _open(_path), child: const Text('Retry')),
                  )
                : folders == null
                ? const Center(child: CircularProgressIndicator())
                : folders.isEmpty
                ? const EmptyState(icon: Icons.folder_open, title: 'No sub-folders')
                : ListView.builder(
                    itemCount: folders.length,
                    itemBuilder: (context, i) => ListTile(
                      leading: const Icon(Icons.folder_outlined),
                      title: Text(folders[i].name, overflow: TextOverflow.ellipsis),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _open(folders[i].path),
                    ),
                  ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton.icon(
            onPressed: _error == null ? () => Navigator.pop(context, _path) : null,
            icon: const Icon(Icons.check),
            label: Text('${widget.confirmLabel} (${_path == '/' ? 'Cloud root' : fbPath.basename(_path)})'),
          ),
        ),
      ),
    );
  }
}
