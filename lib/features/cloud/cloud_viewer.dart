import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/media_player.dart';
import '../../core/widgets/tv.dart';
import '../../data/models/remote_entry.dart';
import '../../providers/cloud_providers.dart';
import '../../providers/session_provider.dart';
import '../../services/cloud/cloud_backend.dart';
import '../../services/media/resume_store.dart';
import '../../services/media/subtitles.dart';
import '../../services/ssh/ssh_errors.dart';

bool canPreviewItem(FbItem item) => !item.isDir && item.mediaKind != MediaKind.other;

/// Opens the right viewer: swipeable zoomable gallery (server previews),
/// video/audio player (streamed through the local proxy) or text viewer.
Future<void> openCloudViewer(
  BuildContext context,
  FbItem item, {
  List<FbItem> siblings = const [],
  void Function(FbItem item)? onDownload,
  void Function(FbItem item)? onOpenExternally,
}) {
  final page = switch (item.mediaKind) {
    MediaKind.image => CloudGalleryPage(
      images: siblings.where((e) => !e.isDir && e.mediaKind == MediaKind.image).toList(),
      initial: item,
      onDownload: onDownload,
    ),
    MediaKind.video || MediaKind.audio => _CloudPlayerPage(item: item, onDownload: onDownload),
    MediaKind.text || MediaKind.other => _CloudTextPage(
      item: item,
      onDownload: onDownload,
      onOpenExternally: onOpenExternally,
    ),
  };
  return Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
}

List<Widget> _downloadAction(FbItem item, void Function(FbItem item)? onDownload) => [
  if (onDownload != null)
    IconButton(
      tooltip: 'Download',
      icon: const Icon(Icons.download),
      onPressed: () => onDownload(item),
    ),
  const SizedBox(width: 8),
];

// --- Images --------------------------------------------------------------------

class CloudGalleryPage extends StatefulWidget {
  const CloudGalleryPage({
    super.key,
    required this.images,
    required this.initial,
    this.onDownload,
  });

  final List<FbItem> images;
  final FbItem initial;
  final void Function(FbItem item)? onDownload;

  @override
  State<CloudGalleryPage> createState() => _CloudGalleryPageState();
}

class _CloudGalleryPageState extends State<CloudGalleryPage> {
  late final List<FbItem> _images = widget.images.contains(widget.initial)
      ? widget.images
      : [widget.initial];
  late int _index = _images.indexOf(widget.initial).clamp(0, _images.length - 1);
  late final PageController _controller = PageController(initialPage: _index);
  bool _zoomed = false;

