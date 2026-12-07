import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:driver/controllers/cab_home_controller.dart';
import 'package:driver/models/cab_order_model.dart';
import 'package:driver/models/tax_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A Firestore that cannot reach the server: every transaction fails, as
/// offline. Plain writes still go to the local copy (the queue).
class _OfflineFirestore extends FakeFirebaseFirestore {
  _OfflineFirestore({this.failAfter = Duration.zero});

  /// How long a transaction takes to give up (a real one waits for its timeout).
  final Duration failAfter;

  @override
  Future<T> runTransaction<T>(TransactionHandler<T> transactionHandler, {Duration timeout = const Duration(seconds: 30), int maxAttempts = 5}) =>
      failAfter == Duration.zero
          ? Future<T>.error(FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'))
          : Future<T>.delayed(failAfter, () => throw FirebaseException(plugin: 'cloud_firestore', code: 'deadline-exceeded'));
}

/// The Driver app's money on a Cab ride: the wallet credit, the cash platform
/// fee, and the trip end when the server cannot be reached.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  TaxModel percent(String tax) => TaxModel(title: 'GST', tax: tax, type: 'percentage', enable: true);

  group('wallet at the end of a ride', () {
    late FakeFirebaseFirestore db;

    setUp(() async {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      TransactionGuard.reset();
      TransactionGuard.db = () => db;
      TransactionGuard.uid = () => 'd1';
      FireStoreUtils.pendingWrites = () async {};
      await db.collection('users').doc('o1').set({'id': 'o1', 'wallet_amount': 100});
    });

    // Fare 100, coupon 20, 10% tax, platform fee 2 with 18% tax, commission 10%.
    CabOrderModel ride(String method) => CabOrderModel(
          id: 'r1',
          subTotal: '100',
          discount: '20',
          taxSetting: [percent('10')],
          platformFee: '2',
          platformTax: [percent('18')],
          adminCommission: '10',
          adminCommissionType: 'Percentage',
          paymentMethod: method,
          driver: UserModel(id: 'd1', ownerId: 'o1'),
        );

    Future<List<Map<String, dynamic>>> rows() async => (await db.collection('wallet').get()).docs.map((d) => d.data()).toList();
    Future<num> balance() async => (await db.collection('users').doc('o1').get()).data()!['wallet_amount'] as num;

    test('cash: the commission and the platform fee with its taxes come off the wallet', () async {
      await CabHomeController().settleRide(ride('cod'));
      final List<Map<String, dynamic>> r = await rows();
      expect(r.map((e) => e['note']), unorderedEquals(['Admin commission deducted', 'Platform fee deducted']));
      final fee = r.firstWhere((e) => e['note'] == 'Platform fee deducted');
      expect(fee['amount'], closeTo(2.36, 1e-9));
      expect(fee['isTopUp'], isFalse);
      expect(await balance(), closeTo(100 - 8 - 2.36, 1e-9));
    });

    test('a cash ride completed twice takes the platform fee off once', () async {
      await CabHomeController().settleRide(ride('cod'));
      await CabHomeController().settleRide(ride('cod'));
      final List<Map<String, dynamic>> fees = (await rows()).where((e) => e['note'] == 'Platform fee deducted').toList();
      expect(fees, hasLength(1));
      expect(fees.single['id'], 'cab_platformFee_r1');
      // The commission too, and the ride is marked.
      expect((await rows()).where((e) => e['note'] == 'Admin commission deducted'), hasLength(1));
      expect(await balance(), closeTo(100 - 8 - 2.36, 1e-9));
      expect((await db.collection('rides').doc('r1').get()).data(), containsPair('driverCredited', true));
    });

    test('online: the fare less the coupon and its taxes is credited, never the platform fee', () async {
      await CabHomeController().settleRide(ride('stripe'));
      final List<Map<String, dynamic>> r = await rows();
      expect(r.map((e) => e['note']), unorderedEquals(['Booking amount credited', 'Admin commission deducted']));
      expect(r.firstWhere((e) => e['note'] == 'Booking amount credited')['amount'], closeTo(88, 1e-9));
      expect(await balance(), closeTo(100 + 88 - 8, 1e-9));
      expect((await db.collection('rides').doc('r1').get()).data(), containsPair('status', 'Order Completed'));
    });

    test('a ride an older version of the app credited, then stopped before completing, is not credited again', () async {
      await db.collection('wallet').doc('random').set({'id': 'random', 'order_id': 'r1', 'user_id': 'o1', 'isTopUp': true, 'note': 'Booking amount credited', 'amount': 88});
      await CabHomeController().settleRide(ride('stripe'));
      expect((await rows()).map((e) => e['id']), unorderedEquals(['random', 'cab_commission_r1']));
      expect(await balance(), closeTo(100 - 8, 1e-9));
    });

    test('a credit that gets no answer does not complete the ride', () async {
      final _OfflineFirestore offline = _OfflineFirestore();
      FireStoreUtils.fireStore = offline;
      TransactionGuard.db = () => offline;
      await offline.collection('rides').doc('r1').set({'id': 'r1', 'status': 'In Transit'});
      await expectLater(CabHomeController().settleRide(ride('stripe')), throwsA(isA<UnconfirmedException>()));
      expect((await offline.collection('rides').doc('r1').get()).data()!['status'], 'In Transit');
      expect(TransactionGuard.pendingOf('settle:rides:r1'), isNotNull);
    });
  });

