import 'package:material_ui/material_ui.dart';

/// Tells a page whether it is the visible tab (pages pause timers when not).
class ActiveTabScope extends InheritedWidget {
  const ActiveTabScope({super.key, required this.active, required super.child});

  final bool active;

  static bool isActive(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ActiveTabScope>()?.active ??
      true;

  @override
  bool updateShouldNotify(ActiveTabScope old) => old.active != active;
}
