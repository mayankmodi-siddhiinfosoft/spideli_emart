// Client point 67 and spec F67 (23 Dec 2026): Finance > Wallet > Convert
// shows, under the two currencies, the rate of From -> To ("1 EUR = 655.957
// XAF", the inverse after a swap) with its source and age; a live preview
// that is the conversion itself (same function, fee and rounding as posted);
// a swap button; "Today's rates", every pair of the region's currencies,
// read live and judged as the conversion judges its own rate (fresh; too old
// to convert, with its date; or none published), a tap picking the pair; no
// old rate shown as current. The rate is read again before writing: when it
// moved, nothing is written and the new figures are confirmed again.
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/screen_ui/finance/finance_widgets.dart';
import 'package:customer/screen_ui/finance/wallet_screens.dart';
import 'package:customer/service/finance_payment_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/finance_wallet_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/app_them_data.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_rules.dart' show FinanceMoney, ltr;
import 'package:customer/utils/finance_wallet_rules.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _region = 'yaounde';

/// The region's wallet settings: XAF, EUR and USD convert into each other,
/// 1 % fee, rates up to 48 hours old (the QA settings).
const Map<String, dynamic> _wallet = {
  'regionId': _region,
  'module': 'wallet',
  'enabled': true,
  'currencies': ['XAF', 'EUR', 'USD'],
  'convert': {
    'enabled': true,
    'currencies': ['XAF', 'EUR', 'USD'],
    'feePercent': 1,
    'maxRateAgeHours': 48,
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeFirebaseFirestore db;

  /// A rate as the admin panel publishes it: 1 [from] = [rate] [to], [age] old.
  Future<void> post(String id, String from, String to, double rate, Duration age, {String source = 'BEAC'}) => db.doc('exchange_rate_snapshots/$id').set({
        'from': from,
        'to': to,
        'pair': '${from}_$to',
        'rate': rate,
        'source': source,
        'kind': 'official',
        'observedAt': Timestamp.fromDate(DateTime.now().subtract(age)),
        'createdBy': 'admin:1',
      });

  /// The platform accounts a conversion posts through, and a EUR wallet of 50.00 EUR.
  Future<void> ledger() async {
    for (final String cur in ['EUR', 'XAF']) {
      await db.doc('financial_accounts/platform_$cur').set({'id': 'platform_$cur', 'kind': 'platform', 'currency': cur, 'status': 'active', 'balance': 0});
    }
    await db.doc('financial_accounts/wallet_me_EUR').set({
      'id': 'wallet_me_EUR',
      'userId': 'me',
      'kind': 'wallet',
      'status': 'active',
      'currency': 'EUR',
      'balance': 5000,
      'normalSide': 'credit',
    });
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    TransactionGuard.reset();
    EasyLoading.instance.animationDuration = Duration.zero;
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    FinanceService.debugUid = 'me';
    FinanceService.debugDb = db;
    FinancePaymentService.debugDb = db;
    TransactionGuard.db = () => db;
    TransactionGuard.uid = () => 'me';
    NetworkMonitor.probe = () async => true;
    FinanceRegion.uidSource = () => 'me';
    await db.doc('users/me').set({'id': 'me', 'regionIds': [_region], 'kycLevel': 'basic'});
    Constant.userModel = UserModel(id: 'me', regionIds: [_region]);
    await db.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'isActive': true});
    await db.doc('regions/$_region').set({'id': _region, 'name': 'Yaounde', 'currencyId': 'xaf', 'financeEnabled': true, 'publish': true});
    await RegionService.ensureLoaded(force: true);
    await FinanceRegion.choose(_region);
    await db.doc('finance_settings/${_region}_wallet').set(_wallet);
    await db.doc('financial_accounts/wallet_me_XAF').set({
      'id': 'wallet_me_XAF',
      'userId': 'me',
      'kind': 'wallet',
      'status': 'active',
      'currency': 'XAF',
      'balance': 500000,
      'normalSide': 'credit',
    });
  });

  tearDown(() {
    FinanceService.debugUid = null;
    FinanceService.debugDb = null;
    FinancePaymentService.debugDb = null;
    TransactionGuard.reset();
    Constant.userModel = null;
  });

  group('reading the rates', () {
    test('the newest snapshot of both directions of each pair of From, with its id; nothing else', () async {
      await post('e_old', 'EUR', 'XAF', 655.9, const Duration(hours: 5));
      await post('e1', 'EUR', 'XAF', 655.957, const Duration(hours: 2));
      await post('u1', 'XAF', 'USD', 0.001657, const Duration(hours: 3));
      await post('eu1', 'EUR', 'USD', 1.0825, const Duration(hours: 1));
      final docs = await FinanceWalletService.rateSnapshots('XAF', ['EUR', 'USD']).first;
      expect(docs.map((d) => d['id']), unorderedEquals(['e1', 'u1']), reason: 'EUR_USD is not a pair of XAF');
      expect(await FinanceWalletService.rateSnapshots('XAF', const []).first, isEmpty);
    });

    test('kept current: a rate published while the screen is open arrives by itself', () async {
      await post('e1', 'EUR', 'XAF', 655.957, const Duration(hours: 72));
      final seen = <List<Object?>>[];
      final sub = FinanceWalletService.rateSnapshots('XAF', ['EUR']).listen((docs) => seen.add([for (final d in docs) d['id']]));
      await pumpEventQueue();
      await post('e2', 'EUR', 'XAF', 655.957, const Duration(minutes: 5));
      await pumpEventQueue();
      await sub.cancel();
      expect(seen.first, ['e1']);
      expect(seen.last, ['e2']);
    });

    test("F67: today's rates read every pair of the region's currencies, both directions, and nothing else", () async {
      await post('e1', 'EUR', 'XAF', 655.957, const Duration(hours: 2));
      await post('u1', 'XAF', 'USD', 0.001657, const Duration(hours: 3));
      await post('eu1', 'EUR', 'USD', 1.0825, const Duration(hours: 1));
      await post('g1', 'GBP', 'XAF', 780.1, const Duration(hours: 1));
      final docs = await FinanceWalletService.allRateSnapshots(['XAF', 'EUR', 'USD']).first;
      expect(docs.map((d) => d['id']), unorderedEquals(['e1', 'u1', 'eu1']), reason: 'GBP is not a currency of the region');
      expect(await FinanceWalletService.allRateSnapshots(const ['XAF']).first, isEmpty);
    });

    test('F67: the rate line in the conversion\'s direction, at most 4 decimals or 4 significant digits; every pair once', () {
      expect(WalletRules.rateLine('EUR', 'XAF', 655.957), '1 EUR = 655.957 XAF');
      expect(WalletRules.rateLine('XAF', 'EUR', 1 / 655.957), '1 XAF = 0.001524 EUR (1 EUR = 655.957 XAF)');
      expect(WalletRules.rateLine('EUR', 'USD', 1.08254), '1 EUR = 1.0825 USD');
      expect(WalletRules.rateValue(655.95712), '655.9571');
      expect(WalletRules.rateValue(0.5), '0.5');
      expect(WalletRules.rateValue(0.0123456), '0.01235');
      expect(WalletRules.rateValue(1234.5), '1 234.5');
      expect(WalletRules.rateValue(double.nan), '-');
      expect(WalletRules.pairsOf(['XAF', 'EUR', 'USD', 'EUR']), [('XAF', 'EUR'), ('XAF', 'USD'), ('EUR', 'USD')]);
    });

    test('F67 §3.6: the rate is read again before writing; moved, nothing is written and the new figures come back to confirm', () async {
      final config = WalletConfig.parse(_wallet)!;
      await ledger();
      await post('e1', 'EUR', 'XAF', 655.957, const Duration(hours: 2));
      final WalletConversion shown = WalletRules.conversion(amount: 1000, from: 'EUR', to: 'XAF', rate: 655.957, feePercent: 1)!;
      expect((shown.fee, shown.receive), (10, 6493), reason: '10.00 EUR: 0.10 EUR fee, 9.90 EUR x 655.957 rounded down');
      await post('e2', 'EUR', 'XAF', 650, const Duration(minutes: 1));
      final Object? refused = await FinanceWalletService.convert(config: config, from: 'EUR', to: 'XAF', amount: 1000, expected: shown).then<Object?>((_) => null, onError: (Object e) => e);
      expect(refused, isA<WalletRateChanged>().having((e) => e.reason, 'reason', 'state_changed'));
      final WalletRateChanged moved = refused! as WalletRateChanged;
      expect((moved.conversion.rate, moved.conversion.fee, moved.conversion.receive, moved.rate.id), (650.0, 10, 6435, 'e2'));
      expect((await db.collection('wallet_operations').get()).docs, isEmpty);

      final reply = await FinanceWalletService.convert(config: config, from: 'EUR', to: 'XAF', amount: 1000, expected: moved.conversion);
      final op = (await db.doc('wallet_operations/${reply['operationId']}').get()).data()!;
      expect((op['amount'], op['fee'], op['receiveAmount'], op['rateSnapshotId']), (1000, 10, 6435, 'e2'), reason: 'exactly the previewed figures');
    });

    test('the conversion still refuses a rate too old to convert, and one never published', () async {
      final config = WalletConfig.parse(_wallet)!;
      await post('u1', 'USD', 'XAF', 603.5, const Duration(hours: 72));
      Matcher refused(String reason) => throwsA(isA<FinanceException>().having((e) => e.reason, 'reason', reason));
      await expectLater(FinanceWalletService.convert(config: config, from: 'XAF', to: 'USD', amount: 10000), refused('rate_unavailable'));
      await expectLater(FinanceWalletService.convert(config: config, from: 'EUR', to: 'USD', amount: 1000), refused('rate_unavailable'),
          reason: 'no cross rate through XAF');
      expect((await db.collection('wallet_operations').get()).docs, isEmpty);
    });
  });

  group('the Convert screen', () {
    Widget host(Widget home, {Locale locale = const Locale('en', 'US'), double scale = 1, bool dark = false}) => GetMaterialApp(
          theme: dark ? DsTheme.dark() : DsTheme.light(),
          translationsKeys: {'en_US': enUS, 'fr_FR': frFR, 'ar_AR': arAR},
          locale: locale,
          builder: EasyLoading.init(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
              child: Directionality(textDirection: locale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr, child: child!),
            ),
          ),
          home: home,
        );

    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    void sized(WidgetTester tester, Size size) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
    }

    Finder text(String s) => find.text(s, findRichText: true);
    Finder picker(String label) => find.byWidgetPredicate((w) => w is FinPickerField<String> && w.label == label);
    String? to(WidgetTester tester) => tester.widget<FinPickerField<String>>(picker('To')).value;
    VoidCallback? convertButton(WidgetTester tester) => tester.widget<DsButton>(find.byWidgetPredicate((w) => w is DsButton && w.label == 'Convert')).onPressed;
    const String unavailable = 'Conversion is not available right now. Please try again later.';

    testWidgets('a done conversion quotes its rate as the Convert screen does: 1 EUR = 655.957 XAF, not 1 XAF = 0.001524 EUR', (tester) async {
      sized(tester, const Size(420, 1400));
      await tester.runAsync(() => db.doc('wallet_operations/op_c1').set({
            'id': 'op_c1',
            'userId': 'me',
            'type': 'conversion',
            'status': 'completed',
            'currency': 'XAF',
            'amount': 10000,
            'fee': 100,
            'rate': 1 / 655.957,
            'toCurrency': 'EUR',
            'receiveAmount': 1509,
            'createdAt': Timestamp.fromDate(DateTime(2026, 12, 16, 10)),
          }));
      await tester.pumpWidget(host(const WalletOperationScreen(operationId: 'op_c1')));
      await settle(tester);
      expect(text(ltr('1 EUR = 655.957 XAF')), findsOneWidget);
      expect(find.textContaining('1 XAF ='), findsNothing);
      expect(tester.takeException(), isNull);
    });

    /// Opens "Today's rates" (F67 §3.4: closed until asked).
    Future<void> openRates(WidgetTester tester, {String show = 'Show'}) async {
      await tester.ensureVisible(text(show));
      await tester.tap(text(show));
      await settle(tester);
    }

    String line(String s) => ltr(s);
    String money(int minor, String currency) => FinanceMoney.format(minor, currency);

    testWidgets("the client's screen: XAF -> EUR whose rate is too old says why, and a rate published meanwhile unblocks it", (tester) async {
      sized(tester, const Size(420, 1400));
      await post('e_old', 'EUR', 'XAF', 655.957, const Duration(hours: 72));
      await tester.pumpWidget(host(const WalletConvertScreen(from: 'XAF')));
      await settle(tester);
      expect(to(tester), 'EUR');
      // F67 §3.5: no old rate shown as if it were current.
      expect(text(unavailable), findsOneWidget, reason: 'the conversion still waits for a fresh rate');
      expect(find.byKey(const Key('convert_rate_line')), findsNothing);
      expect(text('To continue: Amount, Rate'), findsOneWidget);
      expect(convertButton(tester), isNull);
      // "Today's rates", closed, then every pair of the region and why it cannot be used.
      expect(text("TODAY'S RATES"), findsOneWidget);
      expect(text(ltr('1 EUR')), findsNothing);
      await openRates(tester);
      expect(text(ltr('1 EUR')), findsOneWidget);
      expect(text(ltr('655.957 XAF')), findsOneWidget);
      expect(text('Too old to convert'), findsOneWidget);
      expect(find.textContaining('Source: BEAC · \u2066'), findsOneWidget, reason: 'its date, older than 48 h');
      expect(text(ltr('USD / XAF')), findsOneWidget);
      expect(text(ltr('USD / EUR')), findsOneWidget, reason: 'a pair without From is listed too');
      expect(text('No exchange rate is published yet.'), findsNWidgets(2));
      expect(text('Tap a rate to convert between its two currencies.'), findsOneWidget);
      expect(FinStatus.tone('stale'), DsTone.warning, reason: 'amber, with its clock icon and words');
      expect(tester.widget<FinStatusChip>(find.byType(FinStatusChip)).status, 'stale');

      // The admin publishes a fresh rate: the screen follows without leaving it.
      await post('e_new', 'EUR', 'XAF', 655.957, const Duration(hours: 2));
      await settle(tester);
      expect(text(unavailable), findsNothing);
      expect(text('Too old to convert'), findsNothing);
      expect(text(line('1 XAF = 0.001524 EUR (1 EUR = 655.957 XAF)')), findsOneWidget, reason: 'the rate line, under the two currencies');
      expect(text('Source: BEAC · updated 2 h ago'), findsOneWidget);
      expect(text('SUMMARY'), findsNothing, reason: 'no amount yet');
      expect(text('To continue: Amount'), findsOneWidget);
    });

    testWidgets('F67: the rate line, the live preview as posted, the confirmation; a tap on a too old rate picks it and says why', (tester) async {
      sized(tester, const Size(420, 1400));
      await post('e1', 'EUR', 'XAF', 655.957, const Duration(hours: 2));
      await post('u_old', 'USD', 'XAF', 603.5, const Duration(hours: 72), source: 'fxapi.app');
      await tester.pumpWidget(host(const WalletConvertScreen(from: 'XAF')));
      await settle(tester);
      expect(text(unavailable), findsNothing);
      expect(text(line('1 XAF = 0.001524 EUR (1 EUR = 655.957 XAF)')), findsOneWidget);
      expect(text('Source: BEAC · updated 2 h ago'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '10000');
      await settle(tester);
      // The preview is the conversion itself: 1 % of 10 000 XAF, then 9 900 XAF / 655.957 rounded down.
      final WalletConversion posted = WalletRules.conversion(amount: 10000, from: 'XAF', to: 'EUR', rate: 1 / 655.957, feePercent: 1)!;
      expect(posted.receive, 1509);
      expect(text('You convert ${money(10000, 'XAF')} → you receive ${money(1509, 'EUR')}'), findsOneWidget);
      expect(text('Fee (${ltr('1 %')})'), findsOneWidget);
      expect(text(money(100, 'XAF')), findsOneWidget, reason: 'the fee, 1 %');
      expect(convertButton(tester), isNotNull);

      await tester.tap(find.byWidgetPredicate((w) => w is DsButton && w.label == 'Convert'));
      await settle(tester);
      expect(text('Convert?'), findsOneWidget);
      expect(text(line('1 XAF = 0.001524 EUR (1 EUR = 655.957 XAF)')), findsNWidgets(2), reason: 'the confirmation writes it as the rate line does');
      await tester.tap(text('Not now'));
      await settle(tester);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(text('Convert?'), findsNothing);
      expect((await tester.runAsync(() => db.collection('wallet_operations').get()))!.docs, isEmpty);

      // A tap on the USD rate converts into USD: too old, so nothing to confirm.
      await openRates(tester);
      await tester.tap(text(ltr('1 USD')));
      await settle(tester);
      expect(to(tester), 'USD');
      expect(text(unavailable), findsOneWidget);
      expect(text('SUMMARY'), findsNothing, reason: 'no figures at an old rate');
      expect(text('To continue: Rate'), findsOneWidget);
      expect(convertButton(tester), isNull);
      expect(find.byWidgetPredicate((w) => w is Icon && w.icon == Icons.check_rounded && w.semanticLabel == 'Selected'), findsOneWidget,
          reason: 'the rate of From and To, ticked');

      // A fresh USD rate is published: converted into USD at once.
      await post('u_new', 'USD', 'XAF', 603.5, const Duration(minutes: 10), source: 'fxapi.app');
      await settle(tester);
      expect(text('Too old to convert'), findsNothing);
      expect(text(unavailable), findsNothing);
      expect(text(line('1 XAF = 0.001657 USD (1 USD = 603.5 XAF)')), findsOneWidget);
      expect(text('Source: fxapi.app · updated 10 min ago'), findsOneWidget);
      expect(text('You convert ${money(10000, 'XAF')} → you receive ${money(1640, 'USD')}'), findsOneWidget, reason: '9 900 XAF / 603.5, rounded down');
      expect(convertButton(tester), isNotNull);

      // Back to EUR with a tap on its rate.
      await tester.tap(text(ltr('1 EUR')));
      await settle(tester);
      expect(to(tester), 'EUR');
      expect(text('You convert ${money(10000, 'XAF')} → you receive ${money(1509, 'EUR')}'), findsOneWidget);
    });

    testWidgets('F67 §3.3: the swap button reverses the currencies and shows the inverse rate, with no new read', (tester) async {
      sized(tester, const Size(420, 1400));
      await post('e1', 'EUR', 'XAF', 655.957, const Duration(minutes: 12), source: 'fxapi.app');
      await tester.pumpWidget(host(const WalletConvertScreen(from: 'EUR')));
      await settle(tester);
      expect(to(tester), 'XAF');
      expect(text(line('1 EUR = 655.957 XAF')), findsOneWidget, reason: 'the spec: 1 EUR = 655.957 XAF');
      expect(text('Source: fxapi.app · updated 12 min ago'), findsOneWidget);

      await tester.tap(find.byKey(const Key('convert_swap')));
      await settle(tester);
      expect(tester.widget<FinPickerField<String>>(picker('From')).value, 'XAF');
      expect(to(tester), 'EUR');
      expect(text(line('1 XAF = 0.001524 EUR (1 EUR = 655.957 XAF)')), findsOneWidget, reason: 'the inverse rate');
      expect(text(line('1 EUR = 655.957 XAF')), findsNothing);

      await tester.tap(find.byKey(const Key('convert_swap')));
      await settle(tester);
      expect(tester.widget<FinPickerField<String>>(picker('From')).value, 'EUR');
      expect(text(line('1 EUR = 655.957 XAF')), findsOneWidget);
      expect(tester.widget<IconButton>(find.byKey(const Key('convert_swap'))).tooltip, 'Swap currencies');
    });

    testWidgets('every pair of the region, no cross rate: a pair nobody publishes says so, and a tap picks its two currencies', (tester) async {
      sized(tester, const Size(420, 1400));
      await post('e1', 'EUR', 'XAF', 655.957, const Duration(hours: 2));
      await post('u1', 'USD', 'XAF', 603.5, const Duration(hours: 3));
      await tester.pumpWidget(host(const WalletConvertScreen(from: 'XAF')));
      await settle(tester);
      await openRates(tester);
      expect(text(ltr('1 EUR')), findsOneWidget);
      expect(text(ltr('1 USD')), findsOneWidget);
      expect(text(ltr('USD / EUR')), findsOneWidget);
      expect(text('No exchange rate is published yet.'), findsOneWidget, reason: 'EUR/USD is never worked out through XAF');

      tester.widget<FinPickerField<String>>(picker('From')).onChanged('EUR');
      await settle(tester);
      expect(to(tester), 'XAF');
      expect(text(line('1 EUR = 655.957 XAF')), findsOneWidget, reason: 'the pair as published');
      expect(text(ltr('1 USD')), findsOneWidget, reason: "today's rates stay those of the region");

      await tester.tap(text(ltr('USD / EUR')));
      await settle(tester);
      expect(tester.widget<FinPickerField<String>>(picker('From')).value, 'EUR', reason: 'From is one of the two: kept');
      expect(to(tester), 'USD');
      expect(text(unavailable), findsOneWidget);
      expect(text('To continue: Amount, Rate'), findsOneWidget);

      // A pair without From: both currencies are picked.
      await tester.tap(text(ltr('1 USD')));
      await settle(tester);
      expect(tester.widget<FinPickerField<String>>(picker('From')).value, 'XAF');
      expect(to(tester), 'USD');
      expect(text(line('1 XAF = 0.001657 USD (1 USD = 603.5 XAF)')), findsOneWidget);
    });

    testWidgets('a currency the admin adds while the screen is open: its published rate is read too, and it converts', (tester) async {
      // While the Finance dashboard is open the settings are live: FinConfig
      // reloads them and keeps the form as it is.
      FinanceRegion.retain();
      addTearDown(FinanceRegion.release);
      await db.doc('finance_settings/${_region}_wallet').set({
        ..._wallet,
        'convert': {...(_wallet['convert'] as Map<String, dynamic>), 'currencies': ['XAF', 'EUR']},
      });
      sized(tester, const Size(420, 1400));
      await post('e1', 'EUR', 'XAF', 655.957, const Duration(hours: 2));
      await post('u1', 'USD', 'XAF', 603.5, const Duration(hours: 1));
      await tester.pumpWidget(host(const WalletConvertScreen(from: 'XAF')));
      await settle(tester);
      await openRates(tester);
      expect(text(ltr('1 EUR')), findsOneWidget);
      expect(text(ltr('1 USD')), findsNothing, reason: 'USD is not converted in this region yet');

      await tester.runAsync(() => db.doc('finance_settings/${_region}_wallet').set(_wallet));
      await settle(tester);
      await settle(tester);
      expect(text(ltr('1 USD')), findsOneWidget, reason: 'its rate is published: never "No exchange rate is published yet."');
      expect(text(ltr('603.5 XAF')), findsOneWidget);
      expect(text(ltr('USD / EUR')), findsOneWidget);

      await tester.tap(text(ltr('1 USD')));
      await settle(tester);
      expect(to(tester), 'USD');
      expect(text(unavailable), findsNothing);
      expect(text(line('1 XAF = 0.001657 USD (1 USD = 603.5 XAF)')), findsOneWidget);
    });

    testWidgets('F67 §3.6: the rate moves between the confirmation and the writing: nothing is written, the new figures are confirmed again', (tester) async {
      sized(tester, const Size(420, 1400));
      await tester.runAsync(ledger);
      await post('e1', 'EUR', 'XAF', 655.957, const Duration(hours: 2));
      await tester.pumpWidget(host(const WalletConvertScreen(from: 'EUR')));
      await settle(tester);
      await tester.enterText(find.byType(TextField), '10');
      await settle(tester);
      // The spec's example: 10.00 EUR at 655.957, 1 % fee taken in EUR as posted.
      expect(text('You convert ${money(1000, 'EUR')} → you receive ${money(6493, 'XAF')}'), findsOneWidget);
      expect(text(money(10, 'EUR')), findsOneWidget, reason: 'the fee: 1 % of 10.00 EUR');

      await tester.tap(find.byWidgetPredicate((w) => w is DsButton && w.label == 'Convert'));
      await settle(tester);
      expect(text('Convert?'), findsOneWidget);
      expect(text('The exchange rate changed. Please check the new amounts and confirm again.'), findsNothing);

      // The admin posts another rate while the confirmation is open.
      await post('e2', 'EUR', 'XAF', 650, const Duration(minutes: 1));
      await tester.tap(find.byWidgetPredicate((w) => w is DsButton && w.label == 'Convert').last);
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect((await tester.runAsync(() => db.collection('wallet_operations').get()))!.docs, isEmpty, reason: 'nothing written at the old rate');
      expect(text('Convert?'), findsOneWidget, reason: 'asked again');
      expect(text('The exchange rate changed. Please check the new amounts and confirm again.'), findsOneWidget);
      expect(text(line('1 EUR = 650 XAF')), findsNWidgets(2), reason: 'the new rate, on the screen and in the confirmation');
      expect(text(money(6435, 'XAF')), findsWidgets, reason: '9.90 EUR x 650');

      await tester.tap(find.byWidgetPredicate((w) => w is DsButton && w.label == 'Convert').last);
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      final ops = (await tester.runAsync(() => db.collection('wallet_operations').get()))!.docs;
      expect(ops, hasLength(1));
      expect(ops.single.data()['receiveAmount'], 6435, reason: 'exactly the figures confirmed');
      expect(ops.single.data()['fee'], 10);
      expect(ops.single.data()['rateSnapshotId'], 'e2');
    });

    testWidgets('in French', (tester) async {
      sized(tester, const Size(420, 1400));
      await post('e1', 'EUR', 'XAF', 655.957, const Duration(hours: 2));
      await post('u_old', 'USD', 'XAF', 603.5, const Duration(hours: 72));
      await tester.pumpWidget(host(const WalletConvertScreen(from: 'XAF'), locale: const Locale('fr', 'FR')));
      await settle(tester);
      expect(text('Source: BEAC · mis à jour il y a 2 h'), findsOneWidget);
      expect(text(line('1 XAF = 0.001524 EUR (1 EUR = 655.957 XAF)')), findsOneWidget);
      expect(tester.widget<IconButton>(find.byKey(const Key('convert_swap'))).tooltip, 'Inverser les devises');
      await tester.enterText(find.byType(TextField), '10000');
      await settle(tester);
      expect(text('Vous convertissez ${money(10000, 'XAF')} → vous recevez ${money(1509, 'EUR')}'), findsOneWidget);
      expect(text('Frais (${ltr('1 %')})'), findsOneWidget);
      expect(text('TAUX DU JOUR'), findsOneWidget);
      await openRates(tester, show: 'Afficher');
      expect(text('Trop ancien'), findsOneWidget);
      expect(text('Appuyez sur un taux pour convertir entre ses deux devises.'), findsOneWidget);
      expect(text('Source: BEAC · Il y a 2 h'), findsOneWidget);
      expect(text('Masquer'), findsOneWidget);
    });

    testWidgets('in Arabic on a small phone with large text: nothing overflows and the rates read left to right', (tester) async {
      sized(tester, const Size(360, 740));
      await post('e1', 'EUR', 'XAF', 655.957, const Duration(hours: 2));
      await post('u_old', 'USD', 'XAF', 603.5, const Duration(hours: 72));
      await tester.pumpWidget(host(const WalletConvertScreen(from: 'XAF'), locale: const Locale('ar', 'AR'), scale: 1.3));
      await settle(tester);
      expect(text(line('1 XAF = 0.001524 EUR (1 EUR = 655.957 XAF)')), findsOneWidget);
      expect(text('المصدر: BEAC · حُدِّث منذ 2 ساعات'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '10000');
      await settle(tester);
      await tester.scrollUntilVisible(find.byKey(const Key('convert_preview')), 200, scrollable: find.byType(Scrollable).first);
      await settle(tester);
      expect(text('تحوّل ${money(10000, 'XAF')} ← تستلم ${money(1509, 'EUR')}'), findsOneWidget);
      await openRates(tester, show: 'عرض');
      await tester.scrollUntilVisible(text('اضغط على سعر للتحويل بين عملتيه.'), 200, scrollable: find.byType(Scrollable).first);
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(text('أسعار اليوم'.toUpperCase()), findsOneWidget);
      expect(text(ltr('655.957 XAF')), findsOneWidget);
      expect(text(ltr('603.5 XAF')), findsOneWidget);
      expect(text('قديم جدًا'), findsOneWidget);
    });

    // With the app's own font, as on a phone (the test font is much wider).
    // "Trop ancien pour convertir" was cut to "Trop ancien pour conv..." on
    // 375-430 dp phones and pushed the rate's date past the three lines of
    // its row.
    Future<void> loadAppFont(WidgetTester tester) => tester.runAsync(() async {
          final FontLoader font = FontLoader(AppThemeData.fontFamily);
          for (final String weight in ['regular', 'medium', 'semi_bold', 'bold']) {
            font.addFont(Future.value(ByteData.sublistView(File('assets/fonts/essential_sans_$weight.otf').readAsBytesSync())));
          }
          await font.load();
        });

    for (final (width, scale, dark) in const [(375.0, 1.0, false), (393.0, 1.0, true), (412.0, 1.15, false)]) {
      testWidgets('in French on a $width dp phone, text x$scale${dark ? ', dark' : ''}: the too old chip and the date of the rate are not cut', (tester) async {
        await loadAppFont(tester);
        sized(tester, Size(width, 1400));
        await post('e1', 'EUR', 'XAF', 655.957, const Duration(hours: 2));
        await post('u_old', 'USD', 'XAF', 603.5, const Duration(hours: 72), source: 'fxapi.app');
        await tester.pumpWidget(host(const WalletConvertScreen(from: 'XAF'), locale: const Locale('fr', 'FR'), scale: scale, dark: dark));
        await settle(tester);
        await openRates(tester, show: 'Afficher');
        expect(tester.takeException(), isNull);
        expect(text('Trop ancien'), findsOneWidget);
        expect(find.textContaining('Source: fxapi.app · \u2066'), findsOneWidget);
        final cut = [
          for (final p in tester.renderObjectList<RenderParagraph>(find.byType(RichText)))
            if (p.didExceedMaxLines) p.text.toPlainText(),
        ];
        expect(cut, isEmpty);
      });
    }
  });
}
