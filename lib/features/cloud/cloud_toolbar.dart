import 'package:material_ui/material_ui.dart';

/// One tool of the Cloud. [run] receives the context of the button pressed, to
/// anchor a menu on it.
class CloudTool {
  const CloudTool({
    required this.label,
    required this.icon,
    this.run,
    this.tooltip,
    this.selected = false,
    this.badge = false,
  });

  /// Name in the ⋮ menu, and tooltip unless [tooltip] says more.
  final String label;
  final Widget icon;
  final String? tooltip;

  /// Null = disabled; [tooltip] then says why.
  final void Function(BuildContext anchor)? run;
  final bool selected;

  /// Something is going on: marked on ⋮ when the tool is in there.
  final bool badge;
}

/// How many of [tools] are shown as icons in [width], keeping room for ⋮.
int toolbarCapacity(int tools, double width, double slot) =>
    ((width / slot).floor() - 1).clamp(0, tools);

/// The icon bar above the search field. [tools] are ordered by use, left to
/// right: on narrow screens the last ones move into ⋮, which also holds [more].
class CloudToolbar extends StatelessWidget {
  const CloudToolbar({super.key, required this.tools, required this.more});

  static const slot = 48.0;

  final List<CloudTool> tools;
  final List<CloudTool> more;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final shown = toolbarCapacity(tools.length, constraints.maxWidth, slot);
          final hidden = tools.sublist(shown);
          return Row(
            children: [
              for (final tool in tools.take(shown))
                SizedBox(
                  width: slot,
                  child: Builder(
                    builder: (anchor) => IconButton(
                      // On hover with a mouse, on long press by touch.
                      tooltip: tool.tooltip ?? tool.label,
                      isSelected: tool.selected,
                      icon: tool.icon,
                      onPressed: tool.run == null
                          ? null
                          : () => tool.run!(anchor),
                    ),
                  ),
                ),
              if (hidden.isNotEmpty || more.isNotEmpty)
                SizedBox(
                  width: slot,
                  child: Builder(
                    builder: (anchor) => PopupMenuButton<CloudTool>(
                      tooltip: 'More actions',
                      icon: Badge(
                        isLabelVisible: hidden.any((t) => t.badge),
                        smallSize: 8,
                        child: const Icon(Icons.more_vert),
                      ),
                      onSelected: (tool) => tool.run?.call(anchor),
                      itemBuilder: (_) => [
                        for (final tool in hidden) _entry(tool),
                        if (hidden.isNotEmpty && more.isNotEmpty)
                          const PopupMenuDivider(),
                        for (final tool in more) _entry(tool),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  static PopupMenuEntry<CloudTool> _entry(CloudTool tool) => PopupMenuItem(
    value: tool,
    enabled: tool.run != null,
    child: Row(
      children: [
        tool.icon,
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            tool.run == null ? tool.tooltip ?? tool.label : tool.label,
          ),
        ),
        if (tool.selected) ...[
          const SizedBox(width: 12),
          const Icon(Icons.check, size: 18),
        ],
      ],
    ),
  );
}
