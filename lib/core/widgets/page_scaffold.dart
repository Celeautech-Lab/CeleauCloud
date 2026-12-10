import 'package:material_ui/material_ui.dart';

import '../constants.dart';
import 'brand.dart';
import 'shell_menu.dart';

/// Scaffold of a top-level destination. On small screens the app bar carries
/// the ☰ button and the logo (there is no column to show them).
class PageScaffold extends StatelessWidget {
  const PageScaffold({
    super.key,
    required this.title,
    required this.body,
    this.actions = const [],
    this.floatingActionButton,
    this.bottom,
  });

  final String title;
  final Widget body;
  final List<Widget> actions;
  final Widget? floatingActionButton;
  final PreferredSizeWidget? bottom;

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < Breakpoints.rail;
    final menu = ShellMenu.button(context);
    return Scaffold(
      appBar: AppBar(
        leading: menu,
        titleSpacing: menu != null ? 0 : (narrow ? 12 : 24),
        title: narrow ? BrandTitle(subtitle: title) : Text(title),
        actions: [...actions, const SizedBox(width: 8)],
        bottom: bottom,
      ),
      floatingActionButton: floatingActionButton,
      body: SafeArea(top: false, child: body),
    );
  }
}

/// Centers page content and limits its width on very large windows.
class PageBody extends StatelessWidget {
  const PageBody({
    super.key,
    required this.children,
    this.maxWidth = 1280,
    this.padding = const EdgeInsets.all(16),
    this.controller,
  });

  final List<Widget> children;
  final double maxWidth;
  final EdgeInsets padding;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    return ListView(
      controller: controller,
      padding: EdgeInsets.zero,
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Padding(
              padding: padding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
