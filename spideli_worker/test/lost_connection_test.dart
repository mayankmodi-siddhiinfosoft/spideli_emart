import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spideliworker/constant/constants.dart';
import 'package:spideliworker/model/onprovider_order_model.dart';
import 'package:spideliworker/services/firebase_helper.dart';
import 'package:spideliworker/services/task_job_service.dart';
import 'package:spideliworker/ui/booking_list/job_actions.dart';
import 'package:spideliworker/utils/booking_settlement.dart';
import 'package:spideliworker/utils/task_job_rules.dart';
import 'package:spideliworker/utils/transaction_guard.dart';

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

/// Spec F27 in the Worker app: nothing is sent offline, an unanswered request is
/// never "failed", and a retry never credits or adds twice.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Db db;
  bool online = true;

  Map<String, dynamic> booking({String status = 'Order Ongoing', Map<String, dynamic> extra = const {}}) => {
        'id': 'b1',
        'sectionId': 's1',
        'status': status,
        'createdAt': Timestamp.fromDate(DateTime(2026, 11, 2)),
        'quantity': 2,
        'provider': {'title': 'Painting', 'price': '100', 'disPrice': '0', 'priceUnit': 'Hourly', 'author': 'p1', 'reviewsCount': 0, 'reviewsSum': 0},
        'author': {'id': 'c1'},
        'authorID': 'c1',
        'workerId': 'w1',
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
    TransactionGuard.uid = () => 'w1';
    online = true;
    NetworkMonitor.probe = () async => online;
    NetworkMonitor.offline.value = false;
    await db.collection(USERS).doc('p1').set({'id': 'p1', 'wallet_amount': 1000});
  });
  tearDown(() {
    TransactionGuard.db = () => FirebaseFirestore.instance;
    NetworkMonitor.offline.value = false;
  });

  group('Complete', () {
    test("the status, the proof and the provider's credit in one go", () async {
      final order = await seed(booking(extra: const {'completionPhotos': ['a']}));
      final bool first = await FireStoreUtils.completeBooking(order, proof: {'completionPhotos': FieldValue.arrayUnion(['b']), 'completionSignature': 'sig'});
      expect(first, isTrue);
      final stored = await read('$PROVIDER_ORDER/b1');
      expect(stored['status'], ORDER_STATUS_COMPLETED);
      expect(stored['providerCredited'], isTrue);
      expect(stored['completionPhotos'], ['a', 'b']);
      expect(stored['completionSignature'], 'sig');
      expect(await balance('p1'), closeTo(1180, 0.001));
    });

    test('offline: nothing is sent', () async {
      final order = await seed(booking());
      online = false;
      await expectLater(FireStoreUtils.completeBooking(order), throwsA(isA<OfflineException>()));
      expect((await read('$PROVIDER_ORDER/b1'))['status'], 'Order Ongoing');
      expect(await balance('p1'), 1000);
    });

    test('never arrived: neither completed nor credited', () async {
      final order = await seed(booking());
      db.neverArrives = true;
      await expectLater(FireStoreUtils.completeBooking(order), throwsA(isA<UnconfirmedException>()));
      expect((await read('$PROVIDER_ORDER/b1'))['status'], 'Order Ongoing');
      expect(await balance('p1'), 1000);
    });

    test('the answer lost, a retry credits nothing more', () async {
      final order = await seed(booking());
      connectionLost();
      await expectLater(FireStoreUtils.completeBooking(order), throwsA(isA<UnconfirmedException>()));
      connectionBack();
      await FireStoreUtils.completeBooking(order);
      expect(await balance('p1'), closeTo(1180, 0.001));
      expect(TransactionGuard.pending, isEmpty);
    });

    test('completed before with its credit lost: it is paid now', () async {
      expect(await FireStoreUtils.completeBooking(await seed(booking(status: 'Order Completed'))), isFalse);
      expect(await balance('p1'), closeTo(1180, 0.001));
    });

    test('its credit refused: completed, and the credit goes on its own', () async {
      final order = await seed(booking());
      db.refused = {1};
      expect(await FireStoreUtils.completeBooking(order, proof: const {'completionSignature': 'sig'}), isTrue);
      expect((await read('$PROVIDER_ORDER/b1'))['status'], ORDER_STATUS_COMPLETED);
      expect((await read('$PROVIDER_ORDER/b1'))['completionSignature'], 'sig');
      expect(await balance('p1'), closeTo(1180, 0.001));
    });

    test('its credit refused again: completed all the same, not marked as credited', () async {
      final order = await seed(booking());
      db.refused = {1, 3};
      await FireStoreUtils.completeBooking(order);
      expect((await read('$PROVIDER_ORDER/b1'))['status'], ORDER_STATUS_COMPLETED);
      expect((await read('$PROVIDER_ORDER/b1')).containsKey('providerCredited'), isFalse);
      expect(await balance('p1'), 1000);
    });

    test('tasks to pay since the screen was read: refused', () async {
      final order = await seed(booking(extra: const {TaskJob.hasTasks: true, TaskJob.tasksTotal: 100.0, TaskJob.tasksPaid: 100.0}));
      await db.collection(PROVIDER_ORDER).doc('b1').update({TaskJob.tasksTotal: 300.0});
      await expectLater(FireStoreUtils.completeBooking(order), throwsA(isA<BookingNotReadyException>()));
      expect((await read('$PROVIDER_ORDER/b1'))['status'], 'Order Ongoing');
    });

    test('cancelled: refused', () async {
      await expectLater(FireStoreUtils.completeBooking(await seed(booking(status: 'Order Cancelled'))), throwsA(isA<BookingClosedException>()));
      expect(await balance('p1'), 1000);
    });
  });

  test('the referral is paid once, with the id of the Provider app', () async {
    await db.collection(sections).doc('s1').set({'referralAmount': '25'});
    await db.collection(REFERRAL).doc('c1').set({'id': 'c1', 'referralBy': 'r1'});
    await db.collection(USERS).doc('r1').set({'id': 'r1', 'wallet_amount': 5});
    final order = await seed(booking());
    await FireStoreUtils.updateReferralAmount(order);
    await FireStoreUtils.updateReferralAmount(order);
    expect(await balance('r1'), 30);
    final row = await read('$WALLET/referral_ondemand_b1');
    expect(row['amount'], 25);
    expect(row['payment_method'], 'wallet', reason: "this app's own");
    expect(row['note'], 'Referral Amount');
    expect((await db.collection(WALLET).get()).docs, hasLength(1));
  });

  test('an extra charge whose answer was lost is not added twice', () async {
    await seed(booking());
    connectionLost();
    await expectLater(FireStoreUtils.addExtraCharge('b1', amount: 40, description: 'Cable'), throwsA(isA<UnconfirmedException>()));
    connectionBack();
    await FireStoreUtils.addExtraCharge('b1', amount: 40, description: 'Cable');
    final List charges = (await read('$PROVIDER_ORDER/b1'))['extraChargesList'] as List;
    expect(charges, hasLength(1));
    expect(charges.single.keys.toSet(), {'amount', 'description', 'addedAt', 'paid'}, reason: 'the shape the other apps read');
  });

  test('another charge added meanwhile does not hide it', () async {
    await seed(booking());
    connectionLost();
    await expectLater(FireStoreUtils.addExtraCharge('b1', amount: 40, description: 'Cable'), throwsA(isA<UnconfirmedException>()));
    connectionBack();
    final ExtraCharge paint = ExtraCharge(amount: 60, description: 'Paint', addedAt: Timestamp.now());
    await db.collection(PROVIDER_ORDER).doc('b1').update(ExtraCharge.addOnce(await read('$PROVIDER_ORDER/b1'), paint, '${paint.addedAt!.microsecondsSinceEpoch}'));
    await TransactionGuard.settlePending();
    expect(TransactionGuard.pending, isEmpty);
    expect(AttemptIds.open('extra:b1:40.0:Cable'), isNull, reason: 'it went through');
  });

  test('a charge sent again with another amount, the first found done: said, not added', () async {
    await seed(booking());
    connectionLost();
    int late = 0;
    await expectLater(FireStoreUtils.addExtraCharge('b1', amount: 40, description: 'Cable', onLate: (_) => late++), throwsA(isA<UnconfirmedException>()));
    connectionBack();
    await expectLater(FireStoreUtils.addExtraCharge('b1', amount: 50, description: 'Cable'), throwsA(isA<AlreadyDoneException>()));
    expect(late, 1);
    expect(((await read('$PROVIDER_ORDER/b1'))['extraChargesList'] as List), hasLength(1));
  });

  test('a stopped clock is not moved by a later attempt; an ended job is refused', () async {
    final Timestamp first = Timestamp.fromDate(DateTime(2026, 12, 2, 12));
    Future<void> stop(Timestamp end, num quantity) => FireStoreUtils.changeBooking('b1', {'endTime': end, 'quantity': quantity},
        scope: 'stop:b1', done: (stored) => stored['endTime'] != null, check: GuardCheck('$PROVIDER_ORDER/b1', field: 'endTime', values: ['$end']));
    await seed(booking());
    await stop(first, 2);
    await stop(Timestamp.fromDate(DateTime(2026, 12, 2, 15)), 5);
    expect((await read('$PROVIDER_ORDER/b1'))['endTime'], first);
    expect((await read('$PROVIDER_ORDER/b1'))['quantity'], 2);
    await seed(booking(status: 'Order Cancelled'));
    await expectLater(stop(first, 2), throwsA(isA<BookingClosedException>()));
  });

  test("a task marked done whose answer was lost is counted once", () async {
    await seed(booking(extra: const {TaskJob.hasTasks: true, TaskJob.tasksTotal: 100.0, TaskJob.tasksCount: 1, TaskJob.tasksDone: 0}));
    await db.collection(PROVIDER_ORDER).doc('b1').collection(TaskJob.tasks).doc('a').set(const BookingTask(id: 'a', title: 'Walls', price: 100).toJson());
    Future<void> done() => TaskJobService.setStatus(bookingId: 'b1', taskId: 'a', status: BookingTask.done, by: 'w1');
    connectionLost();
    await expectLater(done(), throwsA(isA<UnconfirmedException>()));
    connectionBack();
    await done();
    expect((await read('$PROVIDER_ORDER/b1'))[TaskJob.tasksDone], 1);
  });

  testWidgets("a job's buttons take no tap while an action is under way on it", (tester) async {
    int taps = 0;
    await tester.pumpWidget(MaterialApp(home: JobBusy(orderId: 'b1', child: TextButton(onPressed: () => taps++, child: const Text('mine')))));
    JobActions.busy.value = {'b1'};
    addTearDown(() => JobActions.busy.value = const {});
    await tester.pump();
    await tester.tap(find.text('mine'), warnIfMissed: false);
    expect(taps, 0);
    JobActions.busy.value = const {};
    await tester.pump();
    await tester.tap(find.text('mine'));
    expect(taps, 1);
  });
}
