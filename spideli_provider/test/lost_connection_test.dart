import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/controller/subscription_controller.dart';
import 'package:spideliprovider/main.dart';
import 'package:spideliprovider/model/onprovider_order_model.dart';
import 'package:spideliprovider/model/sectionModel.dart';
import 'package:spideliprovider/model/subscription_plan_model.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/model/withdrawHistoryModel.dart';
import 'package:spideliprovider/model/worker_verification.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/task_job_service.dart';
import 'package:spideliprovider/services/worker_verification_service.dart';
import 'package:spideliprovider/ui/booking_list/booking_actions.dart';
import 'package:spideliprovider/utils/booking_settlement.dart';
import 'package:spideliprovider/utils/plan_purchase.dart';
import 'package:spideliprovider/utils/task_job_rules.dart';
import 'package:spideliprovider/utils/transaction_guard.dart';
import 'package:spideliprovider/widgets/common_ui.dart';

/// A transaction that is committed and whose answer is lost ([answerLost]), or
/// that never reaches the server ([neverArrives]).
class _Db extends FakeFirebaseFirestore {
  bool answerLost = false;
  bool neverArrives = false;

  /// The transactions, counted from 1, that the rules refuse.
  Set<int> refused = {};
  int sent = 0;

  @override
  Future<T> runTransaction<T>(Future<T> Function(Transaction) transactionHandler, {Duration timeout = const Duration(seconds: 30), int maxAttempts = 5}) async {
    if (refused.contains(++sent)) throw FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied');
    if (neverArrives) throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
    final T result = await super.runTransaction<T>(transactionHandler, timeout: timeout, maxAttempts: maxAttempts);
    if (answerLost) throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
    return result;
  }
}

