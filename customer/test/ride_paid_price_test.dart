import 'dart:async';

import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/cab_booking_controller.dart';
import 'package:customer/controllers/intercity_home_controller.dart';
import 'package:customer/models/cab_order_model.dart';
import 'package:customer/models/coupon_model.dart';
import 'package:customer/models/tax_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/vehicle_type.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/ride_paid_price.dart';
import 'package:customer/utils/wallet_checkout.dart';
import 'package:customer/lang/app_en.dart';
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// A Firestore that cannot reach the server: every transaction fails, as
/// offline. Plain writes still go to the local copy (the queue).
class _OfflineFirestore extends FakeFirebaseFirestore {
  @override
  Future<T> runTransaction<T>(TransactionHandler<T> transactionHandler, {Duration timeout = const Duration(seconds: 30), int maxAttempts = 5}) =>
      Future<T>.error(FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'));
}

/// A Firestore whose first transaction loses to another write ('aborted'),
/// recording the attempts each call was allowed.
class _ContendedFirestore extends FakeFirebaseFirestore {
  final List<int> maxAttempts = [];

  @override
  Future<T> runTransaction<T>(TransactionHandler<T> transactionHandler, {Duration timeout = const Duration(seconds: 30), int maxAttempts = 5}) {
    this.maxAttempts.add(maxAttempts);
    if (this.maxAttempts.length == 1) return Future<T>.error(FirebaseException(plugin: 'cloud_firestore', code: 'aborted'));
    return super.runTransaction(transactionHandler, timeout: timeout, maxAttempts: maxAttempts);
  }
}

/// A Firestore whose transactions wait until a test opens [gate].
class _GatedFirestore extends FakeFirebaseFirestore {
  final Completer<void> gate = Completer<void>();