  /// Images shown in full resolution instead of the 1080 px server preview.
  final Set<String> _originals = {};

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _go(int delta) {
    final target = _index + delta;
    if (target < 0 || target >= _images.length) return;
    unawaited(
      _controller.animateToPage(
        target,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = _images[_index];
    return Scaffold(
      appBar: AppBar(
        title: Text(current.name, overflow: TextOverflow.ellipsis),
        actions: [
          if (_images.length > 1)
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text('${_index + 1} / ${_images.length}'),
              ),
            ),
          IconButton(
            tooltip: _originals.contains(current.path) ? 'Show preview' : 'Show original',
            isSelected: _originals.contains(current.path),
            icon: const Icon(Icons.hd_outlined),
            selectedIcon: const Icon(Icons.hd),
            onPressed: () => setState(() {
              if (!_originals.remove(current.path)) _originals.add(current.path);
            }),
          ),
          ..._downloadAction(current, widget.onDownload),
        ],
      ),
      body: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _go(-1),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () => _go(1),
        },
        child: Focus(
          autofocus: true,
          child: Stack(
            children: [
              PageView.builder(
                controller: _controller,
                itemCount: _images.length,
                // Pinch-zoomed: panning moves the picture, not the page.
                physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
                onPageChanged: (i) => setState(() {
                  _index = i;
                  _zoomed = false;
                }),
                itemBuilder: (_, i) => _ZoomablePreview(
                  key: ValueKey('${_images[i].path}|${_originals.contains(_images[i].path)}'),
                  item: _images[i],
                  original: _originals.contains(_images[i].path),
                  onZoomChanged: (z) {
                    if (z != _zoomed) setState(() => _zoomed = z);
                  },
                ),
              ),
              if (_images.length > 1 && MediaQuery.sizeOf(context).width >= 700) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: _NavButton(
                    icon: Icons.chevron_left,
                    onPressed: _index > 0 ? () => _go(-1) : null,
                  ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: _NavButton(
                    icon: Icons.chevron_right,
                    onPressed: _index < _images.length - 1 ? () => _go(1) : null,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _NavButton extends StatelessWidget {
  const _NavButton({required this.icon, required this.onPressed});

  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(12),
    child: IconButton.filledTonal(onPressed: onPressed, icon: Icon(icon)),
  );
}

class _ZoomablePreview extends ConsumerStatefulWidget {
  const _ZoomablePreview({
    super.key,
    required this.item,
    required this.original,
    required this.onZoomChanged,
  });

  final FbItem item;

  /// Full file instead of the server's 1080 px preview.
  final bool original;
  final ValueChanged<bool> onZoomChanged;

  @override
  ConsumerState<_ZoomablePreview> createState() => _ZoomablePreviewState();
}

class _ZoomablePreviewState extends ConsumerState<_ZoomablePreview> {
  final _transform = TransformationController();
  late final Future<Uint8List> _bytes = _load();

  /// The "big" server preview (resized, cached); the original file when
  /// asked or when the server cannot make one (limited to 40 MB).
  Future<Uint8List> _load() async {
    final loader = ref.read(thumbnailLoaderProvider);
    final client = ref.read(cloudBackendProvider);
    if (loader == null || client == null) {
      throw const CloudException('No FileBrowser server configured.');
    }
    if (!widget.original) {
      final preview = await loader.load(widget.item, big: true, stillNeeded: () => mounted);
      if (preview != null) return preview;
    }
    if ((widget.item.size ?? 0) > 40 << 20) {
      throw const CloudException('This image is too large to preview: download it.');
    }
    return client.readBytes(widget.item.path, maxBytes: 40 << 20);
  }

  @override
  void initState() {
    super.initState();
    _transform.addListener(() {
      widget.onZoomChanged(_transform.value.getMaxScaleOnAxis() > 1.01);
    });
  }

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: _bytes,
      builder: (context, snap) {
        if (snap.hasError) {
          return EmptyState(
            icon: Icons.broken_image_outlined,
            title: 'Cannot load the image',
            message: describeError(snap.error!),
          );
        }
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        return GestureDetector(
          onDoubleTap: () => _transform.value = Matrix4.identity(),
          child: InteractiveViewer(
            transformationController: _transform,
            minScale: 1,
            maxScale: 8,
            child: Center(
              child: Image.memory(
                snap.data!,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => const EmptyState(
                  icon: Icons.broken_image_outlined,
                  title: 'Unsupported image format',
                  message: 'Download the file to open it with another app.',
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

// --- Video / audio ----------------------------------------------------------------

class _CloudPlayerPage extends ConsumerWidget {
  const _CloudPlayerPage({required this.item, this.onDownload});

  final FbItem item;
  final void Function(FbItem item)? onDownload;

  /// The `.srt` of the same name in the same folder, read through the server.
  static Future<ExternalSubtitle?> _subtitle(CloudBackend backend, FbItem video) async {
    final folder = await backend.list(fbPath.dirname(video.path));
    final file = findSubtitle(video.name, folder.items);
    if (file == null) return null;
    final bytes = await backend.readBytes(file.path, maxBytes: maxSubtitleBytes);
    return (name: file.name, data: decodeSubtitle(bytes));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final proxy = ref.read(fileBrowserMediaProxyProvider);
    final backend = ref.read(cloudBackendProvider);
    final session = ref.read(sessionProvider).session;
    final video = item.mediaKind == MediaKind.video;
    // On a TV a film fills the screen, with its own title bar.
    final immersive = video && TvMode.of(context) && proxy != null;
    return Scaffold(
      appBar: immersive
          ? null
          : AppBar(
              title: Text(item.name, overflow: TextOverflow.ellipsis),
              actions: _downloadAction(item, onDownload),
            ),
      body: proxy == null
          ? const EmptyState(icon: Icons.cloud_off_outlined, title: 'No FileBrowser server configured')
          : MediaPlayerView(
              title: item.name,
              isVideo: video,
              openUrl: () => proxy.urlFor(item),
              onDispose: proxy.release,
              loadSubtitle: video && backend != null
                  ? () => _subtitle(backend, item)
                  : null,
              resumeKey: session == null
                  ? null
                  : ResumeStore.key(
                      server: session.server,
                      username: session.username,
                      path: item.path,
                    ),
              fileSize: item.size,
              immersive: immersive,
              actions: immersive ? _downloadAction(item, onDownload) : const [],
            ),
    );
  }
}

// --- Text ----------------------------------------------------------------------------

class _CloudTextPage extends ConsumerStatefulWidget {
  const _CloudTextPage({
    required this.item,
    this.onDownload,
    this.onOpenExternally,
  });

  final FbItem item;
  final void Function(FbItem item)? onDownload;
  final void Function(FbItem item)? onOpenExternally;

  @override
  ConsumerState<_CloudTextPage> createState() => _CloudTextPageState();
}

class _CloudTextPageState extends ConsumerState<_CloudTextPage> {
  static const _limit = 2 << 20;

  late final Future<String> _text = () async {
    final client = ref.read(cloudBackendProvider);
    if (client == null) throw const CloudException('No FileBrowser server configured.');
    if ((widget.item.size ?? 0) > _limit) {
      throw const CloudException('This file is too large to preview: download it.');
    }
    final bytes = await client.readBytes(widget.item.path, maxBytes: _limit);
    if (bytes.take(4096).contains(0)) {
      throw UnsupportedError('This looks like a binary file. Download it instead.');
    }
    return utf8.decode(bytes, allowMalformed: true);
  }();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.item.name, overflow: TextOverflow.ellipsis),
        actions: [
          if (widget.item.size != null)
            Center(child: Text(formatBytes(widget.item.size))),
          if (widget.onOpenExternally != null)
            IconButton(
              tooltip: 'Open with another app',
              icon: const Icon(Icons.launch),
              onPressed: () {
                Navigator.pop(context);
                widget.onOpenExternally!(widget.item);
              },
            ),
          ..._downloadAction(widget.item, widget.onDownload),
        ],
      ),
      body: FutureBuilder<String>(
        future: _text,
        builder: (context, snap) {
          if (snap.hasError) {
            return EmptyState(
              icon: Icons.description_outlined,
              title: 'No preview available',
              message: describeError(snap.error!),
            );
          }
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          if (TvMode.of(context)) return _TvText(text: snap.data!);
          return Scrollbar(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SelectableText(snap.data!, style: AppTheme.mono(context, size: 12.5)),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// A text on a TV: up and down scroll it.
class _TvText extends StatefulWidget {
  const _TvText({required this.text});

  final String text;

  @override
  State<_TvText> createState() => _TvTextState();
}

class _TvTextState extends State<_TvText> {
  final _scroll = ScrollController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final down = event.logicalKey == LogicalKeyboardKey.arrowDown;
    final up = event.logicalKey == LogicalKeyboardKey.arrowUp;
    if (event is KeyUpEvent || (!down && !up) || !_scroll.hasClients) {
      return KeyEventResult.ignored;
    }
    // At the top, up goes to the buttons of the page.
    if (up && _scroll.offset <= 0) return KeyEventResult.ignored;
    _scroll.jumpTo(
      (_scroll.offset + (down ? 160 : -160))
          .clamp(0, _scroll.position.maxScrollExtent)
          .toDouble(),
    );
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _focus,
    autofocus: true,
    onKeyEvent: _onKey,
    child: SingleChildScrollView(
      controller: _scroll,
      padding: const EdgeInsets.all(24),
      child: SizedBox(
        width: double.infinity,
        child: Text(widget.text, style: AppTheme.mono(context, size: 14)),
      ),
    ),
  );
}
