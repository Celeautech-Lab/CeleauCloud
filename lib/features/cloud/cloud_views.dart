import 'package:material_ui/material_ui.dart';

import '../../core/widgets/breadcrumbs.dart';
import '../../services/cloud/cloud_backend.dart';
import '../../services/family/session.dart';

/// Switches between "My files" and "Family".
class CloudViewChips extends StatelessWidget {
  const CloudViewChips({
    super.key,
    required this.session,
    required this.root,
    required this.onSelected,
  });

  final CloudSession session;
  final String root;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final views = session.views;
    if (views.length < 2) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Wrap(
          spacing: 8,
          children: [
            for (final view in views)
              ChoiceChip(
                label: Text(view.label),
                selected: view.root == root,
                onSelected: (_) => onSelected(view.root),
              ),
          ],
        ),
      ),
    );
  }
}

/// Breadcrumbs that start at the view [root] instead of the server root.
class CloudBreadcrumbs extends StatelessWidget {
  const CloudBreadcrumbs({
    super.key,
    required this.session,
    required this.path,
    required this.onTap,
  });

  final CloudSession session;
  final String path;
  final ValueChanged<String> onTap;

  @override
  Widget build(BuildContext context) {
    final root = session.rootOf(path);
    final label = session.views
        .firstWhere((v) => v.root == root, orElse: () => session.views.first)
        .label;
    final relative = path == root
        ? '/'
        : normalizeFbPath(fbPath.relative(path, from: root));
    return Breadcrumbs(
      path: relative,
      rootLabel: label,
      onTap: (p) => onTap(p == '/' ? root : normalizeFbPath('$root$p')),
    );
  }
}
