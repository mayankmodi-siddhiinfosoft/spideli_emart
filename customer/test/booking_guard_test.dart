import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/cab_ride_options.dart';
import 'package:customer/models/cab_order_model.dart';
import 'package:customer/models/onprovider_order_model.dart';
import 'package:customer/models/parcel_order_model.dart';
import 'package:customer/models/rental_order_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/parcel_cancellation.dart';
import 'package:customer/service/parcel_shipping_service.dart';
import 'package:customer/service/task_job_service.dart';
import 'package:customer/utils/booking_attempt.dart';
import 'package:customer/utils/booking_payment.dart';
import 'package:customer/utils/cancel_once.dart';
import 'package:customer/utils/gateway_request.dart';
import 'package:customer/utils/rental_proposal_service.dart';
import 'package:customer/utils/task_job_rules.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:customer/utils/wallet_checkout.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Loses the answer of a transaction: committed ([lost] 'after') or not.
class _LossyFirestore extends FakeFirebaseFirestore {
  String? lost;
  int sent = 0;

  @override
  Future<T> runTransaction<T>(TransactionHandler<T> transactionHandler, {Duration timeout = const Duration(seconds: 30), int maxAttempts = 5}) async {
    sent++;
    if (lost == 'before') throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
    final T result = await super.runTransaction<T>(transactionHandler, timeout: timeout, maxAttempts: maxAttempts);
    if (lost == 'after') throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
    return result;
  }
}

