import 'package:driver/constant/show_toast_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

/// Back on a Driver dashboard. Put it in the dashboard Scaffold's `body`, so
/// it finds that Scaffold's menu.
///
/// After sign-in a dashboard is the only page (`Get.offAll`). On Android 14+
/// with predictive Back (the test AVD is API 37, the app targets 36) Flutter
/// receives Back for the only page only while a `PopScope` blocks it. The
/// dashboards had none, so Back closed the app, also with the menu open
/// (emulator, 22-23 Dec 2026). A blocking PopScope also keeps an open menu
/// from closing by itself, so this closes it.
///
/// Order: an open menu closes; a page picked from the menu goes back to the
/// dashboard's home page; on the home page the first press warns ("Double
/// press to exit", as in the Store and Provider apps) and a second one within
/// two seconds leaves the app.
class DashboardBack extends StatelessWidget {
  const DashboardBack({super.key, required this.atHome, required this.toHome, required this.child});

  /// The dashboard's home page is showing (not a page picked from the menu).
  final bool atHome;

  /// Shows the dashboard's home page.
  final VoidCallback toHome;

  final Widget child;

  /// When the warning showed. Shared by every dashboard: the multi-service
  /// shell shows one at a time.
  static DateTime? _warnedAt;

  /// Whether a press at [now] leaves the app: it comes within two seconds of
  /// the warning. Otherwise the warning shows (again) from [now].
  static bool isSecondPress(DateTime now) {
    final DateTime? warned = _warnedAt;
    if (warned != null && !now.isBefore(warned) && now.difference(warned) <= const Duration(seconds: 2)) {
      _warnedAt = null;
      return true;
    }
    _warnedAt = now;
    return false;
  }

  /// The clock; tests move it.
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  @visibleForTesting
  static void reset() {
    _warnedAt = null;
    clock = DateTime.now;
  }

  void _onBack(BuildContext context) {
    // The multi-service shell keeps every service's dashboard alive in an
    // IndexedStack, and every PopScope of the page hears Back: only the
    // dashboard on screen answers.
    if (!DashboardTab.isActive(context)) return;
    final ScaffoldState? scaffold = Scaffold.maybeOf(context);
    if (scaffold != null && scaffold.isDrawerOpen) {
      scaffold.closeDrawer();
      return;
    }
    if (!atHome) {
      toHome();
      return;
    }
    if (isSecondPress(clock())) {
      SystemNavigator.pop();
    } else {
      ShowToastDialog.showToast("Double press to exit".tr);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, _) {
        if (!didPop) _onBack(context);
      },
      child: child,
    );
  }
}

/// One service's dashboard in the multi-service shell; [active] while its tab
/// is selected.
class DashboardTab extends InheritedWidget {
  const DashboardTab({super.key, required this.active, required super.child});

  final bool active;

  /// Outside the shell a dashboard is always the one on screen.
  static bool isActive(BuildContext context) => context.getInheritedWidgetOfExactType<DashboardTab>()?.active ?? true;

  @override
  bool updateShouldNotify(DashboardTab oldWidget) => oldWidget.active != active;
}
