// F6 (APP-SPEC-F6-MAIN-WALLET-TRANSFER): the main wallet <-> the Finance
// wallet. The writes here are the batch the security rules check
// (finance/rules-test/test/main_wallet.test.js builds the same one).
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:customer/screen_ui/finance/main_wallet_screens.dart';
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_main_wallet_rules.dart';
import 'package:customer/utils/finance_payment_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

void main() {
  const settings = {
    'currencies': ['XAF'],
    'mainWallet': {
      'toFinance': {'enabled': true, 'min': {'XAF': 500}, 'max': {'XAF': 500000}},
      'toMain': {'enabled': true, 'min': {'XAF': 100}, 'max': {'XAF': 200000}},
    },
  };

  group('settings and when it is offered (spec sections 1, 2)', () {
    test('both directions with their limits; a missing or switched-off direction is not offered', () {
      final c = MainWalletConfig.parse(settings);
      expect(c.toFinance.enabled, isTrue);
      expect(c.toFinance.limits.min['XAF'], 500);
      expect(c.toMain.limits.max['XAF'], 200000);
      final one = MainWalletConfig.parse({
        'mainWallet': {'toFinance': {'enabled': true}, 'toMain': {'enabled': false, 'min': {'XAF': 1}}},
      });
      expect((one.toFinance.enabled, one.toMain.enabled), (true, false));
      expect(MainWalletConfig.parse({'mainWallet': {'toMain': {'enabled': 'yes'}}}).any, isFalse, reason: 'only true switches it on');
      expect(MainWalletConfig.parse({'currencies': ['XAF']}).any, isFalse);
      expect(MainWalletConfig.parse(null).any, isFalse);
    });

    MainWalletOffer? offer({String? region = 'yde', String? regionCur = 'XAF', String? app = 'XAF', Map<String, dynamic>? profile, Map<String, dynamic>? s = settings}) =>
        MainWalletRules.offer(regionId: region, regionCurrency: regionCur, appCurrency: app, profile: profile, walletSettings: s);

    test('only in a Finance region whose currency the main wallet is shown in, to a customer not restricted for the wallet', () {
      expect(offer()?.directions, [MainWalletDirection.toFinance, MainWalletDirection.toMain]);
      expect(offer()?.currency, 'XAF');
      expect(offer(region: null), isNull, reason: 'Finance not open in a region offering it');
      expect(offer(app: 'INR'), isNull, reason: 'spec test 5: the app in INR, Finance in XAF: no conversion between the two wallets');
      expect(offer(regionCur: null), isNull);
      expect(offer(app: 'xaf'), isNotNull, reason: 'the same currency, whatever its case');
      expect(offer(profile: {'financeRestriction': {'status': 'restricted', 'scopes': ['wallet']}}), isNull);
      expect(offer(profile: {'financeRestriction': {'status': 'restricted', 'scopes': ['all']}}), isNull);
      expect(offer(profile: {'financeRestriction': {'status': 'restricted', 'scopes': []}}), isNull, reason: 'no scope: everything');
      expect(offer(profile: {'financeRestriction': {'status': 'restricted', 'scopes': ['loans']}}), isNotNull);
      expect(offer(s: {'mainWallet': {'toMain': {'enabled': true}}})?.directions, [MainWalletDirection.toMain]);
      expect(offer(s: const {}), isNull, reason: 'no direction enabled: no buttons');
    });
  });

  group('amounts (spec section 3)', () {
    test('minor units <-> the main unit', () {
      expect(MainWalletRules.major(5000, 'XAF'), 5000);
      expect(MainWalletRules.major(1050, 'INR'), 10.5);
      expect(MainWalletRules.minorOf(10.5, 'INR'), 1050);
      expect(MainWalletRules.minorOf(0.07, 'USD'), 7, reason: '0.07 x 100 is 7.000000000000001');
      expect(MainWalletRules.mainBalance('8000'), 8000, reason: 'an older writer\'s text');
      expect(MainWalletRules.mainBalance(null), 0, reason: 'missing = 0');
      expect(MainWalletRules.movableMinor(9999.6, 'XAF'), 9999, reason: 'shown rounded down: what can be moved (review C6)');
      expect(MainWalletRules.movableMinor(10.5, 'INR'), 1050);
      expect(MainWalletRules.movableMinor(0.07, 'USD'), 7);
    });

    test('the region\'s limits, then what each side holds; the spec\'s messages', () {
      final c = MainWalletConfig.parse(settings);
      ({String key, int? limit})? p(MainWalletDirection d, int? amount, {double? main, int? fin}) =>
          MainWalletRules.problem(d: d, config: c, currency: 'XAF', amount: amount, mainBalance: main, financeBalance: fin);
      expect(p(MainWalletDirection.toFinance, 400), (key: 'The smallest amount is', limit: 500), reason: 'spec test 4: 400 is below the minimum');
      expect(p(MainWalletDirection.toFinance, 500001), (key: 'The largest amount is', limit: 500000));
      expect(p(MainWalletDirection.toFinance, 0)?.key, 'Enter a valid amount.');
      expect(p(MainWalletDirection.toFinance, 12000, main: 10000)?.key, 'Not enough money in your main wallet');
      expect(p(MainWalletDirection.toFinance, 10000, main: 10000), isNull, reason: 'all of it');
      expect(p(MainWalletDirection.toMain, 5000, fin: 4999)?.key, 'Not enough money in your Finance wallet');
      expect(p(MainWalletDirection.toMain, 150), isNull, reason: 'balances not known yet: the limits only');
      final noLimit = MainWalletConfig.parse({'mainWallet': {'toFinance': {'enabled': true, 'min': {'EUR': 100}}}});
      expect(MainWalletRules.problem(d: MainWalletDirection.toFinance, config: noLimit, currency: 'XAF', amount: 1), isNull, reason: 'a currency without a limit has none');
      final off = MainWalletConfig.parse({'mainWallet': {'toFinance': {'enabled': true}}});
      expect(MainWalletRules.problem(d: MainWalletDirection.toMain, config: off, currency: 'XAF', amount: 1000)?.key, 'This service is not available right now.');
    });

    test('a main wallet of 10.499 does not hold 10.50 (compared as the rules compare it)', () {
      final c = MainWalletConfig.parse({'mainWallet': {'toFinance': {'enabled': true}}});
      expect(MainWalletRules.problem(d: MainWalletDirection.toFinance, config: c, currency: 'INR', amount: 1050, mainBalance: 10.499)?.key, 'Not enough money in your main wallet');
      final m = MainWalletRules.move(MainWalletDirection.toFinance, 'INR', 1050);
      expect(MainWalletRules.refusal(m, mainBefore: 10.499, finance: null), 'main_wallet_insufficient');
      expect(MainWalletRules.refusal(m, mainBefore: 10.5, finance: null), isNull);
    });

    test('the checks on the data read in the transaction', () {
      final out = MainWalletRules.move(MainWalletDirection.toMain, 'XAF', 1000);
      expect(MainWalletRules.refusal(out, mainBefore: 0, finance: null), 'finance_wallet_insufficient', reason: 'no Finance wallet');
      expect(MainWalletRules.refusal(out, mainBefore: 0, finance: {'status': 'frozen', 'balance': 5000}), 'finance_wallet_inactive', reason: 'not active');
      final into = MainWalletRules.move(MainWalletDirection.toFinance, 'XAF', 1000);
      expect(MainWalletRules.refusal(into, mainBefore: 5000, finance: {'status': 'frozen', 'balance': 0}), 'finance_wallet_inactive', reason: 'no money into a frozen wallet either (review C5)');
      expect(MainWalletRules.refusal(into, mainBefore: 5000, finance: null), isNull, reason: 'a first move in opens it');
      expect(FinancePayErrors.messageKey('finance_wallet_inactive'), 'Your Spideli Finance wallet is not active. Contact Spideli Finance.');
      expect(FinancePayErrors.messageKey('amount_below_min'), 'The amount is below the minimum.');
      expect(MainWalletRules.refusal(out, mainBefore: 0, finance: {'status': 'active', 'balance': 999}), 'finance_wallet_insufficient');
      expect(MainWalletRules.refusal(out, mainBefore: 0, finance: {'status': 'active', 'balance': 1000}), isNull);
      expect(FinancePayErrors.messageKey('main_wallet_insufficient'), 'Not enough money in your main wallet');
      expect(FinancePayErrors.messageKey('finance_wallet_insufficient'), 'Not enough money in your Finance wallet');
    });
  });

  group('the writes (spec section 3, one transaction)', () {
    Map<String, FinanceWrite> byPath(List<FinanceWrite> ws) => {for (final w in ws) w.path: w};

    test('spec test 2: 2,000 to Finance from a main wallet of 10,000', () {
      final ws = MainWalletRules.writes(
        uid: 'amina',
        regionId: 'yde',
        moveId: 'mv1',
        m: MainWalletRules.move(MainWalletDirection.toFinance, 'XAF', 2000),
        walletId: 'wallet_amina_XAF',
        walletExists: true,
        mainBefore: 10000,
        txId: 'tx_1700000000000_ABCDEFGH',
        reference: 'SPF-261117-ABC234',
      );
      final w = byPath(ws);
      final tx = w['ledger_transactions/tx_1700000000000_ABCDEFGH']!.data;
      expect(tx['type'], 'main_wallet_in');
      expect(tx['funding'], 'main_wallet');
      expect(tx.containsKey('gateway'), isFalse);
      expect(tx['lines'], [
        {'accountId': 'platform_XAF', 'direction': 'debit', 'amount': 2000},
        {'accountId': 'wallet_amina_XAF', 'direction': 'credit', 'amount': 2000},
      ]);
      expect(tx['accountIds'], ['platform_XAF', 'wallet_amina_XAF']);
      expect(tx['userIds'], ['amina']);
      expect(tx['source'], {'kind': 'wallet_moves', 'id': 'mv1'});
      expect((tx['regionId'], tx['description'], tx['createdBy']), ('yde', 'Main wallet to Finance', 'amina'));
      expect(w['financial_accounts/platform_XAF']!.data['balance'], FieldValue.increment(-2000));
      expect(w['financial_accounts/wallet_amina_XAF']!.data['balance'], FieldValue.increment(2000));
      final move = w['wallet_moves/mv1']!.data;
      expect(move.keys.toSet(), {'id', 'userId', 'regionId', 'currency', 'direction', 'amount', 'mainAmount', 'ledgerTxId', 'reference', 'mainWalletRecordId', 'status', 'createdAt'},
          reason: 'exactly the fields the rules accept (fMoveOk)');
      expect((move['direction'], move['amount'], move['mainAmount'], move['ledgerTxId'], move['reference'], move['mainWalletRecordId'], move['status']),
          ('toFinance', 2000, 2000.0, 'tx_1700000000000_ABCDEFGH', 'SPF-261117-ABC234', 'mv1', 'completed'));
      final record = w['wallet/mv1']!.data;
      expect((record['amount'], record['isTopUp'], record['payment_method'], record['note'], record['user_id'], record['order_id'], record['transactionUser'], record['payment_status']),
          (2000.0, false, 'Spideli Finance', 'To Spideli Finance', 'amina', '', 'user', 'success'));
      expect(w['users/amina']!.op, 'update');
      expect(w['users/amina']!.data, {'wallet_amount': 8000.0, 'lastWalletMoveId': 'mv1'}, reason: 'the main wallet change names its one move (review C2)');
      expect(ws.where((x) => x.path.startsWith('payment_receipts/')), isEmpty, reason: 'no gateway, no receipt');
    });

    test('spec test 3: 1,000 back to the main wallet', () {
      final ws = MainWalletRules.writes(
        uid: 'amina',
        regionId: 'yde',
        moveId: 'mv2',
        m: MainWalletRules.move(MainWalletDirection.toMain, 'XAF', 1000),
        walletId: 'wallet_amina_XAF',
        walletExists: true,
        mainBefore: 8000,
      );
      final w = byPath(ws);
      final tx = ws.first.data;
      expect(tx['type'], 'main_wallet_out');
      expect(tx['lines'], [
        {'accountId': 'wallet_amina_XAF', 'direction': 'debit', 'amount': 1000},
        {'accountId': 'platform_XAF', 'direction': 'credit', 'amount': 1000},
      ]);
      expect(tx['description'], 'Finance to main wallet');
      expect(w['wallet/mv2']!.data['isTopUp'], isTrue);
      expect(w['wallet/mv2']!.data['note'], 'From Spideli Finance');
      expect(w['users/amina']!.data, {'wallet_amount': 9000.0, 'lastWalletMoveId': 'mv2'});
      expect(w['wallet_moves/mv2']!.data['direction'], 'toMain');
    });

    test('a first move in creates the Finance wallet as spec 97 does', () {
      final ws = MainWalletRules.writes(
        uid: 'jean',
        regionId: 'yde',
        moveId: 'mv3',
        m: MainWalletRules.move(MainWalletDirection.toFinance, 'XAF', 3000),
        walletId: 'wallet_jean_XAF',
        walletExists: false,
        mainBefore: 3000,
      );
      final wallet = ws.firstWhere((w) => w.path == 'financial_accounts/wallet_jean_XAF');
      expect(wallet.op, 'create');
      expect({...wallet.data}..removeWhere((k, _) => k == 'createdAt' || k == 'updatedAt' || k == 'lastTxId'),
          {'kind': 'wallet', 'userId': 'jean', 'currency': 'XAF', 'id': 'wallet_jean_XAF', 'balance': 3000, 'normalSide': 'credit', 'status': 'active'});
      expect(ws.firstWhere((w) => w.path == 'users/jean').data, {'wallet_amount': 0.0, 'lastWalletMoveId': 'mv3'});
    });

    test('INR: 10.50 is 1,050 minor units; the main wallet keeps 2 decimals', () {
      final m = MainWalletRules.move(MainWalletDirection.toFinance, 'INR', 1050);
      expect(m.mainAmount, 10.5);
      expect(MainWalletRules.mainAfter(m, 25.75), 15.25);
      expect(MainWalletRules.mainAfter(MainWalletRules.move(MainWalletDirection.toMain, 'INR', 7), 0.1), 0.17, reason: 'not 0.17000000000000001');
    });
  });

  test('the history labels the two postings', () {
    expect(LedgerView.typeLabel('main_wallet_in'), 'From main wallet');
    expect(LedgerView.typeLabel('main_wallet_out'), 'To main wallet');
    expect(const FinanceFunding.mainWallet().kind, 'main_wallet');
    expect(const FinanceFunding.mainWallet().receiptId, isNull);
    expect(const FinanceFunding.wallet().kind, 'wallet');
    expect(const FinanceFunding.gateway('stripe', 'pi_1').kind, 'gateway');
  });

  // Phone test of 17 Nov 2026: switching Finance to India left the buttons on
  // the Wallet tab (and coming back to Douala left them hidden), because the
  // reload ran `setState(() => _offer = _load())`, whose callback returns the
  // new Future: setState then throws in debug builds before it rebuilds.
  group('the buttons and the move screen follow what is offered', () {
    final offered = MainWalletOffer(regionId: 'yde', currency: 'XAF', config: MainWalletConfig.parse(settings));
    Widget host(Widget child) => GetMaterialApp(theme: DsTheme.light(), home: Scaffold(body: child));

    // A pump draws a frame only when one was asked for before it: the event,
    // the reload's rebuild and the load's answer each need their own. Short
    // steps also let the entrance animations' timers run out.
    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('another Finance region (spec test 5): the buttons go, then come back; the ones shown stay while it loads', (tester) async {
      final changes = StreamController<void>.broadcast();
      addTearDown(changes.close);
      Completer<MainWalletOffer?> next = Completer()..complete(offered);
      int loads = 0;
      await tester.pumpWidget(host(MainWalletMoveButtons(
        load: () {
          loads++;
          return next.future;
        },
        changes: changes.stream,
      )));
      await settle(tester);
      expect(find.text('To Spideli Finance'), findsOneWidget);
      expect(find.text('From Spideli Finance'), findsOneWidget);

      // India (INR) while the main wallet is in XAF: nothing is offered.
      next = Completer();
      changes.add(null);
      await settle(tester);
      expect(loads, 2);
      expect(find.text('To Spideli Finance'), findsOneWidget, reason: 'still loading: no jump');
      next.complete(null);
      await settle(tester);
      expect(find.text('To Spideli Finance'), findsNothing);
      expect(find.text('From Spideli Finance'), findsNothing);

      // Back in Douala.
      next = Completer()..complete(offered);
      changes.add(null);
      await settle(tester);
      expect(loads, 3);
      expect(find.text('To Spideli Finance'), findsOneWidget);
    });

    testWidgets('a direction the admin turned off goes; a failed load hides the buttons', (tester) async {
      final changes = StreamController<void>.broadcast();
      addTearDown(changes.close);
      Future<MainWalletOffer?> Function() next = () => Future.value(offered);
      await tester.pumpWidget(host(MainWalletMoveButtons(financeSide: true, load: () => next(), changes: changes.stream)));
      await settle(tester);
      expect(find.text('From main wallet'), findsOneWidget);
      expect(find.text('To main wallet'), findsOneWidget);

      next = () => Future.value(MainWalletOffer(
            regionId: 'yde',
            currency: 'XAF',
            config: MainWalletConfig.parse({
              'mainWallet': {'toFinance': {'enabled': true}, 'toMain': {'enabled': false}},
            }),
          ));
      changes.add(null);
      await settle(tester);
      expect(find.text('From main wallet'), findsOneWidget);
      expect(find.text('To main wallet'), findsNothing);

      next = () => Future.error(StateError('offline'));
      changes.add(null);
      await settle(tester);
      expect(find.text('From main wallet'), findsNothing, reason: 'nothing offered that cannot be checked');
    });

    testWidgets('the move screen: Retry after a failed load loads again', (tester) async {
      int loads = 0;
      await tester.pumpWidget(host(MainWalletMoveScreen(
        direction: MainWalletDirection.toFinance,
        load: () async {
          loads++;
          if (loads == 1) throw StateError('offline');
          return null;
        },
      )));
      await settle(tester);
      expect(find.text('Could not load this page.'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await settle(tester);
      expect(loads, 2);
      expect(find.text('This service is not available right now.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
