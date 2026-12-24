import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/wallet_controller.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/screen_ui/commodities/my_commodities_screen.dart';
import 'package:customer/screen_ui/multi_vendor_service/wallet_screen/wallet_screen.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/localization_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/commodities_rules.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart' show Intl;

/// The wallet history's lines (23 Dec 2026): the date in the app's language
/// as the Finance wallet writes it ("16 déc. 2026, 22:34"; it read "déc. 16,
/// 2026 10:34 PM", English order with French words), and a Commodities line
/// (its ids name a deal, never an order) opens My deals on that deal instead
/// of nothing.
void main() {
  late String Function() uidBefore;
  CurrencyModel? currencyBefore;

  setUpAll(() => initializeDateFormatting());

  setUp(() {
    FireStoreUtils.fireStore = FakeFirebaseFirestore();
    uidBefore = TransactionGuard.uid;
    TransactionGuard.uid = () => 'me';
    currencyBefore = Constant.currencyModel;
    Constant.currencyModel = CurrencyModel(symbol: 'FCFA', decimal: 0, symbolatright: true);
  });

  tearDown(() {
    TransactionGuard.uid = uidBefore;
    Constant.currencyModel = currencyBefore;
    Intl.defaultLocale = null;
    Get.locale = null;
  });

  WalletTransactionModel sale({String id = 'com_cmdd_1_s', String? orderId = 'cmdd_1', String? serviceType = 'commodities-service'}) => WalletTransactionModel(
        id: id,
        userId: 'me',
        amount: 18050,
        isTopup: true,
        orderId: orderId,
        paymentMethod: 'wallet',
        paymentStatus: 'success',
        note: 'Commodities sale',
        serviceType: serviceType,
        date: Timestamp.fromDate(DateTime(2026, 12, 16, 22, 34)),
      );

  group('ComWalletLine', () {
    test('a sale, a payment, a refund, a line naming a deal: Commodities, with the deal', () {
      expect([ComWalletLine.isCommodities(sale()), ComWalletLine.dealId(sale())], [true, 'cmdd_1']);
      final WalletTransactionModel bare = sale(id: 'com_cmdd_2_b', orderId: '', serviceType: null);
      expect([ComWalletLine.isCommodities(bare), ComWalletLine.dealId(bare)], [true, 'cmdd_2']);
      final WalletTransactionModel refund = sale(id: 'refund_com_cmdd_3', orderId: null, serviceType: null);
      expect([ComWalletLine.isCommodities(refund), ComWalletLine.dealId(refund)], [true, 'cmdd_3']);
      final WalletTransactionModel byOrder = sale(id: 'x9', orderId: 'cmdd_4', serviceType: null);
      expect([ComWalletLine.isCommodities(byOrder), ComWalletLine.dealId(byOrder)], [true, 'cmdd_4']);
    });

    test('any other line: not Commodities; a malformed id names no deal', () {
      final WalletTransactionModel referral = sale(id: 'referral_o1', orderId: 'o1', serviceType: null);
      expect(ComWalletLine.isCommodities(referral), isFalse);
      expect(ComWalletLine.isCommodities(sale(id: 'carpool_x', orderId: 'cpb_1', serviceType: 'carpool-service')), isFalse);
      expect(ComWalletLine.dealId(sale(id: 'com_a/b_s', orderId: '')), isNull);
      expect(ComWalletLine.dealId(sale(id: 'whatever', orderId: '', serviceType: 'commodities-service')), isNull);
    });
  });

  testWidgets('the line\'s date in French: "16 déc. 2026, 22:34"; in English "16 Dec 2026, 22:34"', (tester) async {
    addTearDown(Get.reset);
    final WalletController controller = WalletController();
    Future<void> pump(Locale locale) async {
      Intl.defaultLocale = locale.languageCode;
      await tester.pumpWidget(GetMaterialApp(
        key: ValueKey(locale),
        theme: DsTheme.light(),
        translations: LocalizationService(),
        locale: locale,
        home: Scaffold(body: Builder(builder: (context) => const WalletScreen().transactionCard(context, controller, sale()))),
      ));
      await tester.pump();
    }

    await pump(const Locale('fr', 'FR'));
    expect(find.textContaining('16 déc. 2026, 22:34'), findsOneWidget);
    expect(find.textContaining('PM'), findsNothing);
    await pump(const Locale('en', 'US'));
    expect(find.textContaining('16 Dec 2026, 22:34'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping the "Commodities sale" line opens My deals on its deal', (tester) async {
    final GlobalKey<NavigatorState> keyBefore = Get.key;
    addTearDown(() => Get.addKey(keyBefore));
    addTearDown(Get.reset);
    final GlobalKey<NavigatorState> nav = GlobalKey<NavigatorState>();
    Get.addKey(nav);
    final WalletController controller = WalletController();
    await tester.pumpWidget(MaterialApp(
      theme: DsTheme.light(),
      home: _RecordingNavigator(
        key: nav,
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (context) => Scaffold(body: const WalletScreen().transactionCard(context, controller, sale())),
        ),
      ),
    ));
    await tester.tap(find.text('Commodities sale'));
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final List<Route<dynamic>> pushed = (nav.currentState! as _RecordingNavigatorState).pushed;
    expect(pushed, hasLength(1));
    final Widget page = (pushed.single as GetPageRoute<dynamic>).page!();
    expect(page, isA<MyCommoditiesScreen>());
    expect([(page as MyCommoditiesScreen).initialTab, page.focusDealId], [MyCommoditiesTab.deals, 'cmdd_1']);
    expect(tester.takeException(), isNull);
  });
}

/// A navigator that records what is pushed on it and opens nothing.
class _RecordingNavigator extends Navigator {
  const _RecordingNavigator({super.key, super.onGenerateRoute});

  @override
  NavigatorState createState() => _RecordingNavigatorState();
}

class _RecordingNavigatorState extends NavigatorState {
  final List<Route<dynamic>> pushed = [];

  @override
  Future<T?> push<T extends Object?>(Route<T> route) {
    pushed.add(route);
    return Future<T?>.value();
  }
}
