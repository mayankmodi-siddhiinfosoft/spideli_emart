import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/lang/app_en.dart';
import 'package:customer/models/carpool_model.dart';
import 'package:customer/screen_ui/carpool/driver_ride_screen.dart';
import 'package:customer/service/carpool_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// The driver's page of a ride (APP-SPEC-CARPOOL-PEOPLE-2 section 3.4):
/// cancelling it with a reason. Found on the emulator, 10 Dec 2026: the
/// reason's controller was disposed while the dialog was still closing, and
/// the page turned into Flutter's red error screen.
void main() {
  late FakeFirebaseFirestore db;
  final DateTime now = DateTime(2026, 12, 10, 9, 0);

  Map<String, dynamic> rideDoc() => {
    'id': 'cpr_1',
    'driverId': 'driver_1',
    'sectionId': 'sec_cp',
    'regionId': 'cm',
    'currency': 'XAF',
    'from': {'name': 'Douala', 'latitude': 4.0511, 'longitude': 9.7679},
    'stopOvers': [],
    'to': {'name': 'Buéa', 'latitude': 4.1527, 'longitude': 9.241},
    'legs': [
      {'price': 2000},
    ],
    'pricePerSeat': 2000,
    'departureAt': Timestamp.fromDate(now.add(const Duration(days: 2))),
    'seats': 3,
    'bookedSeats': 0,
    'car': {'brand': 'Toyota', 'model': 'Corolla', 'color': 'Grey', 'plate': 'LT 245 AB'},
    'notes': '',
    'status': CpRideStatus.published,
  };

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    CarpoolService.uidSource = () => 'driver_1';
    CarpoolService.now = () => now;
    CarpoolService.regionsSource = () => const ['cm'];
    CarpoolService.clearCaches();
    NetworkMonitor.probe = () async => true;
    TransactionGuard.reset();
    EasyLoading.instance.animationDuration = Duration.zero;
    await db.collection('carpool_rides').doc('cpr_1').set(rideDoc());
  });

  Future<void> frames(WidgetTester tester, [int n = 10]) async {
    for (int i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('cancelling a ride with a reason closes the dialog cleanly', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(Get.reset);
    await tester.pumpWidget(
      GetMaterialApp(
        theme: DsTheme.light(),
        translationsKeys: const {'en_US': enUS},
        locale: const Locale('en', 'US'),
        builder: EasyLoading.init(),
        home: const CarpoolDriverRideScreen(rideId: 'cpr_1'),
      ),
    );
    await frames(tester);

    final Finder cancel = find.byKey(const Key('cp_cancel_ride'));
    await tester.scrollUntilVisible(cancel, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(cancel);
    await frames(tester, 5);
    expect(find.byType(DsDialog), findsOneWidget);

    // No reason: the dialog stays and nothing is written.
    await tester.tap(find.descendant(of: find.byType(DsDialog), matching: find.text('Cancel the ride')));
    await frames(tester, 3);
    expect(find.byType(DsDialog), findsOneWidget);
    expect((await db.collection('carpool_rides').doc('cpr_1').get()).data()!['status'], CpRideStatus.published);
    await tester.pump(const Duration(seconds: 3));

    // The field has the focus, as when the driver types on the phone.
    await tester.enterText(find.descendant(of: find.byKey(const Key('cp_cancel_reason')), matching: find.byType(EditableText)), 'Car broke down');
    await tester.pump();
    await tester.tap(find.descendant(of: find.byType(DsDialog), matching: find.text('Cancel the ride')));
    await frames(tester, 6);
    expect(tester.takeException(), isNull);
    expect(find.byType(DsDialog), findsNothing);

    final Map<String, dynamic> ride = (await db.collection('carpool_rides').doc('cpr_1').get()).data()!;
    expect(ride['status'], CpRideStatus.cancelled);
    expect(ride['cancelReason'], 'Car broke down');
    expect(ride['cancelledBy'], 'driver');
    // The last toast runs out.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2500)));
    await frames(tester, 5);
    expect(tester.takeException(), isNull);
  });
}
