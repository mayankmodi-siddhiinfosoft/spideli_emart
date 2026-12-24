// F22 (client point 74, 22 Dec 2026) on the screens: the admin set 1 free
// day and 500 FCFA a month, yet the statement of any period was shared for
// free. Now the older months that hold postings are offered to buy first (or
// left out: "Free period only"), and the history lists hide them behind one
// "Unlock" row per month. With the paywall off, everything is as before.
import 'dart:io' show Directory, File;

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/finance/statement_range_picker.dart';
import 'package:customer/screen_ui/finance/transactions_screen.dart';
import 'package:customer/service/finance_direct.dart';
import 'package:customer/service/finance_group_service.dart' show FinanceRequestKeys;
import 'package:customer/service/finance_payment_service.dart';
import 'package:customer/service/finance_pocket_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/finance_statement_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/finance_statement_rules.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _me = 'u1';
const String _region = 'yaounde';

void main() {
  late FakeFirebaseFirestore real;
  final List<({DateTime from, DateTime to, List<StatementRow> rows})> shared = [];

  Widget host(Widget home) => GetMaterialApp(
        theme: DsTheme.light(),
        translationsKeys: {'en_US': enUS},
        locale: const Locale('en', 'US'),
        builder: EasyLoading.init(),
        home: home,
      );

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Finder text(String s) => find.text(s, findRichText: true);

  /// [s] as shown, dates and months kept left-to-right (ltr).
  Finder shown(String s) => find.byWidgetPredicate((w) => w is Text && (w.data ?? w.textSpan?.toPlainText() ?? '').replaceAll(RegExp('[\u2066\u2069]'), '') == s);

  Future<void> settings(bool paywall) => real.doc('finance_settings/${_region}_wallet').set({
        'regionId': _region,
        'module': 'wallet',
        'currencies': ['XAF'],
        if (paywall)
          'statements': {
            'enabled': true,
            'freeDays': 1,
            'pricePerMonth': {'XAF': 500},
          },
      });

  int n = 0;
  Future<void> posting(DateTime at, {int amount = 1000, String type = 'deposit', String? description}) {
    final String id = 'tx_${1765000000000 + n++}_abcd';
    return real.doc('ledger_transactions/$id').set({
      'id': id,
      'type': type,
      'status': 'posted',
      'reference': 'SPF-$id',
      'currency': 'XAF',
      'lines': type == 'statement_fee'
          ? [
              {'accountId': 'wallet_${_me}_XAF', 'direction': 'debit', 'amount': amount},
              {'accountId': 'platform_XAF', 'direction': 'credit', 'amount': amount},
            ]
          : [
              {'accountId': 'platform_XAF', 'direction': 'debit', 'amount': amount},
              {'accountId': 'wallet_${_me}_XAF', 'direction': 'credit', 'amount': amount},
            ],
      'userIds': [_me],
      'accountIds': type == 'statement_fee' ? ['wallet_${_me}_XAF', 'platform_XAF'] : ['platform_XAF', 'wallet_${_me}_XAF'],
      'source': {'kind': 'wallet_operations', 'id': id},
      'funding': 'wallet',
      'description': description ?? 'Deposit',
      'createdBy': _me,
      'createdAt': Timestamp.fromDate(at),
    });
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    TransactionGuard.reset();
    EasyLoading.instance.animationDuration = Duration.zero;
    real = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = real;
    FinanceService.debugUid = _me;
    FinanceService.debugDb = real;
    FinancePaymentService.debugDb = real;
    FinanceDirect.debugDb = real;
    FinanceStatementService.debugDb = real;
    FinancePocketService.debugDb = real;
    TransactionGuard.db = () => real;
    TransactionGuard.uid = () => _me;
    NetworkMonitor.probe = () async => true;
    FinanceRegion.uidSource = () => _me;
    shared.clear();
    FinanceService.debugShare = (from, to, rows) async => shared.add((from: from, to: to, rows: rows));
    await real.doc('users/$_me').set({'id': _me, 'regionIds': [_region]});
    Constant.userModel = UserModel(id: _me, regionIds: [_region]);
    await real.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'isActive': true});
    await real.doc('regions/$_region').set({'id': _region, 'name': 'Yaounde', 'currencyId': 'xaf', 'financeEnabled': true, 'publish': true});
    await RegionService.ensureLoaded(force: true);
    await FinanceRegion.choose(_region);
    await settings(true);
    await real.doc('financial_accounts/platform_XAF').set({'id': 'platform_XAF', 'kind': 'platform', 'currency': 'XAF', 'status': 'active', 'balance': 0, 'normalSide': 'credit'});
    await real.doc('financial_accounts/wallet_${_me}_XAF').set(
        {'id': 'wallet_${_me}_XAF', 'userId': _me, 'kind': 'wallet', 'currency': 'XAF', 'status': 'active', 'balance': 10000, 'normalSide': 'credit'});
  });

  tearDown(() {
    for (final m in ['2026-08', '2026-09', '2026-10', '2026-11', '2026-12']) {
      FinanceRequestKeys.done(FinanceRequestKeys.intentOf('statement.unlock', '$_me:XAF:$m', 500, const {}));
    }
    FinanceService.debugShare = null;
    FinanceService.debugUid = null;
    FinanceService.debugDb = null;
    FinancePaymentService.debugDb = null;
    FinanceDirect.debugDb = null;
    FinanceStatementService.debugDb = null;
    FinancePocketService.debugDb = null;
    TransactionGuard.reset();
    Constant.userModel = null;
  });

  group('the statement', () {
    // The client's screenshot: 1 Aug - 14 Dec, on 14 Dec.
    final now = DateTime(2026, 12, 14, 10);
    final range = DateTimeRange(start: DateTime(2026, 8, 1), end: DateTime(2026, 12, 14));
    Future<void> history() async {
      for (final d in [DateTime(2026, 8, 5), DateTime(2026, 9, 9), DateTime(2026, 10, 1), DateTime(2026, 11, 30), DateTime(2026, 12, 13), DateTime(2026, 12, 14, 9)]) {
        await posting(d);
      }
    }

    /// Opens the statement of [r] with the access read now, as the picker's Save does.
    Future<({Future<void> done})> open(WidgetTester tester, DateTimeRange r) async {
      late BuildContext context;
      await tester.pumpWidget(host(Builder(builder: (c) {
        context = c;
        return const Scaffold(body: SizedBox());
      })));
      final StatementAccess access = await tester.runAsync(() => FinanceStatementService.access(now: now)) as StatementAccess;
      final Future<void> done = shareFinanceStatementFor(context, r, access);
      await settle(tester);
      return (done: done);
    }

    testWidgets('1 free day and 500 a month: Aug - Dec asks for 5 months, 2 500 XAF, before anything is shared', (tester) async {
      await history();
      final done = (await open(tester, range)).done;
      expect(text('Older history is paid'), findsOneWidget);
      expect(shown('Free: from 14 Dec 2026 to today.'), findsOneWidget);
      for (final m in ['Aug 2026', 'Sep 2026', 'Oct 2026', 'Nov 2026', 'Dec 2026']) {
        expect(shown(m), findsOneWidget, reason: m);
      }
      expect(text('Pay ${FinanceMoney.format(2500, 'XAF')}'), findsOneWidget);
      expect(shared, isEmpty, reason: 'not shared for free any more');
      await tester.tap(text('Cancel'));
      await settle(tester);
      await done;
      expect(shared, isEmpty);
      expect((await real.collection('ledger_transactions').where('type', isEqualTo: 'statement_fee').get()).docs, isEmpty, reason: 'nothing charged');
    });

    testWidgets('"Free period only": the statement starts on the free day, with its rows only', (tester) async {
      await history();
      final done = (await open(tester, range)).done;
      await tester.tap(text('Free period only'));
      await settle(tester);
      await done;
      expect(shared, hasLength(1));
      expect(shared.single.from, DateTime(2026, 12, 14));
      expect(shared.single.to, range.end);
      expect(shared.single.rows, hasLength(1));
      expect(shared.single.rows.single.at, DateTime(2026, 12, 14, 9));
    });

    testWidgets('Pay: the 5 months bought one by one from the wallet, then the whole statement', (tester) async {
      await history();
      final done = (await open(tester, range)).done;
      await tester.tap(text('Pay ${FinanceMoney.format(2500, 'XAF')}'));
      for (int i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await settle(tester);
      }
      await tester.runAsync(() => done);
      expect(shared, hasLength(1));
      expect(shared.single.from, range.start);
      expect(shared.single.rows, hasLength(6));
      final unlocks = (await real.collection('statement_unlocks').get()).docs.map((d) => d.id).toSet();
      expect(unlocks, {for (final m in ['08', '09', '10', '11', '12']) '${_me}_XAF_2026-$m'});
      expect((await real.doc('financial_accounts/wallet_${_me}_XAF').get()).data()!['balance'], 7500);
    });

    testWidgets('too little in the wallet: said in the sheet, Pay not offered, the free part still is', (tester) async {
      await history();
      await real.doc('financial_accounts/wallet_${_me}_XAF').update({'balance': 400});
      final done = (await open(tester, range)).done;
      expect(text('Insufficient balance.'), findsOneWidget);
      final pay = tester.widget<DsButton>(find.ancestor(of: text('Pay ${FinanceMoney.format(2500, 'XAF')}'), matching: find.byType(DsButton)).first);
      expect(pay.onPressed, isNull);
      await tester.tap(text('Free period only'));
      await settle(tester);
      await done;
      expect(shared.single.rows, hasLength(1));
    });

    testWidgets('a period inside the free day is shared at once, as before', (tester) async {
      await history();
      final done = (await open(tester, DateTimeRange(start: DateTime(2026, 12, 14), end: DateTime(2026, 12, 14)))).done;
      await done;
      expect(text('Older history is paid'), findsNothing);
      expect(shared.single.rows, hasLength(1));
    });

    testWidgets('paywall off: any period is shared at once, as before', (tester) async {
      await settings(false);
      await history();
      final done = (await open(tester, range)).done;
      await done;
      expect(text('Older history is paid'), findsNothing);
      expect(shared.single.rows, hasLength(6));
      expect(shared.single.from, range.start);
    });

    testWidgets('months bought before are open: only the others are asked for', (tester) async {
      await history();
      for (final m in ['2026-08', '2026-09', '2026-10']) {
        await real.doc('statement_unlocks/${_me}_XAF_$m').set({'userId': _me, 'currency': 'XAF', 'month': m});
      }
      final done = (await open(tester, range)).done;
      expect(shown('Aug 2026'), findsNothing);
      expect(shown('Nov 2026'), findsOneWidget);
      expect(text('Pay ${FinanceMoney.format(1000, 'XAF')}'), findsOneWidget);
      await tester.tap(text('Cancel'));
      await settle(tester);
      await done;
    });

    testWidgets('free days longer than the picker reaches (5 years): the picker still opens, on its first day', (tester) async {
      await real.doc('finance_settings/${_region}_wallet').update({'statements.freeDays': 3650});
      late BuildContext context;
      await tester.pumpWidget(host(Builder(builder: (c) {
        context = c;
        return const Scaffold(body: SizedBox());
      })));
      Object? failed;
      final Future<void> done = shareFinanceStatement(context).catchError((Object e) => failed = e);
      for (int i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await settle(tester);
      }
      expect(failed, isNull, reason: 'the initial range must start on or after the picker\'s first day');
      // F74: the locked picker (nothing locked within 5 years here).
      final picker = tester.widget<StatementRangePicker>(find.byType(StatementRangePicker));
      expect(picker.initial!.start, picker.first);
      expect(find.byIcon(Icons.lock_rounded), findsNothing);
      Get.back();
      await settle(tester);
      await tester.runAsync(() => done);
      expect(shared, isEmpty);
    });
  });

  group('the history lists', () {
    final DateTime now = DateTime.now();
    final DateTime today = DateTime(now.year, now.month, now.day, 0, 30);
    final DateTime older = DateTime(now.year, now.month - 2, 10);
    final String olderMonth = LedgerView.statementMonthLabel(StatementAccess.monthKey(older));

    Future<void> list(WidgetTester tester) async {
      await tester.pumpWidget(host(const Scaffold(body: SingleChildScrollView(child: TransactionList(grouped: true)))));
      for (int i = 0; i < 4; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await settle(tester);
      }
    }

    testWidgets('older postings hidden behind one "Unlock" row per month; open once bought', (tester) async {
      await posting(today, amount: 1111, description: 'Today deposit');
      await posting(older, amount: 2222, description: 'Older deposit');
      await posting(older.add(const Duration(days: 1)), amount: 3333, description: 'Older deposit 2');
      await list(tester);
      expect(text('Today deposit'), findsOneWidget);
      expect(text('Older deposit'), findsNothing);
      expect(shown('Unlock $olderMonth'), findsOneWidget, reason: 'one row for the month, not one per posting');
      expect(text('OLDER HISTORY IS PAID'), findsOneWidget, reason: 'the section of the Unlock rows');

      await real.doc('statement_unlocks/${_me}_XAF_${StatementAccess.monthKey(older)}').set({'userId': _me, 'currency': 'XAF', 'month': StatementAccess.monthKey(older)});
      await tester.pumpWidget(const SizedBox());
      await list(tester);
      expect(text('Older deposit'), findsOneWidget);
      expect(shown('Unlock $olderMonth'), findsNothing);
    });

    testWidgets('nothing today: the Unlock rows, never "No transaction matches your search."', (tester) async {
      await posting(older, description: 'Older deposit');
      await list(tester);
      expect(shown('Unlock $olderMonth'), findsOneWidget);
      expect(text('No transaction matches your search.'), findsNothing);
      expect(text('No transactions yet'), findsNothing);
    });

    testWidgets("the customer's own statement fees stay visible", (tester) async {
      await posting(older, type: 'statement_fee', amount: 500, description: 'Account statement: ${StatementAccess.monthKey(older)}');
      await list(tester);
      expect(shown('Unlock $olderMonth'), findsNothing);
      expect(shown(olderMonth), findsOneWidget, reason: 'the fee reads its month');
    });

    testWidgets('paywall off: every posting, no Unlock row (as before)', (tester) async {
      await settings(false);
      await posting(today, description: 'Today deposit');
      await posting(older, description: 'Older deposit');
      await list(tester);
      expect(text('Today deposit'), findsOneWidget);
      expect(text('Older deposit'), findsOneWidget);
      expect(find.textContaining('Unlock'), findsNothing);
    });
  });

  test('every statement entry point goes through the paid-statement flow (Wallet tab, Home and Insights app bars, Insights tile, Profile)', () {
    final Map<String, int> calls = {};
    final List<String> direct = [];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final String src = f.readAsStringSync();
      final int n = 'shareFinanceStatement(context)'.allMatches(src).length;
      if (n > 0) calls[f.path.split('/').last] = n;
      if (!f.path.endsWith('transactions_screen.dart') && RegExp(r'FinanceService\.(shareStatement|statementRows|statementTransactions)\(').hasMatch(src)) direct.add(f.path);
    }
    expect(calls, {
      'transactions_screen.dart': 1,
      'finance_home_screen.dart': 1,
      'finance_dashboard_screen.dart': 2,
      'finance_profile_tab.dart': 1,
    });
    expect(direct, isEmpty, reason: 'no statement made around the paid months');
  });
}
