import 'package:material_ui/material_ui.dart';

import '../../core/utils/format.dart';

/// Asks before deleting the account [name]. Returns null when cancelled,
/// otherwise whether its files ([used] bytes) must be deleted too: for that,
/// the name has to be typed.
Future<bool?> showDeleteAccountDialog(
  BuildContext context, {
  required String name,
  required int used,
  bool canDeleteFiles = true,
}) => showDialog<bool>(
  context: context,
  builder: (_) => _DeleteAccountDialog(
    name: name,
    used: used,
    canDeleteFiles: canDeleteFiles,
  ),
);

class _DeleteAccountDialog extends StatefulWidget {
  const _DeleteAccountDialog({
    required this.name,
    required this.used,
    required this.canDeleteFiles,
  });

  final String name;
  final int used;
  final bool canDeleteFiles;

  @override
  State<_DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<_DeleteAccountDialog> {
  final _controller = TextEditingController();
  var _files = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _ready => !_files || _controller.text == widget.name;

  void _submit() => Navigator.pop(context, _files);

  @override
  Widget build(BuildContext context) => AlertDialog(
    icon: const Icon(Icons.person_remove_outlined),
    title: Text('Delete the account ${widget.name}?'),
    content: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('The person can no longer sign in.'),
            if (widget.canDeleteFiles) ...[
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(
                  'Also delete their files (${formatBytes(widget.used)})',
                ),
                value: _files,
                onChanged: (v) => setState(() => _files = v ?? false),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              _files
                  ? 'Their whole personal folder is permanently deleted, trash '
                        'and old versions included. This cannot be undone. '
                        'What they put in Family is kept.'
                  : 'Their files stay on the server and still take space.',
            ),
            if (_files) ...[
              const SizedBox(height: 16),
              Text.rich(
                TextSpan(
                  children: [
                    const TextSpan(text: 'Type '),
                    TextSpan(
                      text: widget.name,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const TextSpan(text: ' to confirm.'),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _controller,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(hintText: widget.name),
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) {
                  if (_ready) _submit();
                },
              ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _ready ? _submit : null,
        child: Text(_files ? 'Delete account and files' : 'Delete account'),
      ),
    ],
  );
}
