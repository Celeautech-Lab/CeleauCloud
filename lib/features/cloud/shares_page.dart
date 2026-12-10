import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/format.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../core/widgets/page_scaffold.dart';
import '../../data/models/log_entry.dart';
import '../../providers/cloud_providers.dart';
import '../../providers/log_provider.dart';
import '../../providers/session_provider.dart';
import '../../services/cloud/cloud_backend.dart';
import '../../services/family/family_layout.dart';
import 'share_dialog.dart';

typedef _Link = ({
  CloudShare share,

  /// Made by this account.
  bool mine,

  /// Account that made it, for an administrator.
  String owner,

  /// Nothing is at this path any more.
  bool missing,
});

/// "My shared links": see and revoke. An administrator also gets the links of
/// the others, to revoke them, without what is private in their folders.
class SharesPage extends ConsumerStatefulWidget {
  const SharesPage({super.key});

  static Future<void> open(BuildContext context) =>
      openWith(Navigator.of(context));

  static Future<void> openWith(NavigatorState navigator) => navigator.push(
    MaterialPageRoute<void>(builder: (_) => const SharesPage()),
  );

  @override
  ConsumerState<SharesPage> createState() => _SharesPageState();
}

class _SharesPageState extends ConsumerState<SharesPage> {
  List<_Link>? _links;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _links = null;
      _error = null;
    });
    try {
      final backend = ref.read(cloudBackendProvider);
      if (backend == null) {
        throw const CloudException('No FileBrowser server configured.');
      }
      final shares = await backend.listShares();
      final me = await backend.currentUser();
      final names = <int, String>{
        if (me.isAdmin && shares.any((s) => s.userId != me.id))
          for (final u in await backend.listUsers()) u.id: u.username,
      };
      final links = <_Link>[];
      for (final share in shares) {
        final mine = share.userId == me.id;
        var missing = false;
        if (mine) {
          try {
            missing = !await backend.exists(share.path);
          } on CloudException {
            // Unknown: shown as it is.
          }
        }
        links.add((
          share: share,
          mine: mine,
          owner: names[share.userId] ?? 'a deleted account',
          missing: missing,
        ));
      }
      links.sort((a, b) {
        if (a.mine != b.mine) return a.mine ? -1 : 1;
        return a.share.path.toLowerCase().compareTo(b.share.path.toLowerCase());
      });
      if (mounted) setState(() => _links = links);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// The path of a link, unless it is in someone else's private folder.
  String _title(_Link link) {
    final me = ref.read(sessionProvider).session?.username ?? '';
    if (!link.mine && !FamilyLayout.isVisible(link.share.path, me)) {
      return 'Something in the folder of ${link.owner}';
    }
    return link.share.path;
  }

  Future<void> _revoke(_Link link) async {
    final ok = await confirmDialog(
      context,
      title: 'Revoke this link?',
      message: '${_title(link)}\n\nThe link stops working. The files stay.',
      confirmLabel: 'Revoke',
      icon: Icons.link_off,
    );
    if (!ok || !mounted) return;
    final backend = ref.read(cloudBackendProvider);
    if (backend == null) return;
    try {
      await backend.deleteShare(link.share.hash);
      ref.read(activitySinkProvider)(
        LogLevel.info,
        LogCategory.files,
        'Revoked a shared link',
      );
    } catch (e) {
      if (e is! CloudException || !e.isNotFound) {
        if (mounted) {
          await showErrorDialog(
            context,
            describeShareError(e),
            title: 'Not revoked',
          );
        }
        return;
      }
    }
    if (mounted) await _load();
  }

  Widget _tile(_Link link) {
    final share = link.share;
    return Card(
      child: ListTile(
        leading: Icon(share.hasPassword ? Icons.lock_outline : Icons.link),
        title: Text(_title(link)),
        subtitle: Text(
          [
            share.expires == null
                ? 'Permanent'
                : 'Expires ${formatDateTime(share.expires!, seconds: false)}',
            if (share.hasPassword) 'password',
            if (!link.mine) 'by ${link.owner}',
            if (link.missing)
              'nothing there any more: revoke it, or a new item of this name '
                  'would be shared',
          ].join(' · '),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Copying someone else's link would give access to their files.
            if (link.mine)
              IconButton(
                tooltip: 'Copy link',
                icon: const Icon(Icons.copy),
                onPressed: () => copyShareLink(
                  context,
                  ref.read(cloudBackendProvider)!.shareUrl(share),
                ),
              ),
            IconButton(
              tooltip: 'Revoke',
              icon: const Icon(Icons.link_off),
              onPressed: () => _revoke(link),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final links = _links;
    return PageScaffold(
      title: 'My shared links',
      actions: [
        IconButton(
          tooltip: 'Refresh',
          icon: const Icon(Icons.refresh),
          onPressed: _load,
        ),
      ],
      body: _error != null
          ? EmptyState(
              icon: Icons.link_off,
              title: 'Cannot read the links',
              message: describeShareError(_error!),
              action: OutlinedButton(
                onPressed: _load,
                child: const Text('Retry'),
              ),
            )
          : links == null
          ? const Center(child: CircularProgressIndicator())
          : PageBody(
              maxWidth: 860,
              children: [
                const InfoBanner(text: tailscaleOnly, icon: Icons.vpn_lock),
                const SizedBox(height: 12),
                if (links.isEmpty)
                  const EmptyState(
                    icon: Icons.link,
                    title: 'No active link',
                    message: 'Use Share in the Cloud to make one.',
                  ),
                for (final link in links) _tile(link),
              ],
            ),
    );
  }
}
