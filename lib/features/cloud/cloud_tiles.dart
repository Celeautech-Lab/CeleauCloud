import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/file_icons.dart';
import '../../core/widgets/tv.dart';
import '../../data/models/remote_entry.dart';
import '../../providers/cloud_providers.dart';
import '../../services/filebrowser/fb_models.dart';
import '../../services/parity/parity.dart';

IconData iconForItem(FbItem item) => fileIcon(
  name: item.name,
  isDir: item.isDir,
  isSymlink: item.isSymlink,
  kind: item.mediaKind,
);

/// Server-generated thumbnail (cached), or the file type icon.
class FbThumbnail extends ConsumerStatefulWidget {
  const FbThumbnail({
    super.key,
    required this.item,
    this.size = 48,
    this.fit = BoxFit.cover,
    this.iconSize,
  });

  final FbItem item;

  /// Logical size used to decode the image at display resolution.
  final double size;
  final BoxFit fit;
  final double? iconSize;

  @override
  ConsumerState<FbThumbnail> createState() => _FbThumbnailState();
}

class _FbThumbnailState extends ConsumerState<FbThumbnail> {
  Uint8List? _bytes;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(FbThumbnail old) {
    super.didUpdateWidget(old);
    if (old.item.versionKey != widget.item.versionKey) {
      _bytes = null;
      _failed = false;
      _load();
    }
  }

  void _load() {
    final item = widget.item;
    if (!item.hasThumbnail) return;
    final loader = ref.read(thumbnailLoaderProvider);
    if (loader == null) return;
    final cached = loader.cached(item);
    if (cached != null) {
      _bytes = cached;
      return;
    }
    final key = item.versionKey;
    unawaited(
      loader
          .load(item, stillNeeded: () => mounted && widget.item.versionKey == key)
          .then((bytes) {
            if (!mounted || widget.item.versionKey != key) return;
            setState(() {
              _bytes = bytes;
              _failed = bytes == null;
            });
          })
          .catchError((Object _) {
            if (mounted) setState(() => _failed = true);
          }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    final scheme = Theme.of(context).colorScheme;
    final icon = Icon(
      iconForItem(widget.item),
      size: widget.iconSize ?? widget.size * 0.5,
      color: scheme.onSurfaceVariant,
    );
    if (bytes == null) {
      return Center(
        child: widget.item.hasThumbnail && !_failed
            ? Stack(
                alignment: Alignment.center,
                children: [
                  icon,
                  SizedBox.square(
                    dimension: widget.size * 0.6,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.5,
                      color: scheme.outlineVariant,
                    ),
                  ),
                ],
              )
            : icon,
      );
    }
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Image.memory(
      bytes,
      fit: widget.fit,
      width: double.infinity,
      height: double.infinity,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
      cacheWidth: (widget.size * dpr).round().clamp(32, 1024),
      errorBuilder: (_, _, _) => Center(child: icon),
    );
  }
}

String itemDetails(FbItem item) => [
  if (!item.isDir && item.size != null) formatBytes(item.size),
  if (item.modified != null) formatDateTime(item.modified!, seconds: false),
].join(' · ');

/// Row of the list layout.
class CloudListTile extends StatelessWidget {
  const CloudListTile({
    super.key,
    required this.item,
    required this.selected,
    required this.selecting,
    required this.onTap,
    required this.onLongPress,
    required this.onSecondaryTap,
    required this.menu,
    this.subtitleOverride,
    this.autofocus = false,
    this.protection = Protection.unknown,
  });

  final Protection protection;

  final FbItem item;
  final bool selected;
  final bool selecting;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final void Function(Offset position) onSecondaryTap;
  final Widget menu;

  /// For search results: the folder containing the item.
  final String? subtitleOverride;

