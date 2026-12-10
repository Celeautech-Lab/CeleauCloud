import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../core/widgets/brand.dart';

/// Destinations of the app, in the order of the menu: most used first,
/// Settings apart at the bottom.
enum HomeTab {
  cloud('Cloud', Icons.cloud_outlined, Icons.cloud),
  dashboard('Dashboard', Icons.dashboard_outlined, Icons.dashboard),
  alerts('Alerts', Icons.warning_amber_outlined, Icons.warning_amber),
  family('Family & quotas', Icons.group_outlined, Icons.group),
  snapraid('SnapRAID', Icons.shield_outlined, Icons.shield),
  logs('Logs', Icons.receipt_long_outlined, Icons.receipt_long),
  consoles('Consoles', Icons.terminal, Icons.terminal),
  settings('Settings', Icons.settings_outlined, Icons.settings);

  const HomeTab(this.label, this.icon, this.selectedIcon);

  final String label;
  final IconData icon;
  final IconData selectedIcon;

  bool get adminOnly => this != cloud && this != settings;

  static List<HomeTab> of({required bool admin}) => [
    for (final tab in values)
      if (admin || !tab.adminOnly) tab,
  ];
}

/// The button of the menu that opens a panel instead of a page: "Power" for an
/// administrator, "Wake" for a member. It sits after [powerAfter].
String powerLabel({required bool admin}) => admin ? 'Power' : 'Wake';

HomeTab powerAfter({required bool admin}) =>
    admin ? HomeTab.dashboard : HomeTab.cloud;

/// The vertical menu: a fixed column on large screens, the drawer on phones.
class NavMenu extends StatelessWidget {
  const NavMenu({
    super.key,
    required this.admin,
    required this.current,
    required this.alerts,
    required this.compact,
    required this.onSelected,
    required this.onPower,
  });

  final bool admin;
  final HomeTab current;
  final int alerts;

  /// Icons above short labels, for medium windows.
  final bool compact;
  final ValueChanged<HomeTab> onSelected;
  final VoidCallback onPower;

  Widget _tab(HomeTab tab) {
    final selected = tab == current;
    Widget icon = Icon(selected ? tab.selectedIcon : tab.icon);
    if (tab == HomeTab.alerts && alerts > 0) {
      icon = Badge(label: Text('$alerts'), child: icon);
    }
    return _MenuItem(
      icon: icon,
      label: tab.label,
      selected: selected,
      compact: compact,
      onTap: () => onSelected(tab),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tabs = HomeTab.of(admin: admin);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.all(compact ? 10 : 16),
          child: compact
              ? const Center(child: BrandLogo.square(height: 40))
              : const Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(child: BrandLogo.wide(height: 32)),
                ),
        ),
        Expanded(
          // Scrollable so short landscape windows never overflow.
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final tab in tabs)
                  if (tab != HomeTab.settings) ...[
                    _tab(tab),
                    if (tab == powerAfter(admin: admin))
                      _MenuItem(
                        icon: const Icon(Icons.power_settings_new),
                        label: powerLabel(admin: admin),
                        selected: false,
                        compact: compact,
                        onTap: onPower,
                      ),
                  ],
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        _tab(HomeTab.settings),
        if (!compact)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 12, 12),
            child: Text(
              '${AppInfo.name} ${AppInfo.version}',
              style: Theme.of(context).textTheme.bodySmall,
              overflow: TextOverflow.ellipsis,
            ),
          )
        else
          const SizedBox(height: 8),
      ],
    );
  }
}

class _MenuItem extends StatelessWidget {
  const _MenuItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.compact,
    required this.onTap,
  });

  final Widget icon;
  final String label;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final color = selected ? scheme.onPrimary : scheme.onSurface;
    final style = (compact ? text.labelSmall : text.bodyMedium)?.copyWith(
      color: color,
      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
    );
    final content = compact
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              icon,
              const SizedBox(height: 4),
              Text(label, style: style, textAlign: TextAlign.center),
            ],
          )
        : Row(
            children: [
              icon,
              const SizedBox(width: 12),
              Expanded(
                child: Text(label, style: style, overflow: TextOverflow.ellipsis),
              ),
            ],
          );
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 8, vertical: compact ? 1 : 2),
      child: Semantics(
        selected: selected,
        button: true,
        child: Material(
          color: selected ? scheme.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 2 : 12,
                vertical: compact ? 5 : 11,
              ),
              child: IconTheme.merge(
                data: IconThemeData(color: color),
                child: content,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
