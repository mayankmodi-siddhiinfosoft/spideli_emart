import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:spideliprovider/controller/dashboard_controller.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/ui/dashboard/dashboard_screen.dart';
import 'package:spideliprovider/utils/dark_theme_provider.dart';

/// No Firebase: the dashboard with an empty page.
class _IdleDashboard extends DashBoardController {
  @override
  // ignore: must_call_super
  void onInit() => isLoading.value = false;

  @override
  Widget getDrawerItemWidget(int pos) => const SizedBox.shrink();
}

/// The dashboard's "Double press to exit" (emulator tests of 8 Dec 2026).
void main() {
  // The bar had no duration, so after one Back it stayed at the top for good,
  // over the menu button.
  testWidgets('the double-press bar goes after the two seconds a second press exits in', (tester) async {
    await tester.pumpWidget(const GetMaterialApp(home: Scaffold()));
    final DashBoardController controller = DashBoardController();

    expect(await controller.onWillPop(), isFalse, reason: 'the first Back, even right after the dashboard opens, only warns');
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Double press to exit'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Double press to exit'), findsNothing);
  });

  // Signed in, the dashboard is the only page. Under WillPopScope Flutter did
  // not claim Back for it, so on Android 16+ one Back closed the app, without
  // the warning.
  testWidgets('the dashboard, the only page, keeps Back: a warning first, then the second press leaves', (tester) async {
    final List<MethodCall> calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    addTearDown(Get.reset);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => DarkThemeProvider(),
      child: GetMaterialApp(theme: DsTheme.light(), home: const Scaffold()),
    ));
    Get.put<DashBoardController>(_IdleDashboard());
    // As after sign-in: the dashboard replaces every other page.
    Get.offAll(() => const DashBoardScreen());
    await tester.pumpAndSettle();

    int exits() => calls.where((c) => c.method == 'SystemNavigator.pop').length;
    Future<void> back() async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'flutter/navigation',
        const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute')),
        (_) {},
      );
      await tester.pump(const Duration(milliseconds: 500));
    }

    expect(calls.lastWhere((c) => c.method == 'SystemNavigator.setFrameworkHandlesBack').arguments, isTrue,
        reason: 'Android 16+ only lets the app see Back when it says it handles it');

    await back();
    expect(find.text('Double press to exit'), findsOneWidget);
    expect(exits(), 0);

    await back();
    expect(exits(), 1);

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });
}