  /// On a TV, where the remote starts when the folder opens.
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final details = subtitleOverride ?? itemDetails(item);
    final tv = TvMode.of(context);
    final tile = GestureDetector(
      onSecondaryTapDown: (d) => onSecondaryTap(d.globalPosition),
      child: ListTile(
        autofocus: tv && autofocus,
        selected: selected,
        selectedTileColor: theme.colorScheme.surfaceContainerHigh,
        selectedColor: theme.colorScheme.onSurface,
        leading: SizedBox.square(
          dimension: 44,
          child: selecting
              ? Checkbox(value: selected, onChanged: (_) => onTap())
              : ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: FbThumbnail(item: item, size: 44, iconSize: 26),
                ),
        ),
        title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: details.isEmpty
            ? null
            : Row(
                children: [
                  if (protection != Protection.unknown) ...[
                    Tooltip(
                      message: protection.label,
                      child: Icon(
                        protection == Protection.protected
                            ? Icons.verified_user_outlined
                            : Icons.hourglass_empty,
                        size: 14,
                        semanticLabel: protection.label,
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                  Expanded(
                    child: Text(
                      protection == Protection.pending
                          ? 'Not protected yet · $details'
                          : details,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
        // On a TV the menu opens by holding OK: one stop per row.
        trailing: selecting ? null : (tv ? ExcludeFocus(child: menu) : menu),
        onTap: onTap,
        onLongPress: onLongPress,
      ),
    );
    if (!tv) return tile;
    return TvHold(onPressed: onTap, onHold: onSecondaryTap, child: tile);
  }
}

/// Card of the grid layout.
class CloudGridTile extends StatelessWidget {
  const CloudGridTile({
    super.key,
    required this.item,
    required this.selected,
    required this.selecting,
    required this.onTap,
    required this.onLongPress,
    required this.onSecondaryTap,
    required this.tileSize,
    required this.menu,
    this.protection = Protection.unknown,
    this.autofocus = false,
  });

  final Widget menu;

  final Protection protection;

  final FbItem item;
  final bool selected;
  final bool selecting;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final void Function(Offset position) onSecondaryTap;
  final double tileSize;

  /// On a TV, where the remote starts when the folder opens.
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // Photos fill the tile; other items show their name.
    final photo = !item.isDir && item.mediaKind == MediaKind.image;
    final tv = TvMode.of(context);
    final tile = GestureDetector(
      onSecondaryTapDown: (d) => onSecondaryTap(d.globalPosition),
      child: Material(
        color: scheme.surfaceContainer,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected ? scheme.onSurface : scheme.outlineVariant,
            width: selected ? 2 : 1,
          ),
        ),
        child: InkWell(
          autofocus: tv && autofocus,
          onTap: onTap,
          onLongPress: onLongPress,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    FbThumbnail(item: item, size: tileSize, iconSize: tileSize * 0.36),
                    if (item.mediaKind == MediaKind.video)
                      Center(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: AppTheme.ink.withValues(alpha: 0.6),
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: const Padding(
                            padding: EdgeInsets.all(6),
                            child: Icon(Icons.play_arrow, color: AppTheme.paper, size: 22),
                          ),
                        ),
                      ),
                    if (protection != Protection.unknown)
                      Positioned(
                        right: 4,
                        bottom: 4,
                        child: Tooltip(
                          message: protection.label,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: scheme.surface.withValues(alpha: 0.85),
                              shape: BoxShape.circle,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(3),
                              child: Icon(
                                protection == Protection.protected
                                    ? Icons.verified_user_outlined
                                    : Icons.hourglass_empty,
                                size: 14,
                                semanticLabel: protection.label,
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (!selecting)
                      Positioned(
                        top: 0,
                        right: 0,
                        child: IconButtonTheme(
                          data: IconButtonThemeData(
                            style: IconButton.styleFrom(
                              backgroundColor: scheme.surface.withValues(alpha: 0.75),
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                          child: tv ? ExcludeFocus(child: menu) : menu,
                        ),
                      ),
                    if (selecting)
                      Positioned(
                        top: 4,
                        left: 4,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: scheme.surface.withValues(alpha: 0.85),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            selected ? Icons.check_circle : Icons.radio_button_unchecked,
                            size: 24,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (!photo)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
                  child: Text(
                    item.name,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (!tv) return tile;
    return TvHold(onPressed: onTap, onHold: onSecondaryTap, child: tile);
  }
}