  group('the end of a trip without the server', () {
    final DateTime start = DateTime.now().subtract(const Duration(minutes: 30));

    Map<String, dynamic> stored(String method) => {
          'id': 'r1',
          'subTotal': '1632.0',
          'discount': '0',
          'paymentMethod': method,
          'paymentStatus': false,
          'tripStartedAt': Timestamp.fromDate(start),
          'trafficPricing': {'perMinute': 20, 'estimatedMinutes': 18, 'actualMinutes': null, 'multiplier': 1.2, 'capPercent': 30, 'estimate': 1632, 'final': 1632, 'distancePart': 1000},
        };

    Future<CabHomeController> withRide(WidgetTester tester, FakeFirebaseFirestore db, String method) async {
      await tester.pumpWidget(GetMaterialApp(builder: EasyLoading.init(), home: const Scaffold()));
      FireStoreUtils.fireStore = db;
      TransactionGuard.reset();
      TransactionGuard.db = () => db;
      TransactionGuard.uid = () => 'd1';
      FireStoreUtils.pendingWrites = () async {};
      await tester.runAsync(() => db.collection('rides').doc('r1').set(stored(method)));
      final CabHomeController c = CabHomeController();
      c.currentOrder.value = CabOrderModel.fromJson(stored(method));
      return c;
    }

    // The loader and the toast run their timers out.
    Future<void> settle(WidgetTester tester) async {
      EasyLoading.dismiss();
      for (int i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 2));
      }
      Get.reset();
    }

