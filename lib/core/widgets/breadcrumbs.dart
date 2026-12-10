import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

final _posix = p.posix;

/// Horizontal, scrollable path bar: / › photos › 2026
///
/// Works with POSIX paths (FileBrowser paths and paths on the NAS).
class Breadcrumbs extends StatefulWidget {
  const Breadcrumbs({
    super.key,
    required this.path,
    required this.onTap,
    this.root = '/',
    this.rootLabel,
  });

  final String path;
  final ValueChanged<String> onTap;

  /// Navigation floor (a USB mount point...). Segments above are hidden.
  final String root;
  final String? rootLabel;

  @override
  State<Breadcrumbs> createState() => _BreadcrumbsState();
}

class _BreadcrumbsState extends State<Breadcrumbs> {
  final _scroll = ScrollController();

  @override
  void didUpdateWidget(Breadcrumbs old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(
            _scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
          );
        }
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final crumbs = <(String label, String path)>[];
    final root = widget.root;
    crumbs.add((widget.rootLabel ?? (root == '/' ? '/' : _posix.basename(root)), root));
    if (widget.path != root && widget.path.startsWith(root)) {
      final relative = _posix.relative(widget.path, from: root);
      var current = root;
      for (final part in _posix.split(relative)) {
        if (part == '.') continue;
        current = _posix.join(current, part);
        crumbs.add((part, current));
      }
    }
    final theme = Theme.of(context);
    return SizedBox(
      height: 44,
      child: ListView.separated(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        itemCount: crumbs.length,
        separatorBuilder: (_, _) => Icon(
          Icons.chevron_right,
          size: 18,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        itemBuilder: (context, i) {
          final (label, path) = crumbs[i];
          final last = i == crumbs.length - 1;
          return Center(
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: last ? null : () => widget.onTap(path),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Text(
                  label,
                  style: TextStyle(
                    fontWeight: last ? FontWeight.w800 : FontWeight.w500,
                    color: last ? theme.colorScheme.onSurface : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