/// Spec F27 in the Provider app: nothing is sent offline, an unanswered request
/// is never "failed", and a retry never pays, debits or adds twice.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Db db;
  bool online = true;

  Map<String, dynamic> booking({String status = 'Order Placed', String unit = 'Fixed', Map<String, dynamic> extra = const {}}) => {
        'id': 'b1',
        'sectionId': 's1',
        'status': status,
        'createdAt': Timestamp.fromDate(DateTime(2026, 11, 2)),
        'quantity': 1,
        'provider': {'title': 'Painting', 'price': '100', 'disPrice': '0', 'priceUnit': unit, 'author': 'p1'},
        'author': {'id': 'c1'},
        'authorID': 'c1',
        'discount': '0',
        'discountLabel': '',
        'discountType': '',
        'payment_method': 'wallet',
        'paymentStatus': true,
        'adminCommission': '10',
        'adminCommissionType': 'percentage',
        ...extra,
      };

  Future<OnProviderOrderModel> seed(Map<String, dynamic> data) async {
    await db.collection(PROVIDER_ORDER).doc('b1').set(data);
    return OnProviderOrderModel.fromJson(data);
  }

  Future<Map<String, dynamic>> read(String path) async => (await db.doc(path).get()).data()!;
  Future<num> balance(String uid) async => (await read('users/$uid'))['wallet_amount'] as num;
  Future<int> count(String collection) async => (await db.collection(collection).get()).docs.length;

  /// Where the app looks for a lost answer: nowhere, the connection is gone.
  void connectionLost() {
    db.answerLost = true;
    TransactionGuard.db = () => throw StateError('no connection');
  }

  void connectionBack() {
    db.answerLost = false;
    TransactionGuard.db = () => db;
  }

  setUpAll(FakeFirebaseFirestore.new);
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    TransactionGuard.reset();
    db = _Db();
    FireStoreUtils.firestore = db;
    TransactionGuard.db = () => db;
    TransactionGuard.uid = () => 'p1';
    online = true;
    NetworkMonitor.probe = () async => online;
    NetworkMonitor.offline.value = false;
    MyAppState.currentUser = User(id: 'p1', walletAmount: 1000);
    await db.collection(USERS).doc('p1').set({'id': 'p1', 'wallet_amount': 1000});
    await db.collection(USERS).doc('c1').set({'id': 'c1', 'wallet_amount': 20});
  });
  tearDown(() {
    MyAppState.currentUser = null;
    TransactionGuard.db = () => FirebaseFirestore.instance;
    NetworkMonitor.offline.value = false;
  });

  group('a withdrawal', () {
    WithdrawHistoryModel payout(double amount) => WithdrawHistoryModel(
          amount: amount,
          vendorID: 'p1',
          paymentStatus: 'Pending',
          paidDate: Timestamp.now(),
          id: AttemptIds.of(FireStoreUtils.withdrawScope(amount, 'bank'), () => db.collection(PAYOUTS).doc().id),
          note: 'rent',
          role: 'provider',
          withdrawMethod: 'bank',
        );

    test('the payout and the debit together', () async {
      await FireStoreUtils.withdraw(payout(400));
      expect(await balance('p1'), 600);
      expect(MyAppState.currentUser!.walletAmount, 600);
      final row = (await db.collection(PAYOUTS).get()).docs.single.data();
      expect(row['amount'], 400);
      expect(row['vendorID'], 'p1');
      expect(row['paymentStatus'], 'Pending');
    });

    test('more than the balance: nothing is written', () async {
      await expectLater(FireStoreUtils.withdraw(payout(1001)), throwsA(isA<InsufficientBalanceException>()));
      expect(await balance('p1'), 1000);
      expect(await count(PAYOUTS), 0);
      expect(TransactionGuard.pending, isEmpty);
    });

    test('offline: nothing is sent', () async {
      online = false;
      await expectLater(FireStoreUtils.withdraw(payout(400)), throwsA(isA<OfflineException>()));
      expect(await balance('p1'), 1000);
      expect(await count(PAYOUTS), 0);
      expect(TransactionGuard.pending, isEmpty);
    });

    test('the answer lost and the payout found: it went through', () async {
      db.answerLost = true;
      await FireStoreUtils.withdraw(payout(400));
      expect(await balance('p1'), 600);
      expect(TransactionGuard.pending, isEmpty);
    });

    test('the answer lost with the connection: not confirmed, and a retry does not pay again', () async {
      connectionLost();
      await expectLater(FireStoreUtils.withdraw(payout(400)), throwsA(isA<UnconfirmedException>()));
      expect(TransactionGuard.pending, hasLength(1));
      connectionBack();
      await FireStoreUtils.withdraw(payout(400));
      expect(await balance('p1'), 600);
      expect(await count(PAYOUTS), 1);
      expect(TransactionGuard.pending, isEmpty);
    });

    test('the payout not there yet may not be read: sent without that', () async {
      db.refused = {1};
      await FireStoreUtils.withdraw(payout(400));
      expect(await balance('p1'), 600);
      expect(await count(PAYOUTS), 1);
    });

    test('a second, wanted, withdrawal of the same amount is another one', () async {
      await FireStoreUtils.withdraw(payout(400));
      await FireStoreUtils.withdraw(payout(400));
      expect(await balance('p1'), 200);
      expect(await count(PAYOUTS), 2);
    });
  });

  group('a platform plan', () {
    PlanPurchase purchase({String method = 'wallet', double amount = 300}) => PlanPurchase(
          plan: SubscriptionPlanModel(id: 'gold', name: 'Gold', price: '$amount', expiryDay: '30', orderLimit: '10', itemLimit: '5', features: Features(ownerMobileApp: true)),
          section: SectionModel(id: 's1'),
          user: User(id: 'p1'),
          method: method,
          amount: amount,
          serviceIds: const ['a', 'b'],
        );

    setUp(() async {
      await db.collection(PROVIDERS_SERVICES).doc('a').set({'id': 'a', 'author': 'p1', 'title': 'Painting'});
    });

    test('by wallet: the debit, its row, the history, the account and every service', () async {
      final PlanPurchase p = purchase();
      expect(await FireStoreUtils.buyPlan(p), 700);
      final account = await read('users/p1');
      expect(account['wallet_amount'], 700);
      expect(account['subscriptionPlanId'], 'gold');
      expect(account['subscriptionTotalOrders'], '10');
      expect(account['section_id'], 's1');
      expect((account['subscription_plan'] as Map)['name'], 'Gold');
      expect(account['subscriptionExpiryDate'], isA<Timestamp>());
      final row = (await db.collection(WALLET).get()).docs.single.data();
      expect(row['amount'], 300);
      expect(row['isTopUp'], isFalse);
      expect(row['order_id'], p.id);
      expect(row['note'], 'Subscription amount debit');
      final history = await read('$subscriptionHistory/${p.id}');
      expect(history['payment_type'], 'wallet');
      expect(history['user_id'], 'p1');
      expect((await read('$PROVIDERS_SERVICES/a'))['subscriptionPlanId'], 'gold');
      expect((await read('$PROVIDERS_SERVICES/a'))['title'], 'Painting');
      expect((await db.collection(PROVIDERS_SERVICES).doc('b').get()).exists, isFalse, reason: 'a deleted service is not brought back');
    });

    test('sent again, the same purchase debits nothing', () async {
      final PlanPurchase p = purchase();
      await FireStoreUtils.buyPlan(p);
      expect(await FireStoreUtils.buyPlan(p), isNull);
      expect(await balance('p1'), 700);
      expect(await count(WALLET), 1);
    });

    test('free: no debit', () async {
      expect(await FireStoreUtils.buyPlan(purchase(method: 'free', amount: 0)), isNull);
      expect(await balance('p1'), 1000);
      expect(await count(WALLET), 0);
      expect((await read('users/p1'))['subscriptionPlanId'], 'gold');
    });

    test('more than the balance: no plan', () async {
      await expectLater(FireStoreUtils.buyPlan(purchase(amount: 1500)), throwsA(isA<InsufficientBalanceException>()));
      expect((await read('users/p1')).containsKey('subscriptionPlanId'), isFalse);
      expect(await count(subscriptionHistory), 0);
    });

    test('the id is the same until it is known how it ended, then new', () async {
      final String first = purchase().id;
      expect(purchase().id, first);
      await FireStoreUtils.buyPlan(purchase());
      expect(purchase().id, isNot(first));
    });

    Future<void> record(PlanPurchase p) => TransactionGuard.record(scope: p.scope, id: p.id, label: 'Subscription', guard: '$subscriptionHistory/${p.id}', writes: p.paidWrites(Timestamp.now()));

    test('paid by a gateway: saved once, what it writes survives a restart', () async {
      final PlanPurchase p = purchase(method: 'stripe');
      for (final w in p.paidWrites(Timestamp.now(), regionId: 'cm')) {
        expect(GuardWrite.fromJson(jsonDecode(jsonEncode(w.toJson())), db), isNotNull);
      }
      await record(p);
      await record(p);
      expect((await read('users/p1'))['subscriptionPlanId'], 'gold');
      expect(await count(subscriptionHistory), 1);
      expect(await balance('p1'), 1000);
      expect(PlanPurchase.paidToSave, isFalse);
    });

    test('paid and not saved: kept, nothing to pay again, saved when it can be', () async {
      final PlanPurchase p = purchase(method: 'stripe');
      db.neverArrives = true;
      await expectLater(record(p), throwsA(isA<UnconfirmedException>().having((e) => e.paid, 'paid', isTrue)));
      expect(PlanPurchase.paidToSave, isTrue);
      expect(await count(subscriptionHistory), 0);
      db.neverArrives = false;
      await TransactionGuard.settlePending();
      expect(PlanPurchase.paidToSave, isFalse);
      expect((await read('users/p1'))['subscriptionPlanId'], 'gold');
      expect(await count(subscriptionHistory), 1);
    });

    test('paid and refused for a day: other plans are free again, the payment is still kept', () async {
      DateTime now = DateTime(2026, 12, 2, 10);
      TransactionGuard.now = () => now;
      addTearDown(() => TransactionGuard.now = DateTime.now);
      db.neverArrives = true;
      await expectLater(record(purchase(method: 'stripe')), throwsA(isA<UnconfirmedException>()));
      expect(PlanPurchase.paidToSave, isTrue);
      now = now.add(const Duration(days: 1, minutes: 1));
      expect(PlanPurchase.paidToSave, isFalse);
      expect(TransactionGuard.pending, hasLength(1));
    });

    test('a renewal of the same plan is told from the one before', () {
      User account(DateTime expiry) => User(id: 'p1', subscriptionPlanId: 'gold', subscriptionExpiryDate: Timestamp.fromDate(expiry));
      expect(SubscriptionController.planStamp(account(DateTime(2027))), SubscriptionController.planStamp(account(DateTime(2027))));
      expect(SubscriptionController.planStamp(account(DateTime(2027))), isNot(SubscriptionController.planStamp(account(DateTime(2027, 2)))));
    });
  });

  group('Accept', () {
    final Timestamp at = Timestamp.fromDate(DateTime(2026, 12, 5, 9));

    test('the status, the credit and one booking less on the plan, in one go', () async {
      await db.collection(USERS).doc('p1').update({'subscription_plan': {'id': 'gold'}, 'subscriptionTotalOrders': '3'});
      await db.collection(PROVIDERS_SERVICES).doc('a').set({'id': 'a', 'author': 'p1'});
      await FireStoreUtils.acceptBooking(await seed(booking()), newScheduleDateTime: at, countOnPlan: true);
      final stored = await read('$PROVIDER_ORDER/b1');
      expect(stored['status'], ORDER_STATUS_ACCEPTED);
      expect(stored['newScheduleDateTime'], at);
      expect(stored['providerCredited'], isTrue);
      expect(await balance('p1'), closeTo(1090, 0.001));
      expect((await read('users/p1'))['subscriptionTotalOrders'], '2');
      expect((await read('$PROVIDERS_SERVICES/a'))['subscriptionTotalOrders'], '2');
      expect(MyAppState.currentUser!.subscriptionTotalOrders, '2');
      expect(MyAppState.currentUser!.walletAmount, closeTo(1090, 0.001));
    });

    test('a plan without a limit, or none, is not counted', () async {
      await db.collection(USERS).doc('p1').update({'subscription_plan': {'id': 'gold'}, 'subscriptionTotalOrders': '-1'});
      await FireStoreUtils.acceptBooking(await seed(booking()), newScheduleDateTime: at, countOnPlan: true);
      expect((await read('users/p1'))['subscriptionTotalOrders'], '-1');
    });

    test('hourly: accepted without a credit', () async {
      await FireStoreUtils.acceptBooking(await seed(booking(unit: 'Hourly')), newScheduleDateTime: at, countOnPlan: false);
      expect((await read('$PROVIDER_ORDER/b1'))['status'], ORDER_STATUS_ACCEPTED);
      expect(await balance('p1'), 1000);
    });

    test('cancelled meanwhile: refused, nothing is written', () async {
      final order = await seed(booking(status: 'Order Cancelled'));
      await expectLater(FireStoreUtils.acceptBooking(order, newScheduleDateTime: at, countOnPlan: false), throwsA(isA<BookingClosedException>().having((e) => e.status, 'status', 'Order Cancelled')));
      expect((await read('$PROVIDER_ORDER/b1'))['status'], 'Order Cancelled');
      expect(await balance('p1'), 1000);
      expect(TransactionGuard.pending, isEmpty);
    });

    test('the answer lost, a retry credits nothing more', () async {
      final order = await seed(booking());
      connectionLost();
      await expectLater(FireStoreUtils.acceptBooking(order, newScheduleDateTime: at, countOnPlan: false), throwsA(isA<UnconfirmedException>()));
      connectionBack();
      await FireStoreUtils.acceptBooking(order, newScheduleDateTime: at, countOnPlan: false);
      expect(await balance('p1'), closeTo(1090, 0.001));
    });

    test('its money refused: accepted, and the money then goes on its own', () async {
      await db.collection(USERS).doc('p1').update({'subscription_plan': {'id': 'gold'}, 'subscriptionTotalOrders': '3'});
      final order = await seed(booking());
      db.refused = {1};
      await FireStoreUtils.acceptBooking(order, newScheduleDateTime: at, countOnPlan: true);
      expect((await read('$PROVIDER_ORDER/b1'))['status'], ORDER_STATUS_ACCEPTED);
      expect((await read('$PROVIDER_ORDER/b1'))['providerCredited'], isTrue);
      expect(await balance('p1'), closeTo(1090, 0.001));
      expect((await read('users/p1'))['subscriptionTotalOrders'], '2');
    });

    test('its money refused again: accepted all the same, not credited and not marked so', () async {
      final order = await seed(booking());
      db.refused = {1, 3};
      await FireStoreUtils.acceptBooking(order, newScheduleDateTime: at, countOnPlan: false);
      expect((await read('$PROVIDER_ORDER/b1'))['status'], ORDER_STATUS_ACCEPTED);
      expect((await read('$PROVIDER_ORDER/b1')).containsKey('providerCredited'), isFalse);
      expect(await balance('p1'), 1000);
    });

    test('the status itself refused: nothing', () async {
      final order = await seed(booking());
      db.refused = {1, 2};
      await expectLater(FireStoreUtils.acceptBooking(order, newScheduleDateTime: at, countOnPlan: false), throwsA(isA<FirebaseException>()));
      expect((await read('$PROVIDER_ORDER/b1'))['status'], ORDER_STATUS_PLACED);
    });

    test('never arrived: the booking stays to be answered', () async {
      final order = await seed(booking());
      db.neverArrives = true;
      await expectLater(FireStoreUtils.acceptBooking(order, newScheduleDateTime: at, countOnPlan: false), throwsA(isA<UnconfirmedException>()));
      expect((await read('$PROVIDER_ORDER/b1'))['status'], ORDER_STATUS_PLACED);
      expect(await balance('p1'), 1000);
    });
  });

  group('Decline', () {
    const Map<String, dynamic> reason = {'cancelReason': 'Too far', 'cancelledBy': 'provider'};

    test('the status, its reason and the refund together, once', () async {
      final order = await seed(booking());
      await FireStoreUtils.declineBooking(order, fields: reason, refund: 100);
      expect((await read('$PROVIDER_ORDER/b1'))['status'], ORDER_STATUS_REJECTED);
      expect((await read('$PROVIDER_ORDER/b1'))['cancelReason'], 'Too far');
      expect(await balance('c1'), 120);
      final row = await read('$WALLET/refund_ondemand_b1');
      expect(row['amount'], 100);
      expect(row['isTopUp'], isTrue);
      expect(row['user_id'], 'c1');
      expect(row['note'], 'Booking amount Refund');
      await expectLater(FireStoreUtils.declineBooking(order, fields: reason, refund: 100), throwsA(isA<BookingClosedException>()));
      expect(await balance('c1'), 120);
    });

    test('the refund refused with the status, then also its row to be read: refunded on its own, once', () async {
      final order = await seed(booking());
      db.refused = {1, 3};
      await FireStoreUtils.declineBooking(order, fields: reason, refund: 100);
      expect((await read('$PROVIDER_ORDER/b1'))['status'], ORDER_STATUS_REJECTED);
      expect(await balance('c1'), 120);
      expect(await count(WALLET), 1);
    });

    test('nothing to refund: only the status', () async {
      await FireStoreUtils.declineBooking(await seed(booking()), fields: reason, refund: 0);
      expect((await read('$PROVIDER_ORDER/b1'))['status'], ORDER_STATUS_REJECTED);
      expect(await balance('c1'), 20);
      expect(await count(WALLET), 0);
    });

    test('the answer lost, a retry refunds nothing more', () async {
      final order = await seed(booking());
      connectionLost();
      await expectLater(FireStoreUtils.declineBooking(order, fields: reason, refund: 100), throwsA(isA<UnconfirmedException>()));
      connectionBack();
      await FireStoreUtils.declineBooking(order, fields: reason, refund: 100);
      expect(await balance('c1'), 120);
      expect(await count(WALLET), 1);
    });
  });

  group('Complete', () {
    test('never without its credit', () async {
      expect(await FireStoreUtils.completeBooking(await seed(booking(status: 'Order Ongoing', unit: 'Hourly'))), isTrue);
      expect((await read('$PROVIDER_ORDER/b1'))['status'], ORDER_STATUS_COMPLETED);
      expect((await read('$PROVIDER_ORDER/b1'))['providerCredited'], isTrue);
      expect(await balance('p1'), closeTo(1090, 0.001));
    });

    test('never arrived: neither', () async {
      final order = await seed(booking(status: 'Order Ongoing', unit: 'Hourly'));
      db.neverArrives = true;
      await expectLater(FireStoreUtils.completeBooking(order), throwsA(isA<UnconfirmedException>()));
      expect((await read('$PROVIDER_ORDER/b1'))['status'], 'Order Ongoing');
      expect(await balance('p1'), 1000);
    });

    test('completed before by an older app that lost the credit: it is paid now', () async {
      expect(await FireStoreUtils.completeBooking(await seed(booking(status: 'Order Completed', unit: 'Hourly'))), isFalse);
      expect(await balance('p1'), closeTo(1090, 0.001));
    });

    test('its credit refused: completed, and the credit goes on its own', () async {
      final order = await seed(booking(status: 'Order Ongoing', unit: 'Hourly'));
      db.refused = {1};
      expect(await FireStoreUtils.completeBooking(order), isTrue);
      expect((await read('$PROVIDER_ORDER/b1'))['status'], ORDER_STATUS_COMPLETED);
      expect(await balance('p1'), closeTo(1090, 0.001));
    });

    test('tasks to pay since the screen was read: refused', () async {
      final order = await seed(booking(status: 'Order Ongoing', unit: 'Hourly', extra: const {TaskJob.hasTasks: true, TaskJob.tasksTotal: 100.0, TaskJob.tasksPaid: 100.0}));
      await db.collection(PROVIDER_ORDER).doc('b1').update({TaskJob.tasksTotal: 300.0});
      await expectLater(FireStoreUtils.completeBooking(order), throwsA(isA<BookingNotReadyException>().having((e) => e.message, 'message', 'Payment is pending.')));
      expect((await read('$PROVIDER_ORDER/b1'))['status'], 'Order Ongoing');
      expect(await balance('p1'), 1000);
    });

    test('cancelled: refused', () async {
      await expectLater(FireStoreUtils.completeBooking(await seed(booking(status: 'Order Cancelled', unit: 'Hourly'))), throwsA(isA<BookingClosedException>()));
      expect(await balance('p1'), 1000);
    });
  });

  test('the referral is paid once, with the id of the Worker app', () async {
    await db.collection(sections).doc('s1').set({'referralAmount': '25'});
    await db.collection(REFERRAL).doc('c1').set({'id': 'c1', 'referralBy': 'r1'});
    await db.collection(USERS).doc('r1').set({'id': 'r1', 'wallet_amount': '5'});
    final order = await seed(booking());
    await FireStoreUtils.updateReferralAmount(order);
    await FireStoreUtils.updateReferralAmount(order);
    expect(await balance('r1'), 30);
    final row = await read('$WALLET/referral_ondemand_b1');
    expect(row['amount'], 25);
    expect(row['payment_method'], 'Referral Amount');
    expect(row['user_id'], 'r1');
    expect(await count(WALLET), 1);
  });

  group('an extra charge', () {
    test('another charge added meanwhile does not hide it', () async {
      await seed(booking(status: 'Order Ongoing'));
      connectionLost();
      await expectLater(FireStoreUtils.addExtraCharge('b1', amount: 40, description: 'Cable'), throwsA(isA<UnconfirmedException>()));
      connectionBack();
      // The worker's.
      final stored = await read('$PROVIDER_ORDER/b1');
      final ExtraCharge paint = ExtraCharge(amount: 60, description: 'Paint', addedAt: Timestamp.now());
      await db.collection(PROVIDER_ORDER).doc('b1').update(ExtraCharge.addOnce(stored, paint, '${paint.addedAt!.microsecondsSinceEpoch}'));
      await TransactionGuard.settlePending();
      expect(TransactionGuard.pending, isEmpty);
      expect(AttemptIds.open('extra:b1:40.0:Cable'), isNull, reason: 'it went through');
      await FireStoreUtils.addExtraCharge('b1', amount: 40, description: 'Cable');
      expect(((await read('$PROVIDER_ORDER/b1'))['extraChargesList'] as List), hasLength(3), reason: 'a second one was wanted');
    });

    test('sent again with another amount while the first is not known: nothing more is sent', () async {
      await seed(booking(status: 'Order Ongoing'));
      db.neverArrives = true;
      await expectLater(FireStoreUtils.addExtraCharge('b1', amount: 40, description: 'Cable'), throwsA(isA<UnconfirmedException>()));
      db.neverArrives = false;
      await expectLater(FireStoreUtils.addExtraCharge('b1', amount: 50, description: 'Cable'), throwsA(isA<UnconfirmedException>()));
      expect((await read('$PROVIDER_ORDER/b1')).containsKey('extraChargesList'), isFalse);
    });

    test('sent again with another amount, the first found done: said, not added', () async {
      await seed(booking(status: 'Order Ongoing'));
      connectionLost();
      int late = 0;
      await expectLater(FireStoreUtils.addExtraCharge('b1', amount: 40, description: 'Cable', onLate: (_) => late++), throwsA(isA<UnconfirmedException>()));
      connectionBack();
      await expectLater(FireStoreUtils.addExtraCharge('b1', amount: 50, description: 'Cable'), throwsA(isA<AlreadyDoneException>()));
      expect(late, 1, reason: 'the dialog closes itself');
      expect(((await read('$PROVIDER_ORDER/b1'))['extraChargesList'] as List), hasLength(1));
    });

    test('old proofs go with a later charge', () {
      final Timestamp old = Timestamp.fromDate(DateTime.now().subtract(const Duration(days: 3)));
      final String oldField = ExtraCharge.proofField('${old.microsecondsSinceEpoch}');
      final String recent = ExtraCharge.proofField('${DateTime.now().microsecondsSinceEpoch}');
      final fields = ExtraCharge.addOnce({oldField: true, recent: true}, ExtraCharge(amount: 5, addedAt: Timestamp.now()), '9');
      expect(fields[oldField], isA<FieldValue>(), reason: 'deleted');
      expect(fields.containsKey(recent), isFalse);
      expect(fields[ExtraCharge.proofField('9')], isTrue);
    });

    Future<List> charges() async => (await read('$PROVIDER_ORDER/b1'))['extraChargesList'] as List;

    test('the answer lost, a retry does not add it twice', () async {
      await seed(booking(status: 'Order Ongoing'));
      connectionLost();
      await expectLater(FireStoreUtils.addExtraCharge('b1', amount: 40, description: 'Cable'), throwsA(isA<UnconfirmedException>()));
      connectionBack();
      await FireStoreUtils.addExtraCharge('b1', amount: 40, description: 'Cable');
      expect(await charges(), hasLength(1));
      expect((await charges()).single.keys.toSet(), {'amount', 'description', 'addedAt', 'paid'}, reason: 'the shape the other apps read');
      expect(TransactionGuard.pending, isEmpty);
    });

    test('the same one wanted twice is added twice', () async {
      await seed(booking(status: 'Order Ongoing'));
      await FireStoreUtils.addExtraCharge('b1', amount: 40, description: 'Cable');
      await Future<void>.delayed(const Duration(milliseconds: 2));
      await FireStoreUtils.addExtraCharge('b1', amount: 40, description: 'Cable');
      expect(await charges(), hasLength(2));
      expect((await read('$PROVIDER_ORDER/b1'))['extraPaymentStatus'], isFalse);
    });
  });

  group('a task', () {
    const BookingTask walls = BookingTask(id: '', title: 'Walls', price: 100);

    test('a new one keeps its id until it is added, and is added once', () async {
      await seed(booking(status: 'Order Accepted'));
      final String key = TaskJobService.contentKey(walls, files: const ['/tmp/a.jpg']);
      final String id = TaskJobService.idOfNew('b1', key);
      expect(TaskJobService.idOfNew('b1', key), id);
      BookingTask task(String url) => BookingTask(id: id, title: 'Walls', price: 100, files: [TaskFile(url: url)]);
      connectionLost();
      await expectLater(TaskJobService.addTask('b1', task('https://x/1'), content: key), throwsA(isA<UnconfirmedException>()));
      connectionBack();
      // Its file has another address when it is uploaded again.
      await TaskJobService.addTask('b1', task('https://x/2'), content: key);
      expect((await read('$PROVIDER_ORDER/b1'))[TaskJob.tasksTotal], 100);
      expect((await read('$PROVIDER_ORDER/b1'))[TaskJob.tasksCount], 1);
      expect(TaskJobService.idOfNew('b1', key), isNot(id));
    });

    test('everything the form sends is in its content', () {
      final String key = TaskJobService.contentKey(walls);
      expect(TaskJobService.contentKey(walls.copyWith(description: 'Two coats')), isNot(key));
      expect(TaskJobService.contentKey(walls.copyWith(price: 120)), isNot(key));
      expect(TaskJobService.contentKey(walls.copyWith(workerId: 'w1')), isNot(key));
      expect(TaskJobService.contentKey(walls.copyWith(date: Timestamp.fromDate(DateTime(2027)))), isNot(key));
      expect(TaskJobService.contentKey(walls, files: const ['a']), isNot(key));
      expect(TaskJobService.contentKey(const BookingTask(id: 'other', title: 'Walls', price: 100)), key);
    });

    Future<Map<String, dynamic>> stored() => read('$PROVIDER_ORDER/b1/${TaskJob.tasks}/a');

    test('an edit whose answer was lost is proven whatever the worker does to it, and another edit is saved', () async {
      await seed(booking(status: 'Order Accepted'));
      const BookingTask a = BookingTask(id: 'a', title: 'Walls', price: 100);
      await TaskJobService.addTask('b1', a);
      connectionLost();
      await expectLater(TaskJobService.updateTask('b1', a.copyWith(price: 150)), throwsA(isA<UnconfirmedException>()));
      connectionBack();
      await TaskJobService.setStatus(bookingId: 'b1', taskId: 'a', status: BookingTask.inProgress, by: 'p1');
      await TransactionGuard.settlePending();
      expect(TransactionGuard.pending, isEmpty);
      expect((await stored())['price'], 150);
      await TaskJobService.updateTask('b1', a.copyWith(price: 170));
      expect((await stored())['price'], 170);
      expect((await read('$PROVIDER_ORDER/b1'))[TaskJob.tasksTotal], 170);
    });

    test('a changed edit is not dropped as done, nor sent before the first is known', () async {
      await seed(booking(status: 'Order Accepted'));
      const BookingTask a = BookingTask(id: 'a', title: 'Walls', price: 100);
      await TaskJobService.addTask('b1', a);
      db.neverArrives = true;
      await expectLater(TaskJobService.updateTask('b1', a.copyWith(price: 150)), throwsA(isA<UnconfirmedException>()));
      db.neverArrives = false;
      await expectLater(TaskJobService.updateTask('b1', a.copyWith(price: 170)), throwsA(isA<UnconfirmedException>()));
      expect((await stored())['price'], 100);
    });
  });

  group('Assign Worker', () {
    const WorkerDocumentTypes none = WorkerDocumentTypes([]);

    Future<WorkerAssignmentRefusal?> assign() => WorkerVerificationService.assignWorker(orderId: 'b1', workerId: 'w1', assignedStatus: ORDER_STATUS_ASSIGNED, types: none);

    setUp(() async {
      await db.collection(WORKERS).doc('w1').set({'id': 'w1', 'providerId': 'p1', 'active': true, 'isDocumentVerify': true});
      await db.collection(Setting).doc('document_verification_settings').set({'isWorkerVerification': false});
    });

    test('only the status and the worker are written', () async {
      await seed(booking(status: 'Order Accepted', extra: const {'extraChargesList': [], 'notes': 'kept'}));
      expect(await assign(), isNull);
      final stored = await read('$PROVIDER_ORDER/b1');
      expect(stored['status'], ORDER_STATUS_ASSIGNED);
      expect(stored['workerId'], 'w1');
      expect(stored.keys.toSet(), {...booking().keys, 'extraChargesList', 'notes', 'workerId'});
    });

    test('a booking that ended is not assigned', () async {
      for (final status in [ORDER_STATUS_CANCELLED, ORDER_STATUS_REJECTED, ORDER_STATUS_COMPLETED]) {
        await seed(booking(status: status));
        await expectLater(assign(), throwsA(isA<BookingClosedException>()));
        expect((await read('$PROVIDER_ORDER/b1'))['status'], status);
      }
    });
  });

  testWidgets('a form whose late answer says done closes, also under another route', (tester) async {
    ModalRoute<dynamic>? form;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (context) {
            form = ModalRoute.of(context);
            return const Text('form');
          })),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    CommonUI.closeIfOpen(form);
    await tester.pumpAndSettle();
    expect(find.text('form'), findsNothing);
    CommonUI.closeIfOpen(form);
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget, reason: 'closed already: the page under it stays');

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    showDialog<void>(context: tester.element(find.text('form')), builder: (_) => const Text('not confirmed'));
    await tester.pumpAndSettle();
    CommonUI.closeIfOpen(form);
    await tester.pumpAndSettle();
    expect(find.text('not confirmed'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    expect(find.text('form'), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  test('a stopped clock is not moved by a later attempt; an ended booking is refused', () async {
    final Timestamp first = Timestamp.fromDate(DateTime(2026, 12, 2, 12));
    Future<void> stop(Timestamp end, num quantity) => FireStoreUtils.changeBooking('b1', {'endTime': end, 'quantity': quantity},
        scope: 'stop:b1', done: (stored) => stored['endTime'] != null, check: GuardCheck('$PROVIDER_ORDER/b1', field: 'endTime', values: ['$end']));
    await seed(booking(status: 'Order Ongoing', unit: 'Hourly'));
    await stop(first, 2);
    await stop(Timestamp.fromDate(DateTime(2026, 12, 2, 15)), 5);
    expect((await read('$PROVIDER_ORDER/b1'))['endTime'], first);
    expect((await read('$PROVIDER_ORDER/b1'))['quantity'], 2);
    await seed(booking(status: 'Order Cancelled', unit: 'Hourly'));
    await expectLater(stop(first, 2), throwsA(isA<BookingClosedException>()));
  });

  testWidgets("a booking's buttons take no tap while an action is under way on it", (tester) async {
    int taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Column(children: [
        BookingBusy(orderId: 'b1', child: TextButton(onPressed: () => taps++, child: const Text('mine'))),
        BookingBusy(orderId: 'b2', child: TextButton(onPressed: () => taps += 10, child: const Text('other'))),
      ]),
    ));
    BookingActions.busy.value = {'b1'};
    addTearDown(() => BookingActions.busy.value = const {});
    await tester.pump();
    await tester.tap(find.text('mine'), warnIfMissed: false);
    await tester.tap(find.text('other'));
    expect(taps, 10);
    BookingActions.busy.value = const {};
    await tester.pump();
    await tester.tap(find.text('mine'));
    expect(taps, 11);
  });
}