    testWidgets('a ride paid online is never priced blind: nothing is written, the next slide tries again', (tester) async {
      // It gives up after the loader is on screen, as a real timeout does.
      final _OfflineFirestore db = _OfflineFirestore(failAfter: const Duration(seconds: 1));
      final CabHomeController c = await withRide(tester, db, 'stripe');
      // On the test's own clock, so the loader's fade-out and the toast's
      // entrance run with the frames, as on a phone.
      bool? recorded;
      unawaited(c.recordTripEnd().then((r) => recorded = r));
      for (int i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(recorded, isFalse);
      // Past the loader's fade-out, the message is still there to read.
      for (int i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('No internet connection. Please check your connection and try again.'), findsOneWidget, reason: 'the driver is told why');
      final Map<String, dynamic> after = (await tester.runAsync(() => db.collection('rides').doc('r1').get()))!.data()!;
      expect(after['subTotal'], '1632.0');
      expect(after['trafficPricing']['actualMinutes'], isNull);
      expect(c.currentOrder.value.subTotal, '1632.0');
      await settle(tester);
    });

    testWidgets('a cash ride shows the final fare from the driver\'s copy, and writes nothing until the cash is confirmed', (tester) async {
      final _OfflineFirestore db = _OfflineFirestore();
      final CabHomeController c = await withRide(tester, db, 'cod');
      expect((await tester.runAsync(c.recordTripEnd))!, isTrue);
      expect(c.rideTotal(c.currentOrder.value), 1920, reason: 'the dialog shows the final fare');
      Map<String, dynamic> after = (await tester.runAsync(() => db.collection('rides').doc('r1').get()))!.data()!;
      expect(after['subTotal'], '1632.0', reason: 'no blind write: the customer may pay online meanwhile');
      expect(after['trafficPricing']['actualMinutes'], isNull);
      // The driver confirms the cash: still offline, the fare collected is
      // written and the ride ends, its commission owed.
      c.currentOrder.value.driver = UserModel(id: 'd1', ownerId: 'o1');
      NetworkMonitor.probe = () async => false;
      addTearDown(() => NetworkMonitor.probe = () async => true);
      await tester.runAsync(c.completeRide);
      after = (await tester.runAsync(() => db.collection('rides').doc('r1').get()))!.data()!;
      expect(after['trafficPricing']['actualMinutes'], 30);
      expect(after['subTotal'], '1920.0');
      expect(after['status'], 'Order Completed');
      expect(after['creditPending'], isTrue);
      expect((await tester.runAsync(() => db.collection('wallet').get()))!.docs, isEmpty, reason: 'no money without the server');
      await settle(tester);
    });

    testWidgets('a prepaid ride is not completed offline: no price is written, only the end time', (tester) async {
      final _OfflineFirestore db = _OfflineFirestore();
      final CabHomeController c = await withRide(tester, db, 'stripe');
      c.currentOrder.value.paymentStatus = true;
      expect((await tester.runAsync(c.recordTripEnd))!, isFalse, reason: 'its credit needs the server: the next slide');
      final Map<String, dynamic> after = (await tester.runAsync(() => db.collection('rides').doc('r1').get()))!.data()!;
      expect(after['subTotal'], '1632.0');
      expect(after['trafficPricing']['actualMinutes'], isNull);
      expect(after['tripEndedAt'], isA<Timestamp>(), reason: 'the end time waits in the queue, no price');
      await settle(tester);
    });

    testWidgets('a ride whose end was slid offline is priced to that slide, even from a new screen', (tester) async {
      final FakeFirebaseFirestore db = FakeFirebaseFirestore();
      final CabHomeController c = await withRide(tester, db, 'stripe');
      // The first slide had no connection; its end time reached the ride.
      final DateTime firstSlide = start.add(const Duration(minutes: 30));
      await tester.runAsync(() => db.collection('rides').doc('r1').update({'tripEndedAt': Timestamp.fromDate(firstSlide)}));
      // Fifteen minutes later, on a fresh screen (the earlier one was left).
      c.currentOrder.value = CabOrderModel.fromJson({...stored('stripe'), 'tripEndedAt': Timestamp.fromDate(firstSlide)});
      expect((await tester.runAsync(c.recordTripEnd))!, isTrue);
      final Map<String, dynamic> after = (await tester.runAsync(() => db.collection('rides').doc('r1').get()))!.data()!;
      expect(after['trafficPricing']['actualMinutes'], 30);
      expect(after['subTotal'], '1920.0');
      await settle(tester);
    });

    testWidgets('completing a ride twice at once moves its money once', (tester) async {
      final FakeFirebaseFirestore db = FakeFirebaseFirestore();
      final CabHomeController c = await withRide(tester, db, 'stripe');
      await tester.runAsync(() async {
        await db.collection('users').doc('o1').set({'id': 'o1', 'wallet_amount': 0});
        await db.collection('rides').doc('r1').update({'paymentStatus': true});
      });
      c.currentOrder.value = CabOrderModel.fromJson({...stored('stripe'), 'paymentStatus': true, 'driver': {'id': 'd1', 'ownerId': 'o1'}});
      await tester.runAsync(() => Future.wait([c.completeRide(), c.completeRide()]));
      final rows = (await tester.runAsync(() => db.collection('wallet').get()))!.docs.map((d) => d.data()).toList();
      expect(rows.where((r) => r['note'] == 'Booking amount credited'), hasLength(1));
      await settle(tester);
    });

    testWidgets('a cash ride the customer paid online meanwhile: the screen takes the stored payment, not the cash dialog', (tester) async {
      final FakeFirebaseFirestore db = FakeFirebaseFirestore();
      final CabHomeController c = await withRide(tester, db, 'cod');
      await tester.runAsync(() => db.collection('rides').doc('r1').update({'paymentStatus': true, 'paymentMethod': 'stripe'}));
      expect((await tester.runAsync(c.recordTripEnd))!, isTrue);
      expect(c.currentOrder.value.paymentMethod, 'stripe');
      expect(c.currentOrder.value.paymentStatus, isTrue);
      expect(c.currentOrder.value.subTotal, '1632.0');
      await settle(tester);
    });

    testWidgets('online, with the server: the stored payment that just landed keeps its price', (tester) async {
      final FakeFirebaseFirestore db = FakeFirebaseFirestore();
      final CabHomeController c = await withRide(tester, db, 'stripe');
      // The customer's payment landed; the driver's copy has not seen it yet.
      await tester.runAsync(() => db.collection('rides').doc('r1').update({'paymentStatus': true}));
      expect((await tester.runAsync(c.recordTripEnd))!, isTrue);
      final Map<String, dynamic> after = (await tester.runAsync(() => db.collection('rides').doc('r1').get()))!.data()!;
      expect(after['subTotal'], '1632.0');
      expect(after['trafficPricing']['actualMinutes'], 30);
      expect(after['trafficPricing']['finalFollowsTrip'], isFalse);
      expect(c.currentOrder.value.subTotal, '1632.0');
      await settle(tester);
    });
  });
}
