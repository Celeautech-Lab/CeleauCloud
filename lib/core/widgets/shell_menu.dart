import 'package:material_ui/material_ui.dart';

/// Lets a page of the shell open the navigation menu. Present on narrow screens
/// only: elsewhere the column is always visible.
class ShellMenu extends InheritedWidget {
  const ShellMenu({
    super.key,
    required this.open,
    required this.alerts,
    required super.child,
  });

  final VoidCallback open;

  /// NAS alerts, shown on the button since the menu hides the Dashboard.
  final int alerts;

  /// The ☰ button of an app bar, or null where there is no hidden menu.
  static Widget? button(BuildContext context) {
    final menu = context.dependOnInheritedWidgetOfExactType<ShellMenu>();
    if (menu == null) return null;
    const icon = Icon(Icons.menu);
    return IconButton(
      tooltip: 'Menu',
      icon: menu.alerts > 0
          ? Badge(label: Text('${menu.alerts}'), child: icon)
          : icon,
      onPressed: menu.open,
    );
  }

  @override
  bool updateShouldNotify(ShellMenu old) => old.alerts != alerts;
}