  @override
  Future<T> runTransaction<T>(TransactionHandler<T> transactionHandler, {Duration timeout = const Duration(seconds: 30), int maxAttempts = 5}) async {
    await gate.future;
    return super.runTransaction(transactionHandler, timeout: timeout, maxAttempts: maxAttempts);
  }
}

/// A Cab ride keeps the price it was paid at (client point 103): a gateway
/// opened on the estimate can complete after the driver recorded another final
/// fare, and the ride, its receipt and the driver's credit must hold what the
/// customer paid.
void main() {
  // Booked at 1632: distance part 1000 + 18 min x 20 + traffic, multiplier 1.2.
  Map<String, dynamic> booked() => {
        'perMinute': 20,
        'estimatedMinutes': 18,
        'actualMinutes': null,
        'multiplier': 1.2,
        'estimate': 1632,
        'distancePart': 1000,
        'trafficCharge': 632,
      };

  // The driver ended the trip at 30 min and recorded 1920.
  Map<String, dynamic> endedAt1920() => {...booked(), 'actualMinutes': 30, 'final': 1920.0, 'trafficCharge': 920.0, 'finalFollowsTrip': true};

  // Before the payments: a loader shown from runAsync holds EasyLoading's queue
  // for the rest of the file.
  group('Intercity review bill', () {
    setUp(() {
      Get.testMode = true;
      Constant.orderProductTaxList = [TaxModel(title: 'GST', tax: '10', type: 'percentage', enable: true)];
    });
    tearDown(() => Constant.orderProductTaxList = []);

    IntercityHomeController intercity() {
      final IntercityHomeController c = IntercityHomeController();
      c.distance.value = 10;
      c.selectedVehicleType.value = VehicleType(id: 'v1', delivery_charges_per_km: 10, minimum_delivery_charges: 50, minimum_delivery_charges_within_km: 2);
      return c;
    }

    test('a coupon is applied, and the tax is worked out once however often the bill is', () {
      final IntercityHomeController c = intercity();
      c.selectedCouponModel.value = CouponModel(id: 'c1', code: 'TEN', discountType: 'Fix Price', discount: '20');
      c.calculateTotalAmount();
      c.calculateTotalAmount();
      expect(c.subTotal.value, 100);
      expect(c.discount.value, 20);
      expect(c.orderTaxAmount.value, closeTo(8, 1e-9));
      expect(c.totalAmount.value, closeTo(88, 1e-9));
    });

    testWidgets('a coupon worth the whole fare is dropped, never a fare of 0 or less', (tester) async {
      await tester.pumpWidget(GetMaterialApp(translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), builder: EasyLoading.init(), home: const Scaffold()));
      final IntercityHomeController c = intercity();
      c.selectedCouponModel.value = CouponModel(id: 'c1', code: 'BIG', discountType: 'Fix Price', discount: '150');
      c.calculateTotalAmount();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('This offer not eligible for this booking'.tr), findsOneWidget);
      expect(c.discount.value, 0);
      expect(c.selectedCouponModel.value.id, isNull);
      expect(c.totalAmount.value, closeTo(110, 1e-9));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });
  });

  group('RidePaidPrice.fields', () {
    test('paid on the estimate after the driver recorded another fare: the price paid is the ride\'s', () {
      final f = RidePaidPrice.fields({'subTotal': '1920.0', 'trafficPricing': endedAt1920()}, 1632);
      expect(f['subTotal'], '1632.0');
      expect(f['trafficPricing.final'], 1632);
      expect(f['trafficPricing.trafficCharge'], 632);
      expect(f['trafficPricing.finalFollowsTrip'], isFalse);
      expect(f.containsKey('trafficPricing.actualMinutes'), isFalse, reason: 'the real minutes stay recorded');
    });

    test('paid at the end on the final fare, as asked: nothing changes', () {
      expect(RidePaidPrice.fields({'subTotal': '1920.0', 'trafficPricing': endedAt1920()}, 1920), isEmpty);
    });

    test('paid during the trip: the block says the price holds the estimated minutes', () {
      final f = RidePaidPrice.fields({'subTotal': '1632.0', 'trafficPricing': booked()}, 1632);
      expect(f.containsKey('subTotal'), isFalse);
      expect(f['trafficPricing.final'], 1632);
      expect(f['trafficPricing.trafficCharge'], 632);
      expect(f['trafficPricing.finalFollowsTrip'], isFalse);
    });

    test('a ride priced without the traffic only keeps its subtotal', () {
      expect(RidePaidPrice.fields({'subTotal': '500'}, 500), isEmpty);
      expect(RidePaidPrice.fields({'subTotal': '520'}, 500), {'subTotal': '500.0'});
    });

    test('a block without its distance part keeps its traffic charge as it is', () {
      final Map<String, dynamic> old = {...endedAt1920()}..remove('distancePart');
      final f = RidePaidPrice.fields({'subTotal': '1920', 'trafficPricing': old}, 1632);
      expect(f.containsKey('trafficPricing.trafficCharge'), isFalse);
      expect(f['trafficPricing.final'], 1632);
    });
  });

  group('paying a ride', () {
    late FakeFirebaseFirestore db;

    setUp(() async {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      await db.collection('rides').doc('r1').set({'id': 'r1', 'subTotal': '1920.0', 'paymentStatus': false, 'paymentMethod': 'cod', 'trafficPricing': endedAt1920()});
    });

    test('a gateway payment writes the paid state and the price paid, against the ride as stored', () async {
      // The app still holds the estimate: it never saw the driver's final fare.
      final CabOrderModel ride = CabOrderModel(id: 'r1', subTotal: '1632.0', paymentMethod: 'stripe', paymentStatus: true);
      await FireStoreUtils.payRide(ride, paidSubTotal: 1632);
      final Map<String, dynamic> stored = (await db.collection('rides').doc('r1').get()).data()!;
      expect(stored['paymentStatus'], isTrue);
      expect(stored['paymentMethod'], 'stripe');
      expect(stored['subTotal'], '1632.0');
      expect(stored['trafficPricing']['final'], 1632);
      expect(stored['trafficPricing']['trafficCharge'], 632);
      expect(stored['trafficPricing']['finalFollowsTrip'], isFalse);
      expect(stored['trafficPricing']['actualMinutes'], 30);
    });

    test('a wallet payment writes the price paid in the payment\'s own transaction', () async {
      await db.collection('users').doc('u1').set({'id': 'u1', 'wallet_amount': 5000});
      final CabOrderModel ride = CabOrderModel(id: 'r1', subTotal: '1632.0', paymentMethod: 'wallet', paymentStatus: true);
      // A debit of 0: the balance step reads the signed-in user's id, which
      // tests have no Firebase Auth for. The ride's writes are the same.
      final WalletPayOutcome outcome = await FireStoreUtils.payFromWallet(
        amount: 0,
        userId: 'u1',
        walletTransaction: WalletTransactionModel(id: 'w1', amount: 1632, userId: 'u1', isTopup: false, orderId: 'r1', paymentStatus: 'success'),
        orderWrites: [FireStoreUtils.ridePaymentWrite(ride, paidSubTotal: 1632)],
      );
      expect(outcome, WalletPayOutcome.paid);
      final Map<String, dynamic> stored = (await db.collection('rides').doc('r1').get()).data()!;
      expect(stored['paymentStatus'], isTrue);
      expect(stored['subTotal'], '1632.0');
      expect(stored['trafficPricing']['final'], 1632);
      expect(stored['trafficPricing']['finalFollowsTrip'], isFalse);
    });
  });

  group('paying a ride without the server', () {
    test('the fallback always writes the price paid, whatever the ride as last read says', () async {
      final _OfflineFirestore db = _OfflineFirestore();
      FireStoreUtils.fireStore = db;
      // On the server the driver recorded 1920; this copy never saw it.
      await db.collection('rides').doc('r1').set({'id': 'r1', 'subTotal': '1920.0', 'paymentStatus': false, 'trafficPricing': endedAt1920()});
      final CabOrderModel ride = (CabOrderModel(id: 'r1', subTotal: '1632.0', paymentMethod: 'stripe', paymentStatus: true)..trafficPricing = booked());
      await FireStoreUtils.payRide(ride, paidSubTotal: 1632);
      final Map<String, dynamic> stored = (await db.collection('rides').doc('r1').get()).data()!;
      expect(stored['paymentStatus'], isTrue);
      expect(stored['subTotal'], '1632.0');
      expect(stored['trafficPricing']['final'], 1632);
      expect(stored['trafficPricing']['finalFollowsTrip'], isFalse);
    });
  });

  group('a payment that loses to another write', () {
    test('is tried again with a fresh read, one attempt per transaction', () async {
      final _ContendedFirestore db = _ContendedFirestore();
      FireStoreUtils.fireStore = db;
      await db.collection('rides').doc('r1').set({'id': 'r1', 'subTotal': '1920.0', 'paymentStatus': false, 'trafficPricing': endedAt1920()});
      await FireStoreUtils.payRide(CabOrderModel(id: 'r1', subTotal: '1632.0', paymentMethod: 'stripe', paymentStatus: true), paidSubTotal: 1632);
      expect(db.maxAttempts, [1, 1], reason: 'never an earlier attempt committed late');
      final Map<String, dynamic> stored = (await db.collection('rides').doc('r1').get()).data()!;
      expect(stored['paymentStatus'], isTrue);
      expect(stored['subTotal'], '1632.0');
    });
  });

  group('Pay Now keeps what it charged', () {
    testWidgets('Pay Now is held back while the payment is recorded, so a second tap cannot charge again', (tester) async {
      await tester.pumpWidget(GetMaterialApp(translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), builder: EasyLoading.init(), home: const Scaffold()));
      final _GatedFirestore db = _GatedFirestore();
      FireStoreUtils.fireStore = db;
      await tester.runAsync(() => db.collection('rides').doc('r1').set({'id': 'r1', 'subTotal': '1632.0', 'paymentStatus': false, 'paymentMethod': 'stripe'}));
      final CabBookingController c = CabBookingController();
      c.userModel.value = UserModel(id: 'u1');
      c.currentOrder.value = CabOrderModel(id: 'r1', subTotal: '1632.0', paymentMethod: 'stripe', paymentStatus: false);
      c.subTotal.value = 1632;
      c.totalAmount.value = 1632;
      c.selectedPaymentMethod.value = 'stripe';
      c.startPayment();
      late Future<void> paying;
      await tester.runAsync(() async {
        // The gateway succeeded; the ride's transaction is still on its way.
        paying = c.completeOrder().catchError((Object _) {});
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      expect(c.paying.value, isTrue);
      db.gate.complete();
      await tester.runAsync(() => paying);
      expect(c.paying.value, isFalse);
      EasyLoading.dismiss();
      for (int i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 2));
      }
      // The payment closed its page: the next test starts with a new app.
      await tester.pumpWidget(const SizedBox());
      Get.reset();
    });

    testWidgets('a gateway that completes after the ride\'s snapshot reset the method and the price pays with what it charged', (tester) async {
      await tester.pumpWidget(GetMaterialApp(translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), builder: EasyLoading.init(), home: const Scaffold()));
      final FakeFirebaseFirestore db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      await tester.runAsync(() async {
        await db.collection('rides').doc('r1').set({'id': 'r1', 'subTotal': '1920.0', 'paymentStatus': false, 'paymentMethod': 'cod', 'trafficPricing': endedAt1920()});
        await db.collection('users').doc('u1').set({'id': 'u1', 'wallet_amount': 0});
      });
      final CabBookingController c = CabBookingController();
      c.userModel.value = UserModel(id: 'u1');
      c.currentOrder.value = (CabOrderModel(id: 'r1', subTotal: '1632.0', paymentMethod: 'cod', paymentStatus: false)..trafficPricing = booked());
      c.subTotal.value = 1632;
      c.totalAmount.value = 1632;
      // The customer changed to Stripe on the screen and tapped Pay Now.
      c.selectedPaymentMethod.value = 'stripe';
      c.startPayment();
      // While the Stripe sheet is open the driver ends the trip: the ride's
      // snapshot brings 1920 and its stored method back.
      c.currentOrder.value = (CabOrderModel(id: 'r1', subTotal: '1920.0', paymentMethod: 'cod', paymentStatus: false)..trafficPricing = endedAt1920());
      c.selectedPaymentMethod.value = 'cod';
      c.subTotal.value = 1920;
      c.totalAmount.value = 1920;
      await tester.runAsync(() => c.completeOrder());
      final Map<String, dynamic> stored = (await tester.runAsync(() => db.collection('rides').doc('r1').get()))!.data()!;
      expect(stored['paymentMethod'], 'stripe');
      expect(stored['paymentStatus'], isTrue);
      expect(stored['subTotal'], '1632.0');
      expect(stored['trafficPricing']['final'], 1632);
      expect(c.paying.value, isFalse, reason: 'the payment is recorded: Pay Now is no longer held back');
      EasyLoading.dismiss();
      for (int i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 2));
      }
      // The payment closed its page: the next test starts with a new app.
      await tester.pumpWidget(const SizedBox());
      Get.reset();
    });
  });
}
