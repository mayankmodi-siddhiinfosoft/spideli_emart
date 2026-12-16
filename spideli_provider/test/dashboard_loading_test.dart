import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:spideliprovider/controller/dashboard_controller.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/ui/dashboard/dashboard_screen.dart';
import 'package:spideliprovider/utils/dark_theme_provider.dart';

/// No Firebase: loading ends when the test says so, after the first frame,
/// as after a sign-in (the profile, then the region, are read first).
class _LoadingDashboard extends DashBoardController {
  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  Widget getDrawerItemWidget(int pos) => const Text('the bookings');
}

/// Emulator test of 15 Dec 2026: after signing in, the dashboard stayed on its
/// skeleton for good. The page read `isLoading` in a Builder below GetX, where
/// GetX does not see the read, so the end of loading rebuilt nothing.
void main() {
  testWidgets('the page shows as soon as loading ends, after the first frame', (tester) async {
    addTearDown(Get.reset);
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => DarkThemeProvider(),
      child: GetMaterialApp(theme: DsTheme.light(), home: const Scaffold()),
    ));
    final DashBoardController controller = Get.put<DashBoardController>(_LoadingDashboard());
    Get.offAll(() => const DashBoardScreen());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(controller.isLoading.value, isTrue);
    expect(find.text('the bookings'), findsNothing, reason: 'still loading: the skeleton');

    controller.isLoading.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('the bookings'), findsOneWidget);
  });
}
