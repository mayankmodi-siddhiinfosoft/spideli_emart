import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:vendor/app/dash_board_screens/dash_board_screen.dart';
import 'package:vendor/controller/dash_board_controller.dart';
import 'package:vendor/themes/ds/ds.dart';
import 'package:vendor/themes/theme_controller.dart';

/// No Firebase or saved settings: the dashboard as it loads.
class _IdleDashboard extends DashBoardController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

class _LightTheme extends ThemeController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

/// Back on the Store dashboard (emulator test of 8 Dec 2026): the toast says
/// "Double press to exit", but the second press did nothing, a third one left,
/// and from then on a single Back closed the app without the warning.
void main() {
  test('a second press within two seconds of the first leaves, a later one warns again', () {
    final DashBoardController controller = DashBoardController();
    final DateTime first = DateTime(2026, 12, 8, 9);

    expect(controller.isSecondBackPress(first), isFalse);
    expect(controller.isSecondBackPress(first.add(const Duration(seconds: 1))), isTrue);
    expect(controller.isSecondBackPress(first.add(const Duration(seconds: 5))), isFalse, reason: 'too late: a new first press');
    expect(controller.isSecondBackPress(first.add(const Duration(seconds: 6))), isTrue);
  });

  testWidgets('the dashboard keeps Back: a warning, then the second press leaves, and a later press warns again', (tester) async {
    final List<MethodCall> calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    addTearDown(Get.reset);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    await tester.pumpWidget(GetMaterialApp(
      theme: DsTheme.light(),
      builder: (context, child) => DsBrandTheme(child: EasyLoading.init()(context, child)),
      home: const Scaffold(),
    ));
    Get.put<ThemeController>(_LightTheme());
    Get.put<DashBoardController>(_IdleDashboard());
    // As after sign-in: the dashboard replaces every other page.
    Get.offAll(() => const DashBoardScreen());
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();

    int exits() => calls.where((c) => c.method == 'SystemNavigator.pop').length;
    Future<void> back() async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'flutter/navigation',
        const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute')),
        (_) {},
      );
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    expect(calls.lastWhere((c) => c.method == 'SystemNavigator.setFrameworkHandlesBack').arguments, isTrue,
        reason: 'Android 16+ only lets the app see Back when it says it handles it');

    await back();
    expect(find.text('Double press to exit'), findsOneWidget);
    expect(exits(), 0);

    await back();
    expect(exits(), 1);

    // Five seconds later (pump does not move DateTime.now()).
    await tester.pump(const Duration(seconds: 3));
    final DashBoardController controller = Get.find<DashBoardController>();
    controller.currentBackPressTime = controller.currentBackPressTime!.subtract(const Duration(seconds: 5));
    await back();
    expect(exits(), 1, reason: 'a press long after warns again instead of leaving');
    expect(find.text('Double press to exit'), findsOneWidget);
    expect(calls.lastWhere((c) => c.method == 'SystemNavigator.setFrameworkHandlesBack').arguments, isTrue);

    await tester.pump(const Duration(seconds: 3));
  });
}