/// Spec F27 in the booking flows: rides, rentals, parcels and On Demand.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _LossyFirestore db;
  late DateTime now;
  bool online = true;

  setUpAll(FakeFirebaseFirestore.new);
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = _LossyFirestore();
    FireStoreUtils.fireStore = db;
    TransactionGuard.reset();
    TransactionGuard.db = () => db;
    TransactionGuard.uid = () => 'u1';
    now = DateTime(2026, 12, 2);
    TransactionGuard.now = () => now;
    online = true;
    NetworkMonitor.probe = () async => online;
    await db.doc('users/u1').set({'id': 'u1', 'wallet_amount': 100});
  });

  Future<Map<String, dynamic>> doc(String path) async => (await db.doc(path).get()).data()!;
  Future<num> balance() async => (await doc('users/u1'))['wallet_amount'] as num;

  WalletTransactionModel row(String id, {double amount = 40}) => WalletTransactionModel(id: id, amount: amount, userId: 'u1', isTopup: false, orderId: 'r1', paymentStatus: 'success');

  group('a ride paid from the wallet', () {
    final CabOrderModel ride = CabOrderModel(id: 'r1', paymentMethod: 'wallet', paymentStatus: true);
    Future<WalletPayOutcome> pay(PaidOnce once) => FireStoreUtils.payFromWallet(
          amount: 40,
          userId: 'u1',
          walletTransaction: row(AttemptIds.of(BookingPayment.rideScope('r1'), () => 'w${db.sent}')),
          orderWrites: [once.refuse(FireStoreUtils.ridePaymentWrite(ride, paidSubTotal: 40))],
          scope: BookingPayment.rideScope('r1'),
        );

    setUp(() => db.doc('rides/r1').set({'id': 'r1', 'subTotal': '40.0', 'paymentStatus': false}));

    test('is debited once, however often it is sent', () async {
      db.lost = 'before';
      expect(await pay(PaidOnce()), WalletPayOutcome.unconfirmed);
      db.lost = null;
      now = now.add(const Duration(minutes: 2));
      expect(await pay(PaidOnce()), WalletPayOutcome.paid);
      expect(await balance(), 60);
      expect((await doc('rides/r1'))['paymentStatus'], isTrue);
    });

    test('already paid: no money moves, and it is told apart from a failure', () async {
      await db.doc('rides/r1').update({'paymentStatus': true});
      final PaidOnce once = PaidOnce();
      await pay(once);
      expect(once.alreadyPaid, isTrue);
      expect(await balance(), 100);
      expect((await db.collection('wallet').get()).docs, isEmpty);
    });

    test('a write that creates is kept as it is', () {
      final write = WalletOrderWrite.create(db.doc('rides/r2'), {'id': 'r2'});
      expect(PaidOnce().refuse(write).create, isTrue);
    });
  });

  group('a payment a gateway took', () {
    final CabOrderModel ride = CabOrderModel(id: 'r1', subTotal: '40.0', paymentMethod: 'stripe', paymentStatus: true);

    setUp(() => db.doc('rides/r1').set({'id': 'r1', 'subTotal': '50.0', 'paymentStatus': false}));

    test('is saved on the booking as stored', () async {
      await BookingPayment.recordRide(ride, paidSubTotal: 40);
      expect((await doc('rides/r1'))['paymentStatus'], isTrue);
      expect((await doc('rides/r1'))['subTotal'], '40.0');
      expect(TransactionGuard.pending, isEmpty);
    });

    test('not saved: never asked again, saved later, what follows runs once', () async {
      int followed = 0;
      db.lost = 'before';
      await expectLater(BookingPayment.recordRide(ride, paidSubTotal: 40, onLate: () => followed++), throwsA(isA<UnconfirmedException>().having((e) => e.paid, 'paid', isTrue)));
      expect(BookingPayment.isSaving(BookingPayment.rideScope('r1')), isTrue);
      await expectLater(BookingPayment.requireUnpaid(BookingPayment.rideScope('r1')), throwsA(isA<UnconfirmedException>().having((e) => e.paid, 'paid', isTrue)));
      db.lost = null;
      await TransactionGuard.settlePending();
      expect((await doc('rides/r1'))['paymentMethod'], 'stripe');
      expect((await doc('rides/r1'))['subTotal'], '40.0');
      expect(BookingPayment.isSaving(BookingPayment.rideScope('r1')), isFalse);
      expect(followed, 1);
      expect(TransactionGuard.settled.keys.where((k) => k.startsWith('ride:r1')), isEmpty, reason: 'nothing is left registered');
    });

    test('refused by the server: still never asked to pay again', () async {
      await expectLater(
        BookingPayment.record(
          scope: 'ride:r1:pay',
          id: 'r1',
          check: BookingPayment.paid('rides', 'r1'),
          writes: const [GuardWrite.update('rides/r1', {'paymentStatus': true})],
          send: () async => throw FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'),
        ),
        throwsA(isA<UnconfirmedException>().having((e) => e.paid, 'paid', isTrue)),
      );
      expect(BookingPayment.isSaving('ride:r1:pay'), isTrue);
    });

    test('a rental', () async {
      await db.doc('rental_orders/r1').set({'id': 'r1', 'paymentStatus': false});
      await BookingPayment.recordRental(RentalOrderModel(id: 'r1', paymentMethod: 'stripe', paymentStatus: true));
      expect((await doc('rental_orders/r1'))['paymentStatus'], isTrue);
    });

    test('the tasks of a job, saved later and counted once', () async {
      await db.doc('provider_orders/b1').set({'id': 'b1', TaskJob.tasksPaid: 10.0});
      await db.doc('provider_orders/b1/tasks/a').set(const BookingTask(id: 'a', title: 'Walls', price: 100, status: BookingTask.done).toJson());
      final Timestamp at = Timestamp.fromDate(now);
      final writes = TaskJobService.paymentWrites(bookingId: 'b1', taskIds: ['a'], method: 'stripe', at: at);
      db.lost = 'before';
      await expectLater(
        BookingPayment.record(
          scope: 'ondemand:b1:tasks:a',
          id: 'x',
          check: TaskJobService.paidCheck(bookingId: 'b1', taskIds: ['a'], at: at),
          writes: TaskJobService.guardWrites(bookingId: 'b1', taskIds: ['a'], method: 'stripe', amount: 100, at: at),
          send: () => FireStoreUtils.commitOrderWrites(writes),
        ),
        throwsA(isA<UnconfirmedException>()),
      );
      db.lost = null;
      await TransactionGuard.settlePending();
      await TransactionGuard.settlePending();
      expect((await doc('provider_orders/b1/tasks/a'))['paid'], isTrue);
      expect((await doc('provider_orders/b1'))[TaskJob.tasksPaid], 110);
    });

    test('a task already paid is told as done', () async {
      await db.doc('provider_orders/b1').set({'id': 'b1', TaskJob.tasksPaid: 100.0});
      await db.doc('provider_orders/b1/tasks/a').set({'paid': true, 'price': 100});
      await expectLater(FireStoreUtils.commitOrderWrites(TaskJobService.paymentWrites(bookingId: 'b1', taskIds: ['a'], method: 'wallet', refuseIfPaid: true)), throwsA(isA<AlreadyDoneException>()));
    });

    test('a booking can be kept on the device', () {
      final service = OnProviderOrderModel(id: 'b1', status: 'Order Placed', author: UserModel(id: 'u1', createdAt: Timestamp.now()));
      expect(() => GuardWrite.encode(service.toJson()), returnsNormally);
      final parcel = ParcelOrderModel(id: 'p1', author: UserModel(id: 'u1'), subTotal: '10');
      expect(() => GuardWrite.encode(parcel.toJson()), returnsNormally);
    });

    test('PayPal is followed once its page is closed', () async {
      bool done = false;
      final after = GatewayRequest.afterPage(() async => done = true);
      expect(done, isFalse);
      await after;
      expect(done, isTrue);
      expect(GatewayRequest.payPalUnanswered({'message': 'declined'}), isFalse);
      expect(GatewayRequest.payPalUnanswered({'message': StateError('no answer')}), isTrue);
    });
  });

  group('a parcel a gateway was paid for', () {
    ParcelOrderModel order() => ParcelOrderModel(id: 'p1', subTotal: '10', status: Constant.orderPlaced, paymentMethod: 'stripe');
    ParcelTrackingEvent event(String status) => ParcelTrackingEvent(status: status, at: Timestamp.fromDate(now), by: 'u1', role: 'customer');

    test('a new one, worked out before the payment and saved later', () async {
      final ParcelOrderModel o = order();
      final what = ParcelShippingService.toSave(o, [event(ParcelShipping.created), event(ParcelShipping.paid)], isNew: true);
      // The screen goes back to what it was: what was worked out stays.
      o.status = null;
      db.lost = 'before';
      await expectLater(ParcelShippingService.saveGatewayPaid(what, isNew: true), throwsA(isA<UnconfirmedException>()));
      expect(BookingPayment.isSaving(ParcelShippingService.payScope('p1')), isTrue);
      db.lost = null;
      await TransactionGuard.settlePending();
      expect((await doc('parcel_orders/p1'))['status'], Constant.orderPlaced);
      expect((await doc('parcel_orders/p1'))['trackingEvents'], hasLength(2));
    });

    test('a quote is paid once it left "Quote Requested"', () async {
      await db.doc('parcel_orders/p1').set({'id': 'p1', 'status': ParcelShipping.quoteRequestedStatus});
      final what = ParcelShippingService.toSave(order(), [event(ParcelShipping.paid)], isNew: false);
      await ParcelShippingService.saveGatewayPaid(what, isNew: false);
      expect((await doc('parcel_orders/p1'))['parcelStatus'], ParcelShipping.paid);
      // A second send changes nothing the dispatch did since.
      await db.doc('parcel_orders/p1').update({'status': Constant.driverPending});
      await BookingPayment.commitOnce(what.check, what.writes);
      expect((await doc('parcel_orders/p1'))['status'], Constant.driverPending);
    });
  });

  group('opening a gateway', () {
    /// Runs [steps] under an app (the loader needs one), on the real clock.
    Future<void> inApp(WidgetTester tester, Future<void> Function() steps) async {
      await tester.pumpWidget(GetMaterialApp(builder: EasyLoading.init(), home: const Scaffold()));
      await tester.runAsync(steps);
      EasyLoading.dismiss();
      for (int i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 2));
      }
      Get.reset();
    }

    Future<bool> opens() async {
      bool opened = false;
      await BookingPayment.openGateway('ride:r1:pay', () async => opened = true);
      return opened;
    }

    /// A wallet payment of the ride whose answer never came.
    Future<void> unanswered() async {
      AttemptIds.of('ride:r1:pay', () => 'w1');
      db.lost = 'before';
      await TransactionGuard.run<void>(() => db.runTransaction<void>((t) async {}), scope: 'ride:r1:pay', id: 'w1', label: 'Ride', checks: [const GuardCheck('wallet/w1')]).catchError((Object _) {});
      db.lost = null;
    }

    testWidgets('offline: not opened', (tester) async {
      online = false;
      await inApp(tester, () async => expect(await opens(), isFalse));
    });

    testWidgets('not while an earlier payment may have gone through', (tester) async {
      await inApp(tester, () async {
        await unanswered();
        expect(await opens(), isFalse);
      });
    });

    testWidgets('again once it is certain it did not', (tester) async {
      await inApp(tester, () async {
        await unanswered();
        now = now.add(const Duration(minutes: 2));
        expect(await opens(), isTrue);
      });
    });

    testWidgets('an error ends the loader, and it can be opened again', (tester) async {
      await inApp(tester, () async {
        await BookingPayment.openGateway('ride:r1:pay', () async => throw StateError('no link'));
        expect(await opens(), isTrue);
      });
    });

    test('an earlier payment that turns out done is not paid again', () async {
      await unanswered();
      await db.doc('wallet/w1').set({'id': 'w1'});
      await expectLater(BookingPayment.requireUnpaid('ride:r1:pay'), throwsA(isA<EarlierDone>()));
    });
  });

  group('a new booking', () {
    const String scope = 'ride:new:ride';
    int made = 0;
    String create() => 'ride${++made}';

    Future<void> book(String what, {void Function()? onLate}) async {
      final String id = await BookingAttempt.begin(scope, what, create);
      final ref = db.doc('rides/$id');
      await FireStoreUtils.saveOnline([WalletOrderWrite.create(ref, {'id': id, 'what': what, 'status': Constant.orderPlaced})], scope: scope, id: id, label: 'Ride', onLate: onLate);
    }

    setUp(() => made = 0);

    test('the same one keeps its id until its result is known', () async {
      db.lost = 'before';
      await expectLater(book('A'), throwsA(isA<UnconfirmedException>()));
      db.lost = null;
      now = now.add(const Duration(minutes: 2));
      await book('A');
      expect((await db.collection('rides').get()).docs.map((d) => d.id), ['ride1']);
    });

    test('another one is not sent while the first may still arrive', () async {
      db.lost = 'before';
      await expectLater(book('A'), throwsA(isA<UnconfirmedException>()));
      db.lost = null;
      await expectLater(book('B'), throwsA(isA<UnconfirmedException>()));
      expect((await db.collection('rides').get()).docs, isEmpty);
    });

    test('another one is never taken for the first, which is followed with its own booking', () async {
      db.lost = 'before';
      final List<String> followed = [];
      await expectLater(book('A', onLate: () => followed.add('A')), throwsA(isA<UnconfirmedException>()));
      db.lost = null;
      // A landed after all.
      await db.doc('rides/ride1').set({'id': 'ride1', 'what': 'A', 'status': Constant.driverPending});
      await expectLater(book('B', onLate: () => followed.add('B')), throwsA(isA<EarlierDone>()));
      expect(followed, ['A']);
      expect((await doc('rides/ride1'))['what'], 'A');
      // B can be booked now, under its own id.
      await book('B');
      expect((await doc('rides/ride2'))['what'], 'B');
    });

    test('another one has its own id once the first is known not to be there', () async {
      db.lost = 'before';
      await expectLater(book('A'), throwsA(isA<UnconfirmedException>()));
      db.lost = null;
      now = now.add(const Duration(minutes: 2));
      await book('B');
      expect((await db.collection('rides').get()).docs.map((d) => d.id), ['ride2']);
    });

    test('a second send does not put its first status back', () async {
      await db.doc('rides/r9').set({'id': 'r9', 'status': Constant.driverPending});
      await FireStoreUtils.saveOnline([WalletOrderWrite.create(db.doc('rides/r9'), {'id': 'r9', 'status': Constant.orderPlaced})], scope: 'x', id: 'r9', label: 'Ride');
      expect((await doc('rides/r9'))['status'], Constant.driverPending);
    });

    test('a ride only confirmed at the next start is put in progress', () async {
      BookingAttempt.register();
      db.lost = 'before';
      await expectLater(book('A'), throwsA(isA<UnconfirmedException>()));
      db.lost = null;
      await db.doc('rides/ride1').set({'id': 'ride1', 'status': Constant.orderPlaced});
      await TransactionGuard.settlePending();
      expect((await doc('users/u1'))['inProgressOrderID'], ['ride1']);
    });

    test('what tells one service booking from another', () {
      OnProviderOrderModel order({double quantity = 1, DateTime? at}) => OnProviderOrderModel(quantity: quantity, scheduleDateTime: Timestamp.fromDate(at ?? now));
      expect(BookingAttempt.signService(order()), BookingAttempt.signService(order()));
      expect(BookingAttempt.signService(order(quantity: 2)), isNot(BookingAttempt.signService(order())));
      expect(BookingAttempt.signService(order(at: now.add(const Duration(hours: 1)))), isNot(BookingAttempt.signService(order())));
      expect(BookingAttempt.signService(order(), method: 'cod'), isNot(BookingAttempt.signService(order(), method: 'wallet')));
    });
  });

  group('cancelling', () {
    Map<String, dynamic> reason() => {'cancelReason': 'late', 'cancelledBy': 'customer'};
    WalletTransactionModel refund(Map<String, dynamic> stored) => row(CancelOnce.refundId('r1'), amount: 25);

    test('a rental and its refund, once', () async {
      await db.doc('rental_orders/r1').set({'id': 'r1', 'status': Constant.driverAccepted, 'paymentStatus': true});
      expect(await RentalBookingCancellation.cancel('r1', reason(), refund: refund), isNull);
      expect((await doc('rental_orders/r1'))['status'], Constant.orderCancelled);
      expect(await balance(), 125);
      expect(await RentalBookingCancellation.cancel('r1', reason(), refund: refund), isNull);
      expect(await balance(), 125);
      expect((await db.collection('wallet').get()).docs.map((d) => d.id), ['refund_r1']);
    });

    test('the answer lost after the cancel: done, refunded once', () async {
      await db.doc('rental_orders/r1').set({'id': 'r1', 'status': Constant.driverAccepted, 'paymentStatus': true});
      db.lost = 'after';
      expect(await RentalBookingCancellation.cancel('r1', reason(), refund: refund), isNull);
      expect(await balance(), 125);
    });

    test('a trip that started is refused, and nothing is refunded', () async {
      await db.doc('rental_orders/r1').set({'id': 'r1', 'status': Constant.orderInTransit, 'paymentStatus': true});
      expect(await RentalBookingCancellation.cancel('r1', reason(), refund: refund), 'This booking can no longer be cancelled');
      expect(await balance(), 100);
      expect(TransactionGuard.pending, isEmpty);
    });

    test('nothing is given back for a rental that was not paid, or paid in cash', () {
      expect(RentalBookingCancellation.refundRow({'paymentStatus': false}, orderId: 'r1', amount: 25), isNull);
      expect(RentalBookingCancellation.refundRow({'paymentStatus': true, 'paymentMethod': 'cod'}, orderId: 'r1', amount: 25), isNull);
    });

    test('a ride, and offline', () async {
      await db.doc('rides/r1').set({'id': 'r1', 'status': Constant.orderPlaced});
      online = false;
      expect(await CabRideCancellation.cancel('r1', reason()), TransactionGuard.offlineMessage);
      expect((await doc('rides/r1'))['status'], Constant.orderPlaced);
      online = true;
      expect(await CabRideCancellation.cancel('r1', reason()), isNull);
      expect((await doc('rides/r1'))['status'], Constant.orderRejected);
    });

    test('a parcel paid in cash', () async {
      await db.doc('parcel_orders/r1').set({'id': 'r1', 'status': Constant.orderPlaced, 'paymentMethod': 'cod'});
      final result = await ParcelCancellation.cancel('r1', reason());
      expect(result.error, isNull);
      expect((await doc('parcel_orders/r1'))['status'], Constant.orderCancelled);
      expect(await balance(), 100);
    });

    test('an On Demand booking and its refund, once', () async {
      await db.doc('provider_orders/r1').set({'id': 'r1', 'status': Constant.orderPlaced});
      Future<void> cancel() => FireStoreUtils.cancelAndRefund(
            orderWrites: [
              WalletOrderWrite.update(
                db.doc('provider_orders/r1'),
                {'status': Constant.orderCancelled, ...reason()},
                fromStored: (stored) {
                  if (stored['status'] == Constant.orderCancelled) throw const AlreadyDoneException('r1');
                  return const {};
                },
              ),
            ],
            refundRow: row(CancelOnce.refundId('r1'), amount: 25),
            amount: 25,
            userId: 'u1',
            scope: 'cancel:provider_orders/r1',
          );
      await cancel();
      await cancel().catchError((Object e) => expect(e, isA<AlreadyDoneException>()));
      expect(await balance(), 125);
    });
  });

  group('a rental price proposal', () {
    Future<void> seed(String status) => db.doc('rental_orders/r1').set({
          'id': 'r1',
          'status': Constant.driverPending,
          'driverId': 'd1',
          'subTotal': '100',
          'priceProposal': {'status': status, 'counterAmount': 90, 'counteredBy': 'd1'},
        });

    test('accepted, its answer lost: it is done', () async {
      await seed('countered');
      db.lost = 'after';
      expect(await RentalProposalService.acceptCounter('r1'), isNull);
      expect((await doc('rental_orders/r1'))['subTotal'], '90');
      expect(TransactionGuard.pending, isEmpty);
    });

    test('one answer without a result does not hold another', () async {
      await seed('countered');
      db.lost = 'before';
      expect(await RentalProposalService.acceptCounter('r1'), TransactionGuard.unconfirmedMessage);
      db.lost = null;
      expect(await RentalProposalService.rejectCounter('r1'), isNull);
      expect((await doc('rental_orders/r1'))['priceProposal']['status'], 'rejected');
    });

    test('refused when it changed meanwhile', () async {
      await seed('accepted');
      expect(await RentalProposalService.acceptCounter('r1'), 'This price proposal has changed. Please check the latest status.');
      expect(TransactionGuard.pending, isEmpty);
    });
  });
}
