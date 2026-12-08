import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vendor/app/dash_board_screens/dash_board_screen.dart';
import 'package:vendor/app/help_support_screen/help_support_screen.dart';
import 'package:vendor/controller/dash_board_controller.dart';
import 'package:vendor/controller/help_support_controller.dart';
import 'package:vendor/themes/ds/ds.dart';
import 'package:vendor/themes/theme_controller.dart';
import 'package:vendor/utils/preferences.dart';

/// No Firebase or saved settings: the screens as they load.
class _IdleDashboard extends DashBoardController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

class _IdleHelp extends HelpSupportController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

class _LightTheme extends ThemeController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

/// Back on the support chat (8 Dec 2026). A tapped admin-chat push opens it
/// as the only page (Get.offAll); under WillPopScope Flutter did not claim
/// Back for it, so on Android 16+ Back closed the app instead of opening the
/// dashboard.
void main() {
  late List<MethodCall> calls;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await Preferences.initPref();
  });

  Future<void> pumpApp(WidgetTester tester, Widget home) async {
    calls = <MethodCall>[];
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
      home: home,
    ));
    Get.put<ThemeController>(_LightTheme());
    Get.put<DashBoardController>(_IdleDashboard());
    Get.put<HelpSupportController>(_IdleHelp());
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/navigation',
      const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute')),
      (_) {},
    );
    await settle(tester);
  }

  testWidgets('opened from a push as the only page, Back opens the dashboard instead of closing the app', (tester) async {
    await pumpApp(tester, const Scaffold());
    await Preferences.setBoolean(Preferences.isClickOnNotification, true);
    Get.offAll(HelpSupportScreen(isNavigateViaNotification: true));
    await settle(tester);
    expect(find.byType(HelpSupportScreen), findsOneWidget);

    expect(calls.lastWhere((c) => c.method == 'SystemNavigator.setFrameworkHandlesBack').arguments, isTrue,
        reason: 'Android 16+ only lets the app see Back when it says it handles it');

    await back(tester);
    expect(find.byType(DashBoardScreen), findsOneWidget);
    expect(find.byType(HelpSupportScreen), findsNothing);
    expect(Preferences.getBoolean(Preferences.isClickOnNotification), isFalse);
    expect(calls.where((c) => c.method == 'SystemNavigator.pop'), isEmpty);
  });

  testWidgets('opened from the profile, Back returns to the page before', (tester) async {
    await pumpApp(tester, const Scaffold(body: Text('Profile page')));
    Get.to(HelpSupportScreen(isNavigateViaNotification: false));
    await settle(tester);
    expect(find.byType(HelpSupportScreen), findsOneWidget);

    await back(tester);
    expect(find.byType(HelpSupportScreen), findsNothing);
    expect(find.text('Profile page'), findsOneWidget);
    expect(calls.where((c) => c.method == 'SystemNavigator.pop'), isEmpty);
  });
}
