import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:driver/controllers/rental_home_controller.dart';
import 'package:driver/models/order_model.dart';
import 'package:driver/models/rental_order_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/models/wallet_transaction_model.dart';
import 'package:driver/models/withdrawal_model.dart';
import 'package:driver/services/company_cash_service.dart';
import 'package:driver/services/order_settlement.dart';
import 'package:driver/services/parcel_tracking_service.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Spec F27 in the Driver app: each movement of money is one transaction,
/// once, whatever the number of tries.
void main() {
  late FakeFirebaseFirestore db;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    TransactionGuard.reset();
    TransactionGuard.db = () => db;
    TransactionGuard.uid = () => 'd1';
    FireStoreUtils.pendingWrites = () async {};
    FireStoreUtils.queueLimit = const Duration(milliseconds: 10);
    await db.collection('users').doc('d1').set({'id': 'd1', 'wallet_amount': 100});
  });

  Future<num> balance([String user = 'd1']) async => (await db.collection('users').doc(user).get()).data()!['wallet_amount'] as num;
  Future<Map<String, dynamic>?> doc(String path) async => (await db.doc(path).get()).data();

  group('withdrawal', () {
    WithdrawalModel request(String amount) => WithdrawalModel(id: 'w1', amount: amount, driverID: 'd1', paymentStatus: 'Pending', paidDate: Timestamp.now(), withdrawMethod: 'bank');

    test('the request and the debit go together, once per id', () async {
      await FireStoreUtils.requestWithdrawal(request('40'), userId: 'd1');
      await FireStoreUtils.requestWithdrawal(request('40'), userId: 'd1');
      expect(await balance(), 60);
      expect((await doc('driver_payouts/w1'))!['amount'], '40');
    });

    test('more than the wallet holds: refused, nothing is written', () async {
      await expectLater(FireStoreUtils.requestWithdrawal(request('101'), userId: 'd1'), throwsA(isA<InsufficientFundsException>()));
      expect(await balance(), 100);
      expect(await doc('driver_payouts/w1'), isNull);
      expect(TransactionGuard.failureOf(const InsufficientFundsException()), TransactionFailure.refused);
    });
  });

  group('rental booking', () {
    RentalOrderModel booking(String method) => RentalOrderModel(
          id: 'b1',
          subTotal: '50',
          discount: '0',
          adminCommission: '10',
          adminCommissionType: 'Percentage',
          paymentMethod: method,
          driver: UserModel(id: 'd1', ownerId: 'o1'),
        );

    Future<void> complete(RentalOrderModel b, {Map<String, dynamic> fields = const {}}) {
      final due = RentalHomeController.bookingMovements(b);
      return OrderSettlement.complete(collection: 'rental_orders', orderId: 'b1', label: 'Booking', userId: due.userId, movements: due.movements, fields: fields);
    }

    setUp(() async {
      await db.collection('users').doc('o1').set({'id': 'o1', 'wallet_amount': 0});
      await db.collection('rental_orders').doc('b1').set({'id': 'b1', 'status': 'In Transit', 'driverId': 'd1'});
    });

    test('prepaid: credited and the commission taken once, with the status', () async {
      await complete(booking('stripe'));
      await complete(booking('stripe'));
      expect(await balance('o1'), closeTo(45, 1e-9));
      final rows = (await db.collection('wallet').get()).docs.map((d) => d.id);
      expect(rows, unorderedEquals(['rental_credit_b1', 'rental_commission_b1']));
      expect(await doc('rental_orders/b1'), allOf(containsPair('status', 'Order Completed'), containsPair('driverCredited', true)));
    });

    test('cash: the commission only, and paymentStatus', () async {
      await complete(booking('cod'), fields: {'paymentStatus': true});
      expect(await balance('o1'), closeTo(-5, 1e-9));
      expect(await doc('rental_orders/b1'), containsPair('paymentStatus', true));
    });

    test('offline: nothing is written', () async {
      NetworkMonitor.probe = () async => false;
      addTearDown(() => NetworkMonitor.probe = () async => true);
      await expectLater(complete(booking('stripe')), throwsA(isA<OfflineException>()));
      expect((await doc('rental_orders/b1'))!['status'], 'In Transit');
      expect((await db.collection('wallet').get()).docs, isEmpty);
    });

    test('a write still queued on this phone: nothing is completed over it', () async {
      FireStoreUtils.pendingWrites = () => Completer<void>().future;
      await expectLater(complete(booking('stripe')), throwsA(isA<OfflineException>()));
      expect((await doc('rental_orders/b1'))!['status'], 'In Transit');
      expect((await db.collection('wallet').get()).docs, isEmpty);
    });

    test('a booking reopened by a stale write after it was paid is completed again, not paid again', () async {
      await complete(booking('cod'), fields: {'paymentStatus': true});
      await db.doc('rental_orders/b1').update({'status': 'In Transit', 'paymentStatus': false});
      await complete(booking('cod'), fields: {'paymentStatus': true});
      expect(await doc('rental_orders/b1'), allOf(containsPair('status', 'Order Completed'), containsPair('paymentStatus', true)));
      expect(await balance('o1'), closeTo(-5, 1e-9));
    });

    test('a booking cancelled meanwhile is neither completed nor paid', () async {
      await db.doc('rental_orders/b1').update({'status': 'Order Cancelled'});
      await expectLater(complete(booking('stripe')), throwsA(isA<OrderCancelledException>()));
      expect((await doc('rental_orders/b1'))!['status'], 'Order Cancelled');
      expect((await db.collection('wallet').get()).docs, isEmpty);
      await expectLater(OrderSettlement.queueEnd(collection: 'rental_orders', orderId: 'b1', onSent: () {}), throwsA(isA<OrderCancelledException>()));
      expect((await doc('rental_orders/b1'))!['status'], 'Order Cancelled');
    });

    test('a cash end waiting on the phone: owed, and the resume is told once the server has it', () async {
      bool told = false;
      expect(await OrderSettlement.queueEnd(collection: 'rental_orders', orderId: 'b1', fields: {'paymentStatus': true}, onSent: () => told = true), isTrue);
      await pumpEventQueue();
      expect(told, isTrue);
      expect(await doc('rental_orders/b1'), allOf(containsPair('status', 'Order Completed'), containsPair('creditPending', true), containsPair('paymentStatus', true)));
    });
  });

  test('an order ended without signal is paid when resumed, once', () async {
    await db.collection('rides').doc('r1').set({'id': 'r1', 'driverId': 'd1', 'status': 'Order Completed', 'creditPending': true});
    // Not ended: not touched.
    await db.collection('rides').doc('r2').set({'id': 'r2', 'driverId': 'd1', 'status': 'In Transit', 'creditPending': true});
    int paid = 0;
    Future<void> resume() => OrderSettlement.resume(
          collection: 'rides',
          driverId: 'd1',
          onPaid: (_) async => paid++,
          movementsOf: (ride) => (
            userId: 'd1',
            movements: [
              WalletMovement(
                  WalletTransactionModel(id: OrderSettlement.commissionRowId('cab', ride['id']), amount: 8, userId: 'd1', isTopup: false, orderId: ride['id'], note: 'Admin commission deducted'), -8),
            ],
          ),
        );
    await resume();
    await resume();
    expect(await balance(), 92);
    expect(await doc('rides/r1'), allOf(containsPair('driverCredited', true), containsPair('creditPending', false)));
    expect(await doc('rides/r2'), isNot(contains('driverCredited')));
    // Its own queued write arriving after the payment pays nothing more.
    await db.collection('rides').doc('r1').update({'creditPending': true});
    await resume();
    expect(await balance(), 92);
    expect(await doc('rides/r1'), containsPair('creditPending', false));
    expect(paid, 1, reason: 'the customer is told once');
  });

  test('a resume waits for the queued writes, however long they take', () async {
    await db.collection('rides').doc('r1').set({'id': 'r1', 'driverId': 'd1', 'status': 'Order Completed', 'creditPending': true});
    final Completer<void> queue = Completer<void>();
    FireStoreUtils.pendingWrites = () => queue.future;
    int paid = 0;
    await OrderSettlement.resume(collection: 'rides', driverId: 'd1', movementsOf: (_) => (userId: 'd1', movements: const []), onPaid: (_) async => paid++);
    expect(paid, 0);
    queue.complete();
    await pumpEventQueue(times: 200);
    expect(paid, 1);
  });

  group('parcel', () {
    Map<String, dynamic> parcel({String by = 'd1', String status = 'In Transit'}) => {
          'id': 'p1',
          'driverId': 'd1',
          'authorID': 'c1',
          'status': status,
          'parcelStatus': 'Delivered',
          'subTotal': '50',
          'discount': '0',
          'paymentMethod': 'stripe',
          'trackingEvents': [
            {'status': 'Delivered', 'by': by, 'at': Timestamp.now()},
          ],
        };

    test('delivered by this driver and not completed: completed and paid, once', () async {
      await db.doc('parcel_orders/p1').set(parcel());
      await ParcelTrackingService.resumeCompletion('p1');
      await ParcelTrackingService.resumeCompletion('p1');
      expect(await doc('parcel_orders/p1'), allOf(containsPair('status', 'Order Completed'), containsPair('driverCredited', true), containsPair('creditPending', false)));
      // The row, not the balance: the fake ignores mergeFields, so releasing
      // the order replaces users/d1.
      final rows = (await db.collection('wallet').get()).docs.where((d) => d.data()['isTopUp'] == true).toList();
      expect([for (final r in rows) num.parse('${r.data()['amount']}')], [50]);
    });

    test('a final step recorded by someone else waits for the driver', () async {
      await db.doc('parcel_orders/p1').set(parcel(by: 'point'));
      await ParcelTrackingService.resumeCompletion('p1');
      expect((await doc('parcel_orders/p1'))!['status'], 'In Transit');
      expect(await balance(), 100);
    });

    test('a pickup still queued on this phone: the completion waits for it', () async {
      await db.doc('parcel_orders/p1').set(parcel());
      FireStoreUtils.pendingWrites = () => Completer<void>().future;
      await ParcelTrackingService.resumeCompletion('p1');
      expect((await doc('parcel_orders/p1'))!['status'], 'In Transit');
    });

    test('a cancelled one is not completed', () async {
      await db.doc('parcel_orders/p1').set(parcel(status: 'Order Cancelled'));
      await ParcelTrackingService.resumeCompletion('p1');
      expect((await doc('parcel_orders/p1'))!['status'], 'Order Cancelled');
      expect(await balance(), 100);
    });
  });

  group('company cash', () {
    Future<void> settlement(String status) => db.collection('company_cash_ledger').doc('s1').set({'id': 's1', 'ownerId': 'd1', 'type': 'settlement', 'amount': 10, 'status': status});

    test('a confirmed settlement is never rejected', () async {
      await settlement('confirmed');
      await expectLater(CompanyCashService.rejectSettlement(transactionId: 's1', reason: 'x'), throwsA(isA<String>()));
      expect((await doc('company_cash_ledger/s1'))!['status'], 'confirmed');
    });

    test('a pending one is, and then cannot be confirmed', () async {
      await settlement('pending');
      await CompanyCashService.rejectSettlement(transactionId: 's1', reason: 'short');
      expect(await doc('company_cash_ledger/s1'), allOf(containsPair('status', 'rejected'), containsPair('rejectionReason', 'short')));
      await expectLater(CompanyCashService.confirmSettlement(transactionId: 's1'), throwsA(isA<String>()));
    });

    test('two equal adjustments asked for are two records', () async {
      Future<void> adjust() => CompanyCashService.recordOwnerAdjustment(driverId: 'x', driverName: 'X', amount: 5, reason: 'r', isCredit: true);
      await adjust();
      await adjust();
      expect((await db.collection('company_cash_ledger').get()).docs, hasLength(2));
    });
  });

  test('an attempt without an answer keeps its id on a retry', () async {
    final String id = AttemptIds.of('adjustment:x:5.0:true:r', () => 'kept');
    await CompanyCashService.recordOwnerAdjustment(driverId: 'x', driverName: 'X', amount: 5, reason: 'r', isCredit: true);
    expect(await doc('company_cash_ledger/$id'), isNotNull);
    expect(AttemptIds.open('adjustment:x:5.0:true:r'), isNull, reason: 'closed by the success');
  });

  test("a delivery's completion writes its status and nothing else of this phone's copy", () async {
    await db.doc('vendor_orders/v1').set({'id': 'v1', 'status': 'In Transit', 'note': 'kept'});
    await FireStoreUtils.completeOrderDocument(OrderModel(id: 'v1'));
    expect(await doc('vendor_orders/v1'), {'id': 'v1', 'status': 'Order Completed', 'note': 'kept'});
  });

  test('sendOrQueue: a write that waits for the connection does not hold the spinner', () async {
    expect(await FireStoreUtils.sendOrQueue(Future<void>.value()), isTrue);
    expect(await FireStoreUtils.sendOrQueue(Future<void>.delayed(const Duration(seconds: 5)), wait: const Duration(milliseconds: 10)), isFalse);
  });
}
