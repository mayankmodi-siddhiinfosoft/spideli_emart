import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:spideliprovider/lang/app_ar.dart';
import 'package:spideliprovider/lang/app_fr.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/utils/maintenance_mode.dart';
import 'package:spideliprovider/utils/transaction_guard.dart';
import 'package:spideliprovider/ui/maintenance_mode_screen/maintenance_mode_screen.dart';

/// Spec F28: while the admin closed the app, a full screen covers it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const String field = 'isMaintenanceModeForProvider';
  late FakeFirebaseFirestore db;
  late DocumentReference<Map<String, dynamic>> setting;
  int restarts = 0;
  bool offline = false;

  setUp(() {
    MaintenanceMode.reset();
    db = FakeFirebaseFirestore();
    setting = db.doc('settings/maintenance_settings');
    restarts = 0;
    offline = false;
    MaintenanceMode.init(field: field, document: () => offline ? (throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable')) : setting, restart: () => restarts++);
  });
  tearDown(MaintenanceMode.reset);

  Widget app({String? lang, Widget home = const Scaffold(body: Text('the app'))}) => GetMaterialApp(
        translationsKeys: {'fr': frFR, 'ar': lnAr},
        locale: Locale(lang ?? 'en'),
        theme: DsTheme.build(false),
        builder: (context, child) => Directionality(
          textDirection: lang == 'ar' ? TextDirection.rtl : TextDirection.ltr,
          child: MaintenanceGate(screen: const MaintenanceModeScreen(), child: child!),
        ),
        home: home,
      );

  Future<void> turn(bool value) => setting.set({field: value});
  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  test('only a real true is maintenance', () {
    expect(MaintenanceMode.isOn({field: true}), isTrue);
    for (final data in <Map<String, dynamic>?>[null, {}, {field: false}, {field: 'true'}, {field: 1}, {'other': true}]) {
      expect(MaintenanceMode.isOn(data), isFalse, reason: '$data');
    }
  });

  test('the first screen: passes when off, or missing; throws without a connection', () async {
    await MaintenanceMode.passed();
    await turn(false);
    await MaintenanceMode.passed();
    offline = true;
    await expectLater(MaintenanceMode.passed(), throwsA(isA<FirebaseException>()));
    await MaintenanceMode.passed(offlineOk: true);
    expect(MaintenanceMode.on.value, isFalse);
  });

  test('the first screen waits until maintenance is over, and goes on by itself', () async {
    await turn(true);
    bool passed = false;
    unawaited(MaintenanceMode.passed().then((_) => passed = true));
    await pumpEventQueue();
    expect(MaintenanceMode.on.value, isTrue);
    expect(passed, isFalse);
    expect(await MaintenanceMode.check(), isTrue);
    expect(passed, isFalse);
    await turn(false);
    expect(await MaintenanceMode.check(), isFalse);
    await pumpEventQueue();
    expect(passed, isTrue);
    expect(MaintenanceMode.on.value, isFalse);
    expect(restarts, 0);
  });

  testWidgets('it covers the open app, Try again reads the setting, and the app starts again after', (tester) async {
    await turn(false);
    await tester.pumpWidget(app());
    await MaintenanceMode.passed();
    await settle(tester);
    expect(find.text('We are improving Spideli'), findsNothing);

    await turn(true);
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('We are improving Spideli'), findsOneWidget);
    expect(find.text('The app is under maintenance. Please come back in a little while.'), findsOneWidget);
    // Nothing under it can be touched.
    await tester.tap(find.text('the app'), warnIfMissed: false);

    await tester.tap(find.text('Try again'));
    await settle(tester);
    expect(find.text('We are improving Spideli'), findsOneWidget);
    expect(restarts, 0);

    await turn(false);
    await settle(tester);
    expect(find.text('We are improving Spideli'), findsNothing);
    expect(restarts, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Try again without a connection says so', (tester) async {
    await turn(true);
    await tester.pumpWidget(app());
    await settle(tester);
    offline = true;
    await tester.tap(find.text('Try again'));
    await settle(tester);
    expect(find.text('No internet connection. Please check your connection and try again.'), findsOneWidget);
    expect(find.text('We are improving Spideli'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a payment page is finished first', (tester) async {
    await turn(false);
    await tester.pumpWidget(app());
    await MaintenanceMode.passed();
    MaintenanceMode.hold();
    await turn(true);
    await settle(tester);
    expect(MaintenanceMode.on.value, isFalse);
    MaintenanceMode.release();
    await tester.pump(const Duration(seconds: 2));
    expect(MaintenanceMode.on.value, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('so is a payment sheet of a plugin, as long as one may stay open', (tester) async {
    DateTime now = DateTime(2026, 12, 2, 10);
    TransactionGuard.now = () => now;
    addTearDown(() => TransactionGuard.now = DateTime.now);
    await turn(false);
    await tester.pumpWidget(app());
    await MaintenanceMode.passed();
    MaintenanceMode.holdBriefly();
    await turn(true);
    await settle(tester);
    expect(MaintenanceMode.on.value, isFalse);
    now = now.add(const Duration(minutes: 11));
    await tester.pump(const Duration(seconds: 2));
    expect(MaintenanceMode.on.value, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the back button closes the app, not a page under the screen', (tester) async {
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call.method);
      return null;
    });
    await turn(true);
    MaintenanceMode.init(field: field, document: () => setting, restart: () => restarts++);
    await tester.pumpWidget(app());
    await settle(tester);
    await tester.binding.handlePopRoute();
    expect(calls, contains('SystemNavigator.pop'));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('French, Arabic, a small phone, a tablet: it fits', (tester) async {
    await turn(true);
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    for (final (String lang, Size size) in const [('fr', Size(320, 480)), ('ar', Size(320, 480)), ('ar', Size(360, 800)), ('fr', Size(1024, 768))]) {
      tester.view.physicalSize = size;
      await tester.pumpWidget(app(lang: lang));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: '$lang $size');
      expect(find.text((lang == 'fr' ? frFR : lnAr)['We are improving Spideli']!), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      MaintenanceMode.on.value = false;
    }
  });

  testWidgets('an app that cannot open offline says so, never an empty screen', (tester) async {
    int tries = 0;
    await tester.pumpWidget(GetMaterialApp(locale: const Locale('en'), home: StartOffline(onRetry: () => tries++)));
    await settle(tester);
    expect(find.text('You are offline.'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    expect(tries, 1);
    // While one runs, and for another reason than the connection.
    await tester.pumpWidget(GetMaterialApp(locale: const Locale('en'), home: StartOffline(onRetry: null, error: StateError('x'))));
    await tester.pump();
    expect(find.text('You are offline.'), findsNothing);
    expect(find.text('Something went wrong. Please try again.'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).enabled, isFalse);
  });

  test('the pictures are in the app', () {
    for (final name in ['maintenance.png', 'app_logo.png']) {
      expect(File('assets/images/$name').existsSync(), isTrue, reason: name);
    }
  });
}
