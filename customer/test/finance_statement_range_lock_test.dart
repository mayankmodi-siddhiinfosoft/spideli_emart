// F74 (client point 74, 23 Dec 2026): the admin set 1 free day and 500 XAF
// a month, yet the history's "Select range" let any customer choose 1 Aug -
// 14 Dec for free. Now the picker locks every day outside the free window and
// the months bought (greyed, with a lock: no start, no end, no range across
// one), and "Older history is locked — unlock a month for 500 XAF" under it
// lists the older months that hold postings, to tick and pay from the
// Finance wallet; a month paid is open at once. Statements off: as before.
// The spec's §5 cases 2-5 (APP-SPEC-F74-STATEMENT-RANGE-LOCK).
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

  // The client's screenshot: on 14 Dec 2026.
  final DateTime now = DateTime(2026, 12, 14, 10);
  DateTime day(int month, int d) => DateTime(2026, month, d);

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

  /// Lets the database answer, then the screen.
  Future<void> idle(WidgetTester tester, [int rounds = 6]) async {
    for (int i = 0; i < rounds; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await settle(tester);
    }
  }

  Finder text(String s) => find.text(s, findRichText: true);

  /// [s] as shown, amounts and months kept left-to-right (ltr).
  Finder shown(String s) => find.byWidgetPredicate((w) => w is Text && (w.data ?? w.textSpan?.toPlainText() ?? '').replaceAll(RegExp('[\u2066\u2069]'), '') == s);

  Finder cell(DateTime d) => find.byKey(StatementRangePicker.dayKey(d));
  Finder lockOn(DateTime d) => find.descendant(of: cell(d), matching: find.byIcon(Icons.lock_rounded));
  /// The picker's "Start – End" line.
  String header(WidgetTester tester) =>
      tester.widget<Text>(find.descendant(of: find.byType(StatementRangePicker), matching: find.byWidgetPredicate((w) => w is Text && (w.data ?? '').contains(' – '))).first).data!;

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
  Future<void> posting(DateTime at, {int amount = 1000, String description = 'Deposit'}) {
    final String id = 'tx_${1765000000000 + n++}_abcd';
    return real.doc('ledger_transactions/$id').set({
      'id': id,
      'type': 'deposit',
      'status': 'posted',
      'reference': 'SPF-$id',
      'currency': 'XAF',
      'lines': [
        {'accountId': 'platform_XAF', 'direction': 'debit', 'amount': amount},
        {'accountId': 'wallet_${_me}_XAF', 'direction': 'credit', 'amount': amount},
      ],
      'userIds': [_me],
      'accountIds': ['platform_XAF', 'wallet_${_me}_XAF'],
      'source': {'kind': 'wallet_operations', 'id': id},
      'funding': 'wallet',
      'description': description,
      'createdBy': _me,
      'createdAt': Timestamp.fromDate(at),
    });
  }

  /// Postings in Aug, Sep, Oct (two), Nov and today; none in July or before
  /// today in December.
  Future<void> history() async {
    for (final d in [day(8, 5), day(9, 9), day(10, 1), day(10, 20), day(11, 30), DateTime(2026, 12, 14, 9)]) {
      await posting(d);
    }
  }

  Future<List<Map<String, dynamic>>> fees() async =>
      [for (final d in (await real.collection('ledger_transactions').where('type', isEqualTo: 'statement_fee').get()).docs) d.data()];

  Future<int> balance() async => (await real.doc('financial_accounts/wallet_${_me}_XAF').get()).data()!['balance'] as int;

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
    for (final m in ['2026-07', '2026-08', '2026-09', '2026-10', '2026-11', '2026-12']) {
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

  /// A screen to open the pickers and sheets from; the window tall enough
  /// for August to December at once.
  Future<BuildContext> screen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late BuildContext context;
    await tester.pumpWidget(host(Builder(builder: (c) {
      context = c;
      return const Scaffold(body: SizedBox());
    })));
    return context;
  }

  DsButton button(WidgetTester tester, String label) => tester.widget<DsButton>(find.ancestor(of: text(label), matching: find.byType(DsButton)).first);

  group('§5 case 2: the picker', () {
    test('rules: 1 free day, older days locked, Aug 1 - Dec 14 refused, no range across a locked day; a bought month open; unpriced or off: all open', () {
      final cfg = StatementsConfig.parse({
        'statements': {
          'enabled': true,
          'freeDays': 1,
          'pricePerMonth': {'XAF': 500},
        },
      });
      final days = StatementDays(StatementAccess(config: cfg, now: now), currencies: ['XAF']);
      expect((days.locks, days.currency, days.price), (true, 'XAF', 500));
      for (DateTime d = day(8, 1); d.isBefore(day(12, 14)); d = DateTime(d.year, d.month, d.day + 1)) {
        expect(days.open(d), isFalse, reason: '$d');
      }
      expect(days.open(day(12, 14)), isTrue, reason: 'today: the free day');
      expect(days.rangeOpen(day(8, 1), day(12, 14)), isFalse);
      expect(days.selectable(day(8, 1), null, null), isFalse);
      expect(days.selectable(day(12, 14), null, null), isTrue);

      final oct = StatementDays(StatementAccess(config: cfg, unlocked: {'XAF_2026-10'}, now: now), currencies: ['XAF']);
      expect([oct.open(day(9, 30)), oct.open(day(10, 1)), oct.open(day(10, 31)), oct.open(day(11, 1))], [false, true, true, false]);
      expect(oct.rangeOpen(day(10, 5), day(10, 20)), isTrue);
      expect(oct.rangeOpen(day(10, 5), day(12, 14)), isFalse, reason: 'November lies between');
      expect(oct.selectable(day(12, 14), day(10, 5), null), isFalse, reason: 'an end across a locked day');
      expect(oct.selectable(day(10, 20), day(10, 5), null), isTrue);
      final octNov = oct.withUnlocked(const [StatementMonth('XAF', '2026-11', 500)]);
      expect(octNov.rangeOpen(day(10, 5), day(11, 30)), isTrue, reason: 'November bought: open at once');
      expect(octNov.rangeOpen(day(10, 5), day(12, 14)), isFalse, reason: '1 - 13 Dec still locked');

      final inr = StatementDays(StatementAccess(config: cfg, now: now), currencies: ['INR']);
      expect((inr.locks, inr.open(day(8, 1)), inr.rangeOpen(day(8, 1), day(12, 14))), (false, true, true), reason: 'what cannot be bought is never hidden');
      final off = StatementDays(StatementAccess(config: StatementsConfig.off, now: now), currencies: ['XAF']);
      expect((off.locks, off.rangeOpen(DateTime(2021), day(12, 14))), (false, true));
    });

    testWidgets('the Wallet\'s "Select range": every older day greyed with a lock and refused; today can be chosen; the unlock line says 500 XAF per month', (tester) async {
      await history();
      final context = await screen(tester);
      final Future<StatementRange?> picked = pickFinanceRange(context, now: now);
      await idle(tester);
      expect(find.byType(StatementRangePicker), findsOneWidget);
      expect(text('Select range'), findsOneWidget);
      for (final d in [day(8, 1), day(9, 15), day(10, 20), day(11, 30), day(12, 13)]) {
        expect(lockOn(d), findsOneWidget, reason: '$d');
      }
      expect(lockOn(day(12, 14)), findsNothing);
      expect(shown('Older history is locked — unlock a month for 500 XAF'), findsOneWidget);
      expect(find.textContaining('per month'), findsOneWidget);

      await tester.tap(cell(day(8, 1)));
      await settle(tester);
      expect(header(tester), 'Start Date – End Date', reason: 'Aug 1 cannot start a range');
      expect(button(tester, 'Save').onPressed, isNull);
      await tester.tap(cell(day(12, 14)));
      await settle(tester);
      expect(header(tester), 'Dec 14 – End Date');
      await tester.tap(cell(day(8, 1)));
      await settle(tester);
      expect(header(tester), 'Dec 14 – End Date', reason: 'nor become the start before it');
      await tester.tap(text('Save'));
      await settle(tester);
      final r = await picked;
      expect((r!.range.start, r.range.end), (day(12, 14), day(12, 14)));
    });
  });

  group('§5 cases 3 and 4: unlocking', () {
    testWidgets('October from under the picker: 500 XAF out of the Finance wallet, a "Statement fee" posting, its days selectable at once', (tester) async {
      await history();
      final context = await screen(tester);
      final Future<StatementRange?> picked = pickFinanceRange(context, now: now);
      await idle(tester);
      await tester.tap(text('Choose months'));
      await idle(tester);
      expect(text('Unlock older months'), findsOneWidget);
      expect(shown('500 XAF per month'), findsOneWidget);
      // The older months that hold postings, newest first, with how many.
      for (final (m, count) in [('Nov 2026', '1 transaction'), ('Oct 2026', '2 transactions'), ('Sep 2026', '1 transaction'), ('Aug 2026', '1 transaction')]) {
        expect(find.descendant(of: find.byType(CheckboxListTile), matching: shown(m)), findsOneWidget, reason: m);
        expect(find.descendant(of: find.ancestor(of: shown(m), matching: find.byType(CheckboxListTile)), matching: text(count)), findsOneWidget, reason: m);
      }
      expect(find.byType(CheckboxListTile), findsNWidgets(4), reason: 'no empty month (July, December before today)');
      expect(button(tester, 'Pay ${FinanceMoney.format(0, 'XAF')}').onPressed, isNull, reason: 'nothing ticked');

      await tester.tap(find.byKey(const ValueKey('unlock-XAF_2026-10')));
      await settle(tester);
      await tester.tap(text('Pay ${FinanceMoney.format(500, 'XAF')}'));
      await idle(tester, 8);

      expect(await balance(), 9500);
      final f = await fees();
      expect(f, hasLength(1));
      expect((f.single['description'], LedgerView.typeLabel(f.single['type'] as String)), ('Account statement: 2026-10', 'Statement fee'));
      expect(f.single['lines'], [
        {'accountId': 'wallet_${_me}_XAF', 'direction': 'debit', 'amount': 500},
        {'accountId': 'platform_XAF', 'direction': 'credit', 'amount': 500},
      ]);
      expect((await real.doc('statement_unlocks/${_me}_XAF_2026-10').get()).data()!['amount'], 500);

      // Back in the picker, without opening it again.
      expect(find.byType(StatementRangePicker), findsOneWidget);
      expect(lockOn(day(10, 5)), findsNothing);
      expect(lockOn(day(9, 30)), findsOneWidget);
      expect(lockOn(day(11, 1)), findsOneWidget);
      await tester.tap(cell(day(10, 5)));
      await settle(tester);
      await tester.tap(cell(day(12, 14)));
      await settle(tester);
      expect(header(tester), 'Oct 5 – End Date', reason: 'a range cannot cross November');
      await tester.tap(cell(day(10, 20)));
      await settle(tester);
      expect(header(tester), 'Oct 5 – Oct 20');
      await tester.tap(text('Save'));
      await settle(tester);
      final r = await picked;
      expect((r!.range.start, r.range.end), (day(10, 5), day(10, 20)));
      expect(r.access.unlocked, contains('XAF_2026-10'), reason: 'the statement made next does not ask for October again');
    });

    testWidgets('October bought is not offered again, an empty month never is; neither is ever charged', (tester) async {
      await history();
      await tester.runAsync(() => FinanceStatementService.unlock(const StatementMonth('XAF', '2026-10', 500)));
      expect(await balance(), 9500);
      await screen(tester);
      final StatementAccess access = (await tester.runAsync(() => FinanceStatementService.access(now: now)))!;
      expect(access.unlocked, {'XAF_2026-10'});
      final Future<List<StatementMonth>> done = unlockOlderMonths(access);
      await idle(tester);
      expect(find.byType(CheckboxListTile), findsNWidgets(3));
      for (final m in ['Nov 2026', 'Sep 2026', 'Aug 2026']) {
        expect(shown(m), findsOneWidget, reason: m);
      }
      expect(shown('Oct 2026'), findsNothing);
      expect(shown('Jul 2026'), findsNothing);
      expect(shown('Dec 2026'), findsNothing);
      await tester.tap(text('Cancel'));
      await settle(tester);
      expect(await done, isEmpty);

      // Asked for anyway (an older screen): the month bought is open,
      // nothing more to pay; the empty month is refused.
      expect((await tester.runAsync(() => FinanceStatementService.unlock(const StatementMonth('XAF', '2026-10', 500))))!['status'], 'succeeded');
      Object? refused;
      await tester.runAsync(() => FinanceStatementService.unlock(const StatementMonth('XAF', '2026-07', 500)).catchError((Object e) {
            refused = e;
            return const <String, dynamic>{};
          }));
      expect(refused, isA<FinanceException>().having((e) => e.reason, 'reason', 'state_changed'));
      expect(await fees(), hasLength(1));
      expect(await balance(), 9500);
      expect((await real.doc('statement_unlocks/${_me}_XAF_2026-07').get()).exists, isFalse);
    });

    testWidgets('the history: "Older history is locked — unlock a month for 500 XAF" when older postings are hidden; it lists the months', (tester) async {
      final DateTime today = DateTime.now();
      await posting(DateTime(today.year, today.month, today.day, 0, 30), description: 'Today deposit');
      final DateTime older = DateTime(today.year, today.month - 2, 10);
      await posting(older, description: 'Older deposit');
      await tester.pumpWidget(host(const Scaffold(body: SingleChildScrollView(child: TransactionList(grouped: true)))));
      await idle(tester, 4);
      expect(text('Older deposit'), findsNothing);
      expect(shown('Older history is locked — unlock a month for 500 XAF'), findsOneWidget);
      await tester.tap(text('Choose months'));
      await idle(tester);
      expect(text('Unlock older months'), findsOneWidget);
      expect(shown(LedgerView.statementMonthLabel(StatementAccess.monthKey(older))), findsOneWidget);
      await tester.tap(text('Cancel'));
      await settle(tester);
    });
  });

  group('§5 case 5: statements off', () {
    testWidgets('every date selectable: Flutter\'s picker as before, nothing locked, no unlock line', (tester) async {
      await settings(false);
      await history();
      final context = await screen(tester);
      final Future<StatementRange?> picked = pickFinanceRange(context, now: now);
      await idle(tester);
      expect(find.byType(StatementRangePicker), findsNothing);
      final dialog = tester.widget<DateRangePickerDialog>(find.byType(DateRangePickerDialog));
      expect(dialog.selectableDayPredicate, isNull, reason: 'no day refused');
      expect((dialog.firstDate, DateUtils.dateOnly(dialog.lastDate)), (DateTime(2021), day(12, 14)));
      expect(find.byIcon(Icons.lock_rounded), findsNothing);
      expect(find.textContaining('Older history'), findsNothing);
      Get.back();
      await settle(tester);
      expect(await picked, isNull);
    });
  });

  group('§3.5: the statement', () {
    testWidgets('only free and bought days: October bought, Oct 5 - Oct 20 is shared at once with its own row', (tester) async {
      await history();
      await tester.runAsync(() => FinanceStatementService.unlock(const StatementMonth('XAF', '2026-10', 500)));
      final context = await screen(tester);
      final Future<void> done = shareFinanceStatement(context, now: now);
      await idle(tester);
      expect(find.byType(StatementRangePicker), findsOneWidget);
      expect(header(tester), 'Dec 14 – Dec 14', reason: 'opens on the free day');
      await tester.tap(cell(day(10, 5)));
      await settle(tester);
      await tester.tap(cell(day(10, 20)));
      await settle(tester);
      await tester.tap(text('Save'));
      await idle(tester);
      await tester.runAsync(() => done);
      expect(text('Older history is paid'), findsNothing, reason: 'nothing to buy');
      expect(shared, hasLength(1));
      expect((shared.single.from, shared.single.to), (day(10, 5), day(10, 20)));
      expect([for (final r in shared.single.rows) r.at], [day(10, 20)]);
      expect(await fees(), hasLength(1), reason: 'October was bought once, before');
    });
  });
}
