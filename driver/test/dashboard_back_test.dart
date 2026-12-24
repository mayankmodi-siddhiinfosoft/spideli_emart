import 'dart:io';

import 'package:driver/app/widgets/dashboard_back.dart';
import 'package:driver/lang/app_ar.dart';
import 'package:driver/lang/app_en.dart';
import 'package:driver/lang/app_fr.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Back on the Driver's dashboards (emulator, 22-23 Dec 2026: API 37 with
/// predictive Back; Back with the menu open closed the app).
void main() {
  late List<MethodCall> calls;

  setUp(() {
    DashboardBack.reset();
    EasyLoading.instance.animationDuration = Duration.zero;
  });

  /// A dashboard as the app builds one: the only page after sign-in, a menu,
  /// pages picked from the menu, the home page as page 0.
  Widget dashboard(RxInt page, {String name = 'Delivery'}) => Obx(() => Scaffold(
        appBar: AppBar(
          leading: Builder(
            builder: (context) => IconButton(key: Key('menu_$name'), icon: const Icon(Icons.menu), onPressed: () => Scaffold.of(context).openDrawer()),
          ),
        ),
        drawer: Drawer(child: Text('$name menu')),
        body: DashboardBack(
          atHome: page.value == 0,
          toHome: () => page.value = 0,
          child: Text(page.value == 0 ? '$name home' : '$name page ${page.value}'),
        ),
      ));

  Future<void> open(WidgetTester tester, Widget Function() page) async {
    calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    addTearDown(Get.reset);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(GetMaterialApp(builder: EasyLoading.init(), home: const Scaffold()));
    // As after sign-in: the dashboard replaces every other page.
    Get.offAll(page);
    await tester.pumpAndSettle();
  }

  int exits() => calls.where((c) => c.method == 'SystemNavigator.pop').length;

  Future<void> back(WidgetTester tester) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/navigation',
      const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute')),
      (_) {},
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> toastGone(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  }

  testWidgets('the dashboard, the only page, keeps Back: the open menu closes first, then a warning, then the second press leaves', (tester) async {
    final RxInt page = 0.obs;
    await open(tester, () => dashboard(page));

    expect(calls.lastWhere((c) => c.method == 'SystemNavigator.setFrameworkHandlesBack').arguments, isTrue,
        reason: 'Android 14+ with predictive Back only lets the app see Back when it says it handles it');

    await tester.tap(find.byKey(const Key('menu_Delivery')));
    await tester.pumpAndSettle();
    expect(find.text('Delivery menu'), findsOneWidget);

    await back(tester);
    await tester.pumpAndSettle();
    expect(find.text('Delivery menu'), findsNothing, reason: 'Back closes the open menu');
    expect(find.text('Delivery home'), findsOneWidget);
    expect(find.text('Double press to exit'), findsNothing);
    expect(exits(), 0);

    await back(tester);
    expect(find.text('Double press to exit'), findsOneWidget);
    expect(exits(), 0);

    await back(tester);
    expect(exits(), 1);
    await toastGone(tester);
  });

  testWidgets('a page picked from the menu goes back to the home page; a slow second press only warns again', (tester) async {
    final RxInt page = 2.obs;
    await open(tester, () => dashboard(page));
    expect(find.text('Delivery page 2'), findsOneWidget);

    await back(tester);
    await tester.pumpAndSettle();
    expect(find.text('Delivery home'), findsOneWidget);
    expect(find.text('Double press to exit'), findsNothing);
    expect(exits(), 0);

    DateTime now = DateTime(2026, 12, 23, 10);
    DashboardBack.clock = () => now;
    await back(tester);
    expect(find.text('Double press to exit'), findsOneWidget);
    await toastGone(tester);
    // More than two seconds later: a new warning, not an exit.
    now = now.add(const Duration(seconds: 3));
    await back(tester);
    expect(exits(), 0);
    expect(find.text('Double press to exit'), findsOneWidget);
    await toastGone(tester);
  });

  testWidgets('multi-service shell: only the dashboard on screen answers Back', (tester) async {
    final RxInt tab = 1.obs;
    final RxInt delivery = 3.obs;
    final RxInt cab = 0.obs;
    await open(
      tester,
      () => Obx(() => Scaffold(
            body: IndexedStack(index: tab.value, children: [
              DashboardTab(active: tab.value == 0, child: dashboard(delivery, name: 'Delivery')),
              DashboardTab(active: tab.value == 1, child: dashboard(cab, name: 'Cab')),
            ]),
          )),
    );

    await tester.tap(find.byKey(const Key('menu_Cab')));
    await tester.pumpAndSettle();
    await back(tester);
    await tester.pumpAndSettle();
    expect(find.text('Cab menu'), findsNothing);
    expect(delivery.value, 3, reason: 'the hidden delivery dashboard stays on its page');

    await back(tester);
    expect(find.text('Double press to exit'), findsOneWidget, reason: 'one warning, from the cab dashboard');
    await back(tester);
    expect(exits(), 1, reason: 'one exit, not one per dashboard');
    expect(delivery.value, 3);
    await toastGone(tester);
  });

  test('the second press counts within two seconds of the warning only', () {
    final DateTime t0 = DateTime(2026, 12, 23, 10);
    expect(DashboardBack.isSecondPress(t0), isFalse);
    expect(DashboardBack.isSecondPress(t0.add(const Duration(milliseconds: 1500))), isTrue);
    expect(DashboardBack.isSecondPress(t0.add(const Duration(seconds: 3))), isFalse, reason: 'after an exit the next press warns again');
    expect(DashboardBack.isSecondPress(t0.add(const Duration(seconds: 6))), isFalse);
  });

  test('the warning has its French and Arabic', () {
    expect(enUS['Double press to exit'], 'Double press to exit');
    expect(trFR['Double press to exit'], 'Appuyez deux fois pour quitter');
    expect(lnAr['Double press to exit'], 'اضغط مرتين للخروج');
  });

  // The dashboards need Firebase to build, so their source is checked: each
  // one opened after sign-in (DashboardNavigation.pageFor) has the Back of
  // the tests above.
  test('every dashboard of the app keeps Back', () {
    const List<String> dashboards = [
      'lib/app/dash_board_screen/dash_board_screen.dart',
      'lib/app/cab_screen/cab_dashboard_screen.dart',
      'lib/app/parcel_screen/parcel_dashboard_screen.dart',
      'lib/app/rental_service/rental_dashboard_screen.dart',
      'lib/app/owner_screen/owner_dashboard_screen.dart',
      'lib/app/real_estate_owner/real_estate_owner_dashboard_screen.dart',
    ];
    for (final String path in dashboards) {
      final String source = File(path).readAsStringSync();
      expect(RegExp(r'body: DashboardBack\(').allMatches(source).length, 1, reason: path);
      expect(source, isNot(contains('canPop: page ==')), reason: '$path: a PopScope that lets Back go closes the app on its home page');
    }
    final String shell = File('lib/app/multi_service/multi_service_dashboard_screen.dart').readAsStringSync();
    expect(shell, contains('DashboardTab(active: i == index'));
    final String navigation = File('lib/services/dashboard_navigation.dart').readAsStringSync();
    final Set<String> opened = RegExp(r'return (?:const )?(\w+Screen)\(\)').allMatches(navigation).map((m) => m[1]!).toSet();
    expect(opened, {
      'RealEstateOwnerDashboardScreen',
      'OwnerDashboardScreen',
      'MultiServiceDashboardScreen',
      'CabDashboardScreen',
      'ParcelDashboardScreen',
      'RentalDashboardScreen',
      'DashBoardScreen',
    }, reason: 'a new dashboard needs DashboardBack too');
  });
}
