import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';
import '../../core/widgets/dialogs.dart';
import '../../data/models/log_entry.dart';
import '../../data/models/remote_entry.dart';
import '../../providers/cloud_providers.dart';
import '../../providers/log_provider.dart';
import '../../providers/trash_provider.dart';
import '../../services/cloud/cloud_backend.dart';
import '../../services/family/share_rules.dart';
import '../../services/trash/trash_service.dart';
import 'cloud_tiles.dart';
import 'cloud_viewer.dart';

/// Swipe right to keep, left to move to the trash.
class QuickSortPage extends ConsumerStatefulWidget {
  const QuickSortPage({super.key, required this.items});

  final List<FbItem> items;

  static Future<void> open(BuildContext context, List<FbItem> items) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => QuickSortPage(items: items)),
      );

  @override
  ConsumerState<QuickSortPage> createState() => _QuickSortPageState();
}

class _QuickSortPageState extends ConsumerState<QuickSortPage> {
  int _index = 0;

  /// One element per decision: the trash entry, or null for "keep".
  final List<TrashEntry?> _history = [];
  bool _busy = false;

  /// Changes after an undo, so the dismissed card can come back.
  int _round = 0;

  bool get _done => _index >= widget.items.length;

  void _keep() {
    if (_done || _busy) return;
    setState(() {
      _history.add(null);
      _index++;
    });
  }

  Future<void> _trash() async {
    final trash = ref.read(trashServiceProvider);
    if (_done || _busy || trash == null) return;
    final item = widget.items[_index];
    setState(() {
      _busy = true;
      _index++;
    });
    try {
      final entry = await trash.moveToTrash(item);
      ref.read(activitySinkProvider)(
        LogLevel.info,
        LogCategory.files,
        'Moved ${item.path} to the trash',
      );
      _history.add(entry);
      await _dropShares(item.path);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _index--;
        _round++;
      });
      await showErrorDialog(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// A link follows a path: it goes with the deleted item.
  Future<void> _dropShares(String path) async {
    final backend = ref.read(cloudBackendProvider);
    if (backend == null) return;
    try {
      await revokeSharesUnder(backend, [path]);
    } catch (_) {
      if (mounted) {
        showSnack(
          context,
          'Shared links could not be checked: see "My shared links".',
        );
      }
    }
  }

  Future<void> _undo() async {
    final trash = ref.read(trashServiceProvider);
    if (_busy || _history.isEmpty || trash == null) return;
    final entry = _history.last;
    setState(() => _busy = true);
    try {
      if (entry != null) await trash.restore(entry);
      _history.removeLast();
      _index--;
      _round++;
    } catch (e) {
      if (mounted) await showErrorDialog(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _swipeHint(IconData icon, String text, Alignment alignment) => Container(
    alignment: alignment,
    padding: const EdgeInsets.all(32),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [Icon(icon, size: 48), Text(text)],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final total = widget.items.length;
    final removed = _history.whereType<TrashEntry>().length;
    return Scaffold(
      appBar: AppBar(
        title: Text(_done ? 'Quick sort' : 'Quick sort · ${_index + 1} / $total'),
      ),
      body: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowRight): _keep,
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              unawaited(_trash()),
          const SingleActivator(LogicalKeyboardKey.backspace): () =>
              unawaited(_undo()),
        },
        child: Focus(
          autofocus: true,
          child: SafeArea(
            child: Column(
              children: [
                if (_busy) const LinearProgressIndicator(minHeight: 2),
                Expanded(
                  child: _done
                      ? EmptyState(
                          icon: Icons.check_circle_outline,
                          title: total == 0 ? 'Nothing to sort' : 'All sorted',
                          message: '$removed moved to the trash.',
                        )
                      : Dismissible(
                          key: ValueKey('${widget.items[_index].path}|$_round'),
                          direction: _busy
                              ? DismissDirection.none
                              : DismissDirection.horizontal,
                          resizeDuration: null,
                          background: _swipeHint(
                            Icons.check,
                            'Keep',
                            Alignment.centerLeft,
                          ),
                          secondaryBackground: _swipeHint(
                            Icons.delete_outline,
                            'Trash',
                            Alignment.centerRight,
                          ),
                          onDismissed: (direction) =>
                              direction == DismissDirection.startToEnd
                              ? _keep()
                              : unawaited(_trash()),
                          child: _SortCard(
                            key: ValueKey(widget.items[_index].path),
                            item: widget.items[_index],
                          ),
                        ),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _done || _busy ? null : () => unawaited(_trash()),
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Trash'),
                      ),
                      TextButton.icon(
                        onPressed: _history.isEmpty || _busy
                            ? null
                            : () => unawaited(_undo()),
                        icon: const Icon(Icons.undo),
                        label: const Text('Undo'),
                      ),
                      FilledButton.icon(
                        onPressed: _done || _busy ? null : _keep,
                        icon: const Icon(Icons.check),
                        label: const Text('Keep'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SortCard extends ConsumerStatefulWidget {
  const _SortCard({super.key, required this.item});

  final FbItem item;

  @override
  ConsumerState<_SortCard> createState() => _SortCardState();
}

class _SortCardState extends ConsumerState<_SortCard> {
  late final Future<Uint8List?> _preview = () async {
    if (widget.item.mediaKind != MediaKind.image) return null;
    return ref
        .read(thumbnailLoaderProvider)
        ?.load(widget.item, big: true, stillNeeded: () => mounted);
  }();

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Expanded(
            child: FutureBuilder<Uint8List?>(
              future: _preview,
              builder: (context, snapshot) {
                final bytes = snapshot.data;
                if (bytes != null) {
                  return Image.memory(bytes, fit: BoxFit.contain);
                }
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(iconForItem(item), size: 96),
                      const SizedBox(height: 16),
                      OutlinedButton.icon(
                        onPressed: () => openCloudViewer(context, item),
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('Open'),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          Text(itemDetails(item), style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}
