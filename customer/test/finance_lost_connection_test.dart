// Spec F27 in Spideli Finance: a retry finds its own request, a payment a
// gateway has taken is never lost, and a website checkout is never paid twice
// nor answered by another one.
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/screen_ui/finance/finance_ui.dart';
import 'package:customer/service/finance_group_service.dart';
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/service/finance_payment_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/finance_website_checkouts.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeFirebaseFirestore db;
  late DateTime now;
  bool unreadable = false;

  setUpAll(FakeFirebaseFirestore.new);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TransactionGuard.reset();
    db = FakeFirebaseFirestore();
    now = DateTime(2026, 12, 2, 10);
    unreadable = false;
    TransactionGuard.db = () => unreadable ? throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable') : db;
    TransactionGuard.now = () => now;
    TransactionGuard.uid = () => 'u1';
    FinanceService.debugUid = 'u1';
    FinancePaymentService.debugDb = db;
    FinancePaymentService.onScreen.clear();
    NetworkMonitor.probe = () async => true;
  });

  tearDown(() {
    FinanceService.debugUid = null;
    FinancePaymentService.debugDb = null;
  });

  group('the steps of the screens', () {
    // Before anything else of this file: the counter of the steps is new, as
    // when the app has just started.
    testWidgets('a step an earlier run of the app left pending does not stop this one', (tester) async {
      EasyLoading.instance.animationDuration = Duration.zero;
      addTearDown(Get.reset);
      final left = PendingTransaction(scope: 'financeStep:0', id: '', uid: 'u1', label: 'Request', startedAt: now, limit: FinanceUi.stepLimit);
      SharedPreferences.setMockInitialValues({TransactionGuard.storeKey: jsonEncode([left.toJson()])});
      await tester.pumpWidget(GetMaterialApp(builder: EasyLoading.init(), home: const Scaffold()));
      int ran = 0;
      bool? ok;
      await tester.runAsync(() async => ok = await FinanceUi.run(() async => ran++));
      await tester.pump(const Duration(milliseconds: 50));
      expect((ran, ok), (1, true));
      expect(TransactionGuard.pending.map((p) => p.scope), ['financeStep:0'], reason: 'its own, kept until its time');
    });
  });

  group('the request keys', () {
    const intent = 'card.withdraw:c1:500';
    List<GuardCheck> checks(String key) => [GuardCheck('card_funding_requests/$key')];

    /// Sends the request: found when it is there already, else written once.
    Future<String> send(String key) async {
      final ref = db.doc('card_funding_requests/$key');
      if ((await ref.get()).exists) return 'found $key';
      await ref.set({'id': key});
      return 'written $key';
    }

    test('Try again in the open sheet finds the first try, though the guard settled it meanwhile', () async {
      final keys = <String, String>{};
      Future<String> first(String key) async {
        await send(key);
        unreadable = true;
        throw const FinanceException('network');
      }

      await expectLater(FinanceRequestKeys.holding(keys, () => FinanceRequestKeys.run(intent, first, checks: checks)), throwsA(isA<UnconfirmedException>()));
      final String key = keys[intent]!;
      unreadable = false;
      await TransactionGuard.settlePending();
      expect(TransactionGuard.pending, isEmpty);
      expect(AttemptIds.open(FinanceRequestKeys.scopeOf(intent)), isNull, reason: 'settled: the key is closed');

      expect(await FinanceRequestKeys.holding(keys, () => FinanceRequestKeys.run(intent, send, checks: checks)), 'found $key');
      expect((await db.collection('card_funding_requests').get()).docs, hasLength(1), reason: 'sent once');
      expect(keys, isEmpty, reason: 'answered: the next one is new');

      expect(await FinanceRequestKeys.run(intent, send, checks: checks), startsWith('written'));
      expect((await db.collection('card_funding_requests').get()).docs, hasLength(2));
    });

    test('a request still pending keeps its key, even when its own was dropped', () async {
      Future<String> lost(String key) async => throw const FinanceException('network');
      await expectLater(FinanceRequestKeys.run(intent, lost, checks: checks), throwsA(isA<UnconfirmedException>()));
      final String key = TransactionGuard.pending.single.id;
      AttemptIds.done(FinanceRequestKeys.scopeOf(intent));
      expect(FinanceRequestKeys.of(intent), key);
    });

    test('no gateway opens while a request of the same thing waits, nor when it went through', () async {
      Future<String> lost(String key) async {
        await send(key);
        unreadable = true;
        throw const FinanceException('network');
      }

      await FinanceRequestKeys.requireSettled('card.withdraw:c1');
      await expectLater(FinanceRequestKeys.run(intent, lost, checks: checks), throwsA(isA<UnconfirmedException>()));
      await expectLater(FinanceRequestKeys.requireSettled('card.withdraw:c1'), throwsA(isA<UnconfirmedException>()));
      await FinanceRequestKeys.requireSettled('card.withdraw:c2');
      unreadable = false;
      await expectLater(FinanceRequestKeys.requireSettled('card.withdraw:c1'), throwsA(isA<AlreadyDoneException>()));
      await FinanceRequestKeys.requireSettled('card.withdraw:c1');
    });
  });

  group('a payment a gateway has taken', () {
    const card = FinanceFunding.gateway('stripe', 'pi_1');
    const before = (regionId: 'yde', walletId: 'wallet_u1_XAF', walletExists: true);

    setUp(() async {
      await db.doc('financial_accounts/wallet_u1_XAF').set({'id': 'wallet_u1_XAF', 'userId': 'u1', 'kind': 'wallet', 'currency': 'XAF', 'status': 'active', 'balance': 1000});
      await db.doc('financial_accounts/platform_XAF').set({'id': 'platform_XAF', 'kind': 'platform', 'currency': 'XAF', 'status': 'active', 'balance': 0});
    });

    Future<Map<String, dynamic>> read(String path) async {
      await pumpEventQueue();
      return (await db.doc(path).get()).data() ?? const {};
    }

    Future<int> balance() async => (await read('financial_accounts/wallet_u1_XAF'))['balance'] as int;

    Future<Map<String, dynamic>> record(Future<Map<String, dynamic>> Function() submit) =>
        FinancePaymentService.recordCharged(funding: card, amount: 500, currency: 'XAF', before: before, submit: submit);

    test('the operation recorded it: nothing more', () async {
      final r = await record(() async {
        await db.doc('payment_receipts/stripe_pi_1').set({'userId': 'u1'});
        return {'status': 'succeeded', 'reference': 'R1'};
      });
      expect((r['reference'], r['instructions']), ('R1', null));
      expect(await balance(), 1000);
      expect(TransactionGuard.pending, isEmpty);
    });

    test('done without it (made by an earlier payment): the money goes to the wallet, and is said so', () async {
      final r = await record(() async => {'status': 'succeeded', 'reference': 'R0'});
      expect(r['instructions'], isNotNull);
      expect(await balance(), 1500);
      final op = await read('wallet_operations/stripe_pi_1');
      expect((op['userId'], op['amount'], op['regionId']), ('u1', 500, 'yde'));
      expect((await read('payment_receipts/stripe_pi_1'))['amount'], 500);
      expect(TransactionGuard.pending, isEmpty);
    });

    test('not recorded: kept, saved to the wallet once, which then pays the operation', () async {
      await expectLater(record(() async => throw const FinanceException('network')), throwsA(isA<UnconfirmedException>().having((e) => e.paid, 'paid', isTrue)));
      expect(TransactionGuard.pending.single.paid, isTrue);
      Future<Map<String, dynamic>?> stored(String path) async => (await db.doc(path).get()).data();
      expect((await FinancePaymentService.payerOf(card, stored)).isGateway, isTrue);
      await TransactionGuard.settlePending();
      await TransactionGuard.settlePending();
      expect(await balance(), 1500);
      expect((await db.collection('ledger_transactions').get()).docs, hasLength(1));
      expect(TransactionGuard.pending, isEmpty);
      expect(await FinancePaymentService.savedToWallet('stripe_pi_1'), isTrue);
      expect((await FinancePaymentService.payerOf(card, stored)).isWallet, isTrue);
    });

    test('refused: kept too', () async {
      await expectLater(record(() async => throw const FinanceException('state_changed')), throwsA(isA<FinanceException>()));
      expect(TransactionGuard.pending.single.paid, isTrue);
    });
  });

  group('a website checkout', () {
    int made = 0;
    Map<String, dynamic>? data(String status, [Duration age = Duration.zero]) => {'status': status, 'createdAt': Timestamp.fromDate(now.subtract(age))};
    bool isFinal(Map<String, dynamic> d) => const ['completed', 'failed', 'paid_not_credited'].contains(d['status']);

    Future<WebsiteCheckout> attempt({String choice = 'mycoolpay', Map<String, dynamic>? stored, String target = 't'}) =>
        WebsiteCheckouts.attempt(target: target, choice: choice, newId: () => 'id${++made}', read: (_) async => stored, isFinal: isFinal);

    setUp(() => made = 0);

    test('a lost answer makes the same request again; one left is gone back to', () async {
      expect((await attempt()).id, 'id1');
      expect(await attempt(), (id: 'id1', data: null, over: false), reason: 'not on the server');
      final c = await attempt(stored: data('paying'));
      expect((c.id, c.over, c.data?['status']), ('id1', false, 'paying'));
    });

    test('paid since the customer left: its result, once', () async {
      await attempt();
      final c = await attempt(stored: data('completed'));
      expect((c.id, c.over), ('id1', true));
      expect((await attempt(stored: data('completed'))).id, 'id2', reason: 'told: the next one is wanted');
    });

    test('another choice is another purchase', () async {
      await attempt();
      final c = await attempt(choice: 'wallet', stored: data('completed'));
      expect((c.id, c.over, c.data), ('id2', false, null));
      expect((await attempt(choice: 'pispi', stored: data('paying'))).id, 'id3');
    });

    test('an old one never answers for a new one, nor is gone back to', () async {
      for (final status in ['completed', 'paying', 'created']) {
        final first = await attempt(target: status);
        final c = await attempt(target: status, stored: data(status, WebsiteCheckouts.goesOn));
        expect((c.id == first.id, c.over, c.data), (false, false, null), reason: status);
      }
    });

    test('failed, or its result shown: a new one', () async {
      await attempt();
      expect((await attempt(stored: data('failed'))).id, 'id2');
      WebsiteCheckouts.settle('t', data('completed'), isFinal);
      expect((await attempt(stored: data('completed'))).id, 'id3');
    });

    test('the server not asked: nothing may be paid', () async {
      await attempt();
      await expectLater(
        WebsiteCheckouts.attempt(
            target: 't', choice: 'mycoolpay', newId: () => 'x', read: (_) async => throw FirebaseException(plugin: 'f', code: 'unavailable'), isFinal: isFinal),
        throwsA(isA<FirebaseException>()),
      );
    });
  });
}
