import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Spec F27: offline, unanswered and refused are three different things, and
/// nothing is ever paid twice.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeFirebaseFirestore db;
  late DateTime now;
  bool online = true;

  setUpAll(FakeFirebaseFirestore.new);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TransactionGuard.reset();
    db = FakeFirebaseFirestore();
    now = DateTime(2026, 12, 2, 10);
    online = true;
    TransactionGuard.db = () => db;
    TransactionGuard.now = () => now;
    TransactionGuard.uid = () => 'u1';
    NetworkMonitor.probe = () async => online;
    NetworkMonitor.offline.value = false;
  });

  const limit = Duration(milliseconds: 50);
  Future<String> pay(Future<String> Function() send, {Duration within = limit, String id = 'tx1', List<GuardCheck>? checks, String scope = 'pay'}) => TransactionGuard.run<String>(send,
      scope: scope, id: id, label: 'Payment', limit: within, checks: checks ?? [GuardCheck('ledger/$id')], readBack: () => 'read back');

  test('offline: nothing is sent, nothing stays pending', () async {
    online = false;
    bool sent = false;
    await expectLater(pay(() async {
      sent = true;
      return 'ok';
    }), throwsA(isA<OfflineException>()));
    expect(sent, isFalse);
    expect(TransactionGuard.pending, isEmpty);
    expect(NetworkMonitor.offline.value, isTrue);
  });

  test('a normal answer leaves nothing pending and closes the attempt', () async {
    AttemptIds.of('pay', () => 'tx1');
    expect(await pay(() async => 'ok'), 'ok');
    expect(TransactionGuard.pending, isEmpty);
    expect(AttemptIds.open('pay'), isNull);
  });

  test('no answer in time: not a failure, pending, with the same id', () async {
    AttemptIds.of('pay', () => 'tx1');
    await expectLater(pay(() => Completer<String>().future), throwsA(isA<UnconfirmedException>()));
    expect(TransactionGuard.pendingOf('pay')?.id, 'tx1');
    expect(AttemptIds.of('pay', () => 'other'), 'tx1');
    // On the device too.
    final stored = jsonDecode((await SharedPreferences.getInstance()).getString(TransactionGuard.storeKey)!);
    expect(stored, hasLength(1));
  });

  test('no answer, but the document is there: it went through', () async {
    await db.doc('ledger/tx1').set({'a': 1});
    expect(await pay(() => Completer<String>().future), 'read back');
    expect(TransactionGuard.pending, isEmpty);
  });

  test('tapping again before the deadline sends nothing', () async {
    await expectLater(pay(() => Completer<String>().future), throwsA(isA<UnconfirmedException>()));
    int sent = 0;
    await expectLater(pay(() async {
      sent++;
      return 'ok';
    }), throwsA(isA<UnconfirmedException>()));
    expect(sent, 0);
  });

  test('tapping again after the deadline sends the same id once', () async {
    await expectLater(pay(() => Completer<String>().future), throwsA(isA<UnconfirmedException>()));
    now = now.add(const Duration(minutes: 2));
    expect(await pay(() async => 'ok'), 'ok');
    expect(TransactionGuard.pending, isEmpty);
  });

  test('tapping again when the first went through is told its result', () async {
    await expectLater(pay(() => Completer<String>().future), throwsA(isA<UnconfirmedException>()));
    await db.doc('ledger/tx1').set({'a': 1});
    int sent = 0;
    expect(
        await pay(() async {
          sent++;
          return 'ok';
        }),
        'read back');
    expect(sent, 0);
  });

  test('a second tap while sending is refused', () async {
    final c = Completer<String>();
    final first = pay(() => c.future);
    await expectLater(pay(() async => 'twice'), throwsA(isA<TransactionBusyException>()));
    c.complete('once');
    expect(await first, 'once');
  });

  test('a refusal is the reason given and allows another attempt', () async {
    await expectLater(pay(() async => throw StateError('insufficient')), throwsStateError);
    expect(TransactionGuard.pending, isEmpty);
    expect(await pay(() async => 'ok'), 'ok');
  });

  test('a rule that refuses what an earlier attempt wrote is a success', () async {
    await db.doc('ledger/tx1').set({'a': 1});
    expect(await pay(() async => throw FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied')), 'read back');
  });

  test('a lost connection is unconfirmed, not a failure', () async {
    for (final code in ['unavailable', 'deadline-exceeded', 'unknown']) {
      TransactionGuard.reset();
      await expectLater(pay(() async => throw FirebaseException(plugin: 'cloud_firestore', code: code)), throwsA(isA<UnconfirmedException>()), reason: code);
      expect(TransactionGuard.pending, hasLength(1));
    }
  });

  test('the database does not answer before sending: nothing is sent, nothing stays pending', () async {
    TransactionGuard.reachLimit = const Duration(milliseconds: 100);
    addTearDown(() => TransactionGuard.reachLimit = const Duration(seconds: 10));
    final slow = _SlowReads(db, () => throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'));
    TransactionGuard.db = () => slow;
    int sent = 0;
    await expectLater(
        pay(() async {
          sent++;
          return 'ok';
        }),
        throwsA(isA<OfflineException>()));
    expect(sent, 0);
    expect(TransactionGuard.pending, isEmpty);
  });

  test('it is waited for: a client that was still reconnecting sends then', () async {
    int reads = 0;
    final slow = _SlowReads(db, () {
      if (++reads < 2) throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
    });
    TransactionGuard.db = () => slow;
    expect(await pay(() async => 'ok'), 'ok');
    expect(reads, greaterThan(1));
  });

  test('an ordinary success or refusal is told once, by the caller', () async {
    final results = <bool>[];
    TransactionGuard.settled['pay'] = (p, done) => results.add(done);
    int late = 0;
    Future<void> send(Future<void> Function() f) =>
        TransactionGuard.run<void>(f, scope: 'pay', id: 'x', label: 'Payment', checks: const [GuardCheck('ledger/x')], onLate: () => late++);
    await send(() async {});
    await expectLater(send(() async => throw StateError('no')), throwsStateError);
    await pumpEventQueue();
    expect(late, 0);
    expect(results, isEmpty);
  });

  test('an answer that comes while the server is asked is the answer', () async {
    final results = <bool>[];
    TransactionGuard.settled['pay'] = (p, done) => results.add(done);
    final c = Completer<String>();
    int reads = 0;
    // The first read only finds the database reachable.
    final slow = _SlowReads(db, () {
      if (++reads == 2) c.complete('in time');
    });
    TransactionGuard.db = () => slow;
    expect(await pay(() => c.future), 'in time');
    await pumpEventQueue();
    expect(results, isEmpty);
    expect(TransactionGuard.pending, isEmpty);
  });

  test("another account's late success still closes its ids", () async {
    AttemptIds.of('pay', () => 'tx1');
    final c = Completer<String>();
    await expectLater(pay(() => c.future), throwsA(isA<UnconfirmedException>()));
    TransactionGuard.uid = () => 'u2';
    c.complete('ok');
    await pumpEventQueue();
    TransactionGuard.uid = () => 'u1';
    expect(AttemptIds.open('pay'), isNull);
  });

  test('a late answer settles it', () async {
    final results = <bool>[];
    TransactionGuard.settled['pay'] = (p, done) => results.add(done);
    final c = Completer<String>();
    await expectLater(pay(() => c.future), throwsA(isA<UnconfirmedException>()));
    c.complete('late');
    await pumpEventQueue();
    expect(results, [true]);
    expect(TransactionGuard.pending, isEmpty);
  });

  test('a late refusal settles it as not done', () async {
    final results = <bool>[];
    TransactionGuard.settled['pay'] = (p, done) => results.add(done);
    final c = Completer<String>();
    await expectLater(pay(() => c.future), throwsA(isA<UnconfirmedException>()));
    c.completeError(StateError('insufficient'));
    await pumpEventQueue();
    expect(results, [false]);
    expect(TransactionGuard.pending, isEmpty);
  });

  test('killed and restarted: the pending one is looked for', () async {
    AttemptIds.of('pay', () => 'tx1');
    await expectLater(pay(() => Completer<String>().future), throwsA(isA<UnconfirmedException>()));
    await pumpEventQueue();
    TransactionGuard.reset();
    await TransactionGuard.load();
    expect(TransactionGuard.pendingOf('pay')?.id, 'tx1');
    expect(AttemptIds.open('pay'), 'tx1');

    // Not there yet, and it may still arrive.
    await TransactionGuard.settlePending();
    expect(TransactionGuard.pending, hasLength(1));
    // There.
    await db.doc('ledger/tx1').set({'a': 1});
    await TransactionGuard.settlePending();
    expect(TransactionGuard.pending, isEmpty);
    expect(AttemptIds.open('pay'), isNull);
  });

  test('never arrived: forgotten after the deadline, the id is kept for the retry', () async {
    AttemptIds.of('pay', () => 'tx1');
    final results = <bool>[];
    TransactionGuard.settled['pay'] = (p, done) => results.add(done);
    await expectLater(pay(() => Completer<String>().future), throwsA(isA<UnconfirmedException>()));
    now = now.add(const Duration(minutes: 2));
    await TransactionGuard.settlePending();
    expect(results, [false]);
    expect(AttemptIds.open('pay'), 'tx1');
  });

  test('the follow-up of a late success runs, and its ids are closed', () async {
    AttemptIds.of('cart', () => 'o1');
    AttemptIds.of('cart#wallet', () => 'w1');
    AttemptIds.of('cart2', () => 'other');
    int late = 0;
    final c = Completer<void>();
    await expectLater(
        TransactionGuard.run<void>(() => c.future, scope: 'cart', id: 'o1', label: 'Order', limit: limit, onLate: () => late++), throwsA(isA<UnconfirmedException>()));
    c.complete();
    await pumpEventQueue();
    expect(late, 1);
    expect([AttemptIds.open('cart'), AttemptIds.open('cart#wallet'), AttemptIds.open('cart2')], [null, null, 'other']);
  });

  test('a step after a success never throws nor waits for ever', () async {
    await TransactionGuard.after(() => Completer<void>().future, limit: limit);
    await TransactionGuard.after(() async => throw StateError('x'));
  });

  test("another account's pending transaction is left alone", () async {
    await expectLater(pay(() => Completer<String>().future), throwsA(isA<UnconfirmedException>()));
    await db.doc('ledger/tx1').set({'a': 1});
    TransactionGuard.uid = () => 'u2';
    await TransactionGuard.settlePending();
    expect(TransactionGuard.pending, isEmpty);
    TransactionGuard.uid = () => 'u1';
    expect(TransactionGuard.pending, hasLength(1));
  });

  test('a check on a field needs its value', () async {
    const check = GuardCheck('rides/r', field: 'paymentStatus', values: ['true']);
    await db.doc('rides/r').set({'paymentStatus': false});
    await expectLater(pay(() => Completer<String>().future, checks: [check]), throwsA(isA<UnconfirmedException>()));
    await db.doc('rides/r').set({'paymentStatus': true});
    await TransactionGuard.settlePending();
    expect(TransactionGuard.pending, isEmpty);
  });

  test('attempt ids: the same until done, a new one after, per user', () {
    int n = 0;
    String make() => 'id${++n}';
    expect(AttemptIds.of('a', make), 'id1');
    expect(AttemptIds.of('a', make), 'id1');
    TransactionGuard.uid = () => 'u2';
    expect(AttemptIds.of('a', make), 'id2');
    TransactionGuard.uid = () => 'u1';
    AttemptIds.done('a');
    expect(AttemptIds.of('a', make), 'id3');
  });

  group('a payment the gateway took', () {
    List<GuardWrite> writes() => [
      const GuardWrite.update('users/u1', {}, increments: {'wallet_amount': 500}),
      GuardWrite.set('wallet/w1', {'id': 'w1', 'date': Timestamp(100, 5), 'place': const GeoPoint(1, 2), 'lines': [
        {'at': Timestamp(1, 0)}
      ], 'createdAt': FieldValue.serverTimestamp()}),
    ];
    Future<void> record() => TransactionGuard.record(scope: 'topup', id: 'w1', label: 'Wallet top-up', guard: 'wallet/w1', writes: writes());

    test('is saved once, even when asked twice', () async {
      await db.doc('users/u1').set({'wallet_amount': 100, 'name': 'A'});
      AttemptIds.of('topup', () => 'w1');
      await record();
      await record();
      expect((await db.doc('users/u1').get()).data(), {'wallet_amount': 600, 'name': 'A'});
      expect(AttemptIds.open('topup'), isNull);
    });

    test('survives the app being killed offline and is saved later, once', () async {
      // Kept on the device as it was.
      final p = PendingTransaction(
          scope: 'topup|w1', id: 'w1', uid: 'u1', label: 'Wallet top-up', startedAt: now, limit: limit, checks: const [GuardCheck('wallet/w1')], writes: writes());
      SharedPreferences.setMockInitialValues({TransactionGuard.storeKey: jsonEncode([p.toJson()])});
      await db.doc('users/u1').set({'wallet_amount': 100});
      await TransactionGuard.load();
      await TransactionGuard.settlePending();
      await TransactionGuard.settlePending();
      expect((await db.doc('users/u1').get())['wallet_amount'], 600);
      final w = (await db.doc('wallet/w1').get()).data()!;
      expect(w['date'], Timestamp(100, 5));
      expect(w['place'], const GeoPoint(1, 2));
      expect(w['lines'], [
        {'at': Timestamp(1, 0)}
      ]);
      expect(w['createdAt'], isNotNull);
      expect(TransactionGuard.pending, isEmpty);
    });

    test('that the server refuses is kept, and never asks to pay again', () async {
      final refusing = _Refusing();
      TransactionGuard.db = () => refusing;
      await expectLater(record(), throwsA(isA<FirebaseException>()));
      expect(TransactionGuard.pending, hasLength(1));
      TransactionGuard.db = () => db;
      await db.doc('users/u1').set({'wallet_amount': 0});
      await TransactionGuard.settlePending();
      expect((await db.doc('users/u1').get())['wallet_amount'], 500);
    });

    test('adds to a balance stored as text', () async {
      await db.doc('users/u1').set({'wallet_amount': ' 100 '});
      await record();
      expect((await db.doc('users/u1').get())['wallet_amount'], 600);
    });

    test('is saved when the rules refuse to read an account it adds to', () async {
      await db.doc('users/u1').set({'wallet_amount': 100});
      final guarded = _NoReads(db);
      TransactionGuard.db = () => guarded;
      await record();
      expect(guarded.attempts, 4);
      expect((await db.doc('users/u1').get())['wallet_amount'], 600);
    });

    test('is kept even when saving it says it is busy', () async {
      await expectLater(
          TransactionGuard.run<void>(() async => throw const TransactionBusyException(),
              scope: 'x', id: 'x', label: 'Payment', checks: const [GuardCheck('wallet/w9')], writes: writes(), precheck: false),
          throwsA(isA<TransactionBusyException>()));
      expect(TransactionGuard.pending, hasLength(1));
    });

    test('of a booking that exists already marks it paid, once', () async {
      await db.doc('rides/r1').set({'status': 'done', 'paymentStatus': false});
      await db.doc('users/u1').set({'points': 0});
      Future<void> payRide() => TransactionGuard.record(
          scope: 'ride:r1',
          id: 'r1',
          label: 'Ride',
          check: const GuardCheck('rides/r1', field: 'paymentStatus', values: ['true']),
          writes: const [
            GuardWrite.update('rides/r1', {'paymentStatus': true}),
            GuardWrite.update('users/u1', {}, increments: {'points': 1}),
          ]);
      await payRide();
      await payRide();
      expect((await db.doc('rides/r1').get()).data(), {'status': 'done', 'paymentStatus': true});
      expect((await db.doc('users/u1').get())['points'], 1);
    });

    test('told as paid when there is no answer', () {
      expect(TransactionGuard.messageOf(const UnconfirmedException(paid: true)), TransactionGuard.paidMessage);
      expect(TransactionGuard.messageOf(const UnconfirmedException()), TransactionGuard.unconfirmedMessage);
      expect(TransactionGuard.messageOf(const OfflineException()), TransactionGuard.offlineMessage);
      expect(TransactionGuard.messageOf(StateError('x')), isNull);
    });
  });

  testWidgets('the banner shows while offline and goes when back', (tester) async {
    online = false;
    await tester.pumpWidget(const MaterialApp(home: OfflineBanner(child: Text('app'))));
    await tester.pump();
    await tester.pump();
    expect(find.text('You are offline.'), findsOneWidget);
    expect(find.text('app'), findsOneWidget);
    online = true;
    await tester.pump(const Duration(seconds: 11));
    await tester.pump();
    expect(find.text('You are offline.'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('going back during a transaction ends the spinner and is known', (tester) async {
    final c = Completer<String>();
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(navigatorKey: nav, navigatorObservers: [TransactionGuard.observer], home: const Text('home')));
    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Text('pay')));
    await tester.pumpAndSettle();
    final int mark = TransactionGuard.mark();
    final done = pay(() => c.future, within: const Duration(seconds: 30));
    await tester.pump();
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(TransactionGuard.leftSince(mark), isTrue);
    c.complete('ok');
    expect(await done, 'ok');
  });
}

class _Refusing extends FakeFirebaseFirestore {
  @override
  Future<T> runTransaction<T>(TransactionHandler<T> transactionHandler, {Duration timeout = const Duration(seconds: 30), int maxAttempts = 5}) async =>
      throw FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied');
}

/// Refuses every transaction that reads.
class _NoReads extends Fake implements FirebaseFirestore {
  _NoReads(this.real);

  final FakeFirebaseFirestore real;
  int attempts = 0;

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => real.doc(path);

  @override
  Future<T> runTransaction<T>(TransactionHandler<T> transactionHandler, {Duration timeout = const Duration(seconds: 30), int maxAttempts = 5}) async {
    if (++attempts < 4) throw FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied');
    final T r = await real.runTransaction(transactionHandler);
    await pumpEventQueue();
    return r;
  }
}

/// Runs [onRead] when the proof is read.
class _SlowReads extends Fake implements FirebaseFirestore {
  _SlowReads(this.real, this.onRead);

  final FakeFirebaseFirestore real;
  final void Function() onRead;

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) {
    onRead();
    return real.doc(path);
  }
}
