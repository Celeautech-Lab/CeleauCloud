import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../core/widgets/shell_menu.dart';
import '../../providers/alerts_provider.dart';
import '../../providers/versions_provider.dart';
import '../../providers/activity_provider.dart';
import '../../providers/backup_provider.dart';
import '../../providers/parity_provider.dart';
import '../../providers/session_provider.dart';
import '../../providers/trash_provider.dart';
import '../../providers/update_provider.dart';
import '../cloud/cloud_page.dart';
import '../control/snapraid_page.dart';
import '../dashboard/dashboard_page.dart';
import '../alerts/alerts_page.dart';
import '../family/accounts_page.dart';
import '../logs/logs_page.dart';
import '../power/power_panel.dart';
import '../power/shutdown_guard_dialog.dart';
import '../settings/settings_page.dart';
import '../terminal/terminal_page.dart';
import '../update/update_page.dart';
import '../usb/usb_watcher.dart';
import 'active_tab.dart';
import 'nav_menu.dart';

export 'active_tab.dart';
export 'nav_menu.dart' show HomeTab;

final homeTabProvider = NotifierProvider<HomeTabNotifier, HomeTab>(
  HomeTabNotifier.new,
);

class HomeTabNotifier extends Notifier<HomeTab> {
  @override
  HomeTab build() => HomeTab.cloud;

  void select(HomeTab tab) => state = tab;
}

/// Adaptive shell: a fixed vertical menu from 800 px, the same menu in a drawer
/// opened by ☰ below.
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  final _scaffold = GlobalKey<ScaffoldState>();

  /// Pages are built on first visit and then kept alive.
  final Set<HomeTab> _visited = {HomeTab.cloud};

  /// Keeps the pages when the window crosses the narrow/wide limit.
  final _pagesKey = GlobalKey();

  Widget _page(HomeTab tab) => switch (tab) {
    // Its own messenger: snack bars then push the Upload button up instead of
    // covering it.
    HomeTab.cloud => const ScaffoldMessenger(child: CloudPage()),
    HomeTab.dashboard => const DashboardPage(),
    HomeTab.alerts => const AlertsPage(),
    HomeTab.family => const AccountsPage(),
    HomeTab.snapraid => const SnapraidPage(),
    HomeTab.logs => const LogsPage(),
    HomeTab.consoles => const TerminalPage(),
    HomeTab.settings => const SettingsPage(),
  };

  /// Only administrators watch for USB drives.
  static Widget _watched(bool admin, Widget child) =>
      admin ? UsbWatcher(child: child) : child;

  void _select(HomeTab tab) {
    _scaffold.currentState?.closeDrawer();
    ref.read(homeTabProvider.notifier).select(tab);
  }

  void _power() {
    _scaffold.currentState?.closeDrawer();
    showPowerPanel(context);
  }

  @override
  Widget build(BuildContext context) {
    // At opening: purge old trash, and (administrators) publish parity dates.
    ref.watch(trashPurgeProvider);
    ref.watch(versionsPurgeProvider);
    ref.watch(parityFromPiProvider);
    // While this device transfers, leave the signal that keeps the NAS on.
    ref.watch(activityReporterProvider);
    ref.watch(backupProvider.select((s) => s.enabled));
    ref.listen(updateCheckProvider, (previous, next) {
      final release = next.value;
      if (release != null && previous?.value == null) {
        UpdatePage.open(context, release);
      }
    });
    // Administration pages do not even exist for other accounts.
    final admin = ref.watch(isAdminProvider);
    final tabs = HomeTab.of(admin: admin);
    if (admin) ref.watch(alertsFeedProvider);
    final alerts = ref.watch(unreadAlertsProvider);
    final selected = ref.watch(homeTabProvider);
    final current = tabs.contains(selected) ? selected : HomeTab.cloud;
    _visited.add(current);
    final width = MediaQuery.sizeOf(context).width;
    final narrow = width < Breakpoints.rail;
    final compact = !narrow && width < Breakpoints.extendedRail;

    final pages = IndexedStack(
      key: _pagesKey,
      index: tabs.indexOf(current),
      children: [
        for (final tab in tabs)
          ActiveTabScope(
            key: ValueKey(tab),
            active: tab == current,
            child: _visited.contains(tab) ? _page(tab) : const SizedBox.shrink(),
          ),
      ],
    );

    NavMenu menu({required bool compact}) => NavMenu(
      admin: admin,
      current: current,
      alerts: alerts,
      compact: compact,
      onSelected: _select,
      onPower: _power,
    );

    final Widget shell;
    if (narrow) {
      shell = Scaffold(
        key: _scaffold,
        // Half the screen, but wide enough for the labels.
        drawer: Drawer(
          width: width / 2 < 220 ? 220 : width / 2,
          child: SafeArea(child: menu(compact: false)),
        ),
        body: ShellMenu(
          open: () => _scaffold.currentState?.openDrawer(),
          alerts: alerts,
          child: pages,
        ),
      );
    } else {
      shell = Scaffold(
        key: _scaffold,
        body: SafeArea(
          child: Row(
            children: [
              SizedBox(
                width: compact ? 96 : 220,
                child: menu(compact: compact),
              ),
              const VerticalDivider(width: 1, thickness: 1),
              Expanded(child: pages),
            ],
          ),
        ),
      );
    }

    // "Back" closes the menu, then returns to the Cloud, then leaves the app.
    return PopScope(
      canPop: current == HomeTab.cloud,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_scaffold.currentState?.isDrawerOpen ?? false) {
          _scaffold.currentState?.closeDrawer();
        } else {
          _select(HomeTab.cloud);
        }
      },
      child: _watched(
        admin,
        admin
            ? Column(
                children: [
                  Expanded(child: shell),
                  const PendingShutdownBar(),
                ],
              )
            : shell,
      ),
    );
  }
}
