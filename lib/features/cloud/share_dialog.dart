import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/format.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../data/models/log_entry.dart';
import '../../providers/cloud_providers.dart';
import '../../providers/log_provider.dart';
import '../../providers/session_provider.dart';
import '../../services/cloud/cloud_backend.dart';
import '../../services/ssh/ssh_errors.dart';
import 'shares_page.dart';

/// Said wherever a link is shown: the server is only reachable that way.
const tailscaleOnly =
    'A link only works for someone with access to your Tailscale network.';

/// How long a link lives, the most usual first. Null = permanent.
const shareLifetimes = <(String, Duration?)>[
  ('7 days', Duration(days: 7)),
  ('1 day', Duration(days: 1)),
  ('30 days', Duration(days: 30)),
  ('Permanent', null),
  ('1 hour', Duration(hours: 1)),
];

String describeShareError(Object error) =>
    error is CloudException && error.isForbidden
    ? 'Your account is not allowed to share. An administrator can allow it in '
          '"Family & quotas".'
    : describeError(error);

/// Copies the address of [url]. The link itself is never logged.
Future<void> copyShareLink(BuildContext context, Uri url) async {
  await Clipboard.setData(ClipboardData(text: url.toString()));
  if (context.mounted) showSnack(context, 'Link copied');
}

/// Makes a public link to [path].
Future<void> showShareDialog(
  BuildContext context, {
  required String path,
  required bool isDir,
}) => showDialog<void>(
  context: context,
  builder: (_) => _ShareDialog(path: path, isDir: isDir),
);

class _ShareDialog extends ConsumerStatefulWidget {
  const _ShareDialog({required this.path, required this.isDir});

  final String path;
  final bool isDir;

  @override
  ConsumerState<_ShareDialog> createState() => _ShareDialogState();
}

class _ShareDialogState extends ConsumerState<_ShareDialog> {
  final _password = TextEditingController();
  final _scroll = ScrollController();
  int _lifetime = 0;
  bool _hidden = true;
  bool _busy = false;
  String? _error;
  CloudShare? _share;
  Uri? _url;
  bool _copied = false;

  @override
  void dispose() {
    _password.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final backend = ref.read(cloudBackendProvider);
    if (backend == null) return;
    final password = _password.text;
    // The server hashes passwords with bcrypt, which takes 72 bytes at most.
    if (utf8.encode(password).length > 72) {
      _fail('The password is too long (72 characters).');
      return;
    }
    // Closes the keyboard of a phone: it would hide the answer.
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    final (label, lifetime) = shareLifetimes[_lifetime];
    final log = ref.read(activitySinkProvider);
    try {
      final share = await backend.createShare(
        widget.path,
        lifetime: lifetime,
        password: password,
      );
      log(
        LogLevel.info,
        LogCategory.files,
        'Shared ${widget.path} by link ($label)',
      );
      if (!mounted) return;
      setState(() {
        _share = share;
        _url = backend.shareUrl(share);
      });
    } catch (e) {
      if (!mounted) return;
      _fail(describeShareError(e));
      // The right was taken away since the session was read.
      if (e is CloudException && e.isForbidden) {
        unawaited(ref.read(sessionProvider.notifier).refreshPermissions());
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The reason is written at the top, which is scrolled into view: below the
  /// form it was out of sight on a phone.
  void _fail(String message) {
    setState(() => _error = message);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _openMine() {
    final navigator = Navigator.of(context);
    navigator.pop();
    SharesPage.openWith(navigator);
  }

  List<Widget> _form() => [
    const Text('Valid for'),
    const SizedBox(height: 8),
    Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final (i, option) in shareLifetimes.indexed)
          ChoiceChip(
            label: Text(option.$1),
            selected: _lifetime == i,
            onSelected: _busy ? null : (_) => setState(() => _lifetime = i),
          ),
      ],
    ),
    const SizedBox(height: 12),
    TextField(
      controller: _password,
      obscureText: _hidden,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(
        labelText: 'Password (optional)',
        suffixIcon: IconButton(
          tooltip: _hidden ? 'Show the password' : 'Hide the password',
          icon: Icon(_hidden ? Icons.visibility : Icons.visibility_off),
          onPressed: () => setState(() => _hidden = !_hidden),
        ),
      ),
    ),
    if (widget.isDir) ...[
      const SizedBox(height: 8),
      const Text(
        'Whoever has the link sees everything in this folder, including what '
        'is added later.',
      ),
    ],
  ];

  List<Widget> _result(CloudShare share, Uri url) => [
    SelectableText(url.toString()),
    const SizedBox(height: 8),
    FilledButton.icon(
      // Said on the button: a snack bar would be behind the dialog.
      onPressed: () async {
        await Clipboard.setData(ClipboardData(text: url.toString()));
        if (mounted) setState(() => _copied = true);
      },
      icon: Icon(_copied ? Icons.check : Icons.copy),
      label: Text(_copied ? 'Link copied' : 'Copy link'),
    ),
    const SizedBox(height: 8),
    Text(
      [
        share.expires == null
            ? 'Never expires'
            : 'Expires ${formatDateTime(share.expires!, seconds: false)}',
        if (share.hasPassword) 'asks for the password you typed',
      ].join(' · '),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final share = _share;
    final allowed = ref.watch(
      sessionProvider.select((s) => s.session?.canShare ?? true),
    );
    return AlertDialog(
      title: Text(
        share == null
            ? 'Share "${fbPath.basename(widget.path)}"'
            : 'Link created',
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          controller: _scroll,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_error != null) ...[
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (_busy) const LinearProgressIndicator(minHeight: 2),
              if (share == null) ..._form() else ..._result(share, _url!),
              const SizedBox(height: 12),
              const InfoBanner(text: tailscaleOnly, icon: Icons.vpn_lock),
            ],
          ),
        ),
      ),
      actions: [
        if (allowed)
          TextButton(
            onPressed: _openMine,
            child: const Text('My shared links'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(share == null ? 'Cancel' : 'Done'),
        ),
        if (share == null && allowed)
          FilledButton(
            onPressed: _busy ? null : _create,
            child: const Text('Create link'),
          ),
      ],
    );
  }
}
