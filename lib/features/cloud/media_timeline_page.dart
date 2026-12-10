import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';
import '../../data/models/remote_entry.dart';
import '../../providers/cloud_providers.dart';
import '../../providers/session_provider.dart';
import '../../services/cloud/cloud_backend.dart';
import '../../services/ssh/ssh_errors.dart';
import 'cloud_tiles.dart';
import 'cloud_viewer.dart';
import 'quick_sort_page.dart';

/// Photos and videos of [folder] and its sub-folders, newest first.
Future<List<FbItem>> loadMedia(WidgetRef ref, String folder) async {
  final backend = ref.read(cloudBackendProvider);
  final session = ref.read(sessionProvider).session;
  if (backend == null || session == null) return [];
  final items = (await backend.listRecursive(folder))
      .where(
        (i) =>
            !i.isDir &&
            (i.mediaKind == MediaKind.image || i.mediaKind == MediaKind.video) &&
            session.canBrowse(i.path) &&
            !i.path.split('/').any((s) => s.startsWith('.')),
      )
      .toList();
  final epoch = DateTime.fromMillisecondsSinceEpoch(0);
  items.sort((a, b) => (b.modified ?? epoch).compareTo(a.modified ?? epoch));
  return items;
}

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

String monthLabel(DateTime? date) => date == null
    ? 'Unknown date'
    : '${_months[date.toLocal().month - 1]} ${date.toLocal().year}';

/// Date-ordered gallery. Thumbnails load only for the tiles on screen.
class MediaTimelinePage extends ConsumerStatefulWidget {
  const MediaTimelinePage({super.key, required this.folder, this.onDownload});

  final String folder;
  final void Function(FbItem item)? onDownload;

  @override
  ConsumerState<MediaTimelinePage> createState() => _MediaTimelinePageState();
}

class _MediaTimelinePageState extends ConsumerState<MediaTimelinePage> {
  List<FbItem>? _items;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _items = null;
      _error = null;
    });
    try {
      final items = await loadMedia(ref, widget.folder);
      if (mounted) setState(() => _items = items);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  List<Widget> _sections(List<FbItem> items, double width) {
    final extent = width < 500 ? 120.0 : 170.0;
    final columns = (width / extent).ceil().clamp(2, 12);
    final groups = <String, List<FbItem>>{};
    for (final item in items) {
      groups.putIfAbsent(monthLabel(item.modified), () => []).add(item);
    }
    return [
      for (final group in groups.entries) ...[
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
            child: Text(
              group.key,
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        ),
        SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 3,
            crossAxisSpacing: 3,
          ),
          itemCount: group.value.length,
          itemBuilder: (context, i) {
            final item = group.value[i];
            return InkWell(
              key: ValueKey(item.path),
              onTap: () => openCloudViewer(
                context,
                item,
                siblings: items,
                onDownload: widget.onDownload,
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  FbThumbnail(item: item, size: width / columns),
                  if (item.mediaKind == MediaKind.video)
                    const Center(child: Icon(Icons.play_circle_outline, size: 36)),
                ],
              ),
            );
          },
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Gallery'),
        actions: [
          IconButton(
            tooltip: 'Quick sort',
            icon: const Icon(Icons.swipe_outlined),
            onPressed: items == null || items.isEmpty
                ? null
                : () async {
                    await QuickSortPage.open(context, items);
                    if (mounted) await _load();
                  },
          ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _error != null
          ? EmptyState(
              icon: Icons.error_outline,
              title: 'Cannot load the gallery',
              message: describeError(_error!),
              action: OutlinedButton(onPressed: _load, child: const Text('Retry')),
            )
          : items == null
          ? const Center(child: CircularProgressIndicator())
          : items.isEmpty
          ? const EmptyState(
              icon: Icons.photo_library_outlined,
              title: 'No photos or videos here',
            )
          : LayoutBuilder(
              builder: (context, constraints) => CustomScrollView(
                slivers: _sections(items, constraints.maxWidth),
              ),
            ),
    );
  }
}
