import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vendor/controller/subscription_controller.dart';
import 'package:vendor/lang/app_en.dart';
import 'package:vendor/models/currency_model.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/utils/region_service.dart';
import 'package:vendor/utils/store_money.dart';
import 'package:vendor/utils/transaction_guard.dart';

/// 21 Dec 2026: the Stripe sheet charges now (no custom flow), and its
/// payment intent is in US cents whatever the store's currency: a 15000 XAF
/// plan would have been charged 15000 USD. Stripe takes plans priced in USD
/// only, until this app charges its own currency as the customer app does.

/// The plan checkout with its success step counted instead of written to
/// Firestore. Built directly, so onInit (Firestore too) never runs.
class _PlanCheckout extends SubscriptionController {
  int placed = 0;

  @override
  Future<void> recordPaid(StorePlanPurchase purchase, {bool pageCloses = false}) async {
    placed++;
  }
}

void main() {
  final List<http.Request> sent = [];
  CurrencyModel? globalBefore;
  String? regionBefore;
  late String Function() uidBefore;
  late Future<bool> Function() probeBefore;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    globalBefore = RegionService.globalCurrency;
    regionBefore = RegionService.storeRegionId;
    uidBefore = TransactionGuard.uid;
    probeBefore = NetworkMonitor.probe;
    TransactionGuard.uid = () => 'store1';
    NetworkMonitor.probe = () async => true;
    sent.clear();
  });

  tearDown(() {
    RegionService.globalCurrency = globalBefore;
    RegionService.storeRegionId = regionBefore;
    TransactionGuard.uid = uidBefore;
    NetworkMonitor.probe = probeBefore;
    TransactionGuard.reset();
    Get.reset();
  });

  /// A plan of [amount] paid by Stripe by a store whose live currency is
  /// [currency]. Stripe refuses the intent, so no sheet opens.
  Future<_PlanCheckout> pay(WidgetTester tester, String currency, String amount) async {
    await tester.pumpWidget(GetMaterialApp(translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), builder: EasyLoading.init(), home: const Scaffold(body: Text('plans'))));
    // No region of the store: the live currency is the global one.
    RegionService.storeRegionId = null;
    RegionService.globalCurrency = CurrencyModel(id: currency.toLowerCase(), code: currency, symbol: currency, decimalDigits: currency == 'USD' ? 2 : 0);
    final _PlanCheckout plan = _PlanCheckout()
      ..selectedPaymentMethod.value = 'stripe'
      ..userModel.value = UserModel(id: 'store1', firstName: 'Awa', lastName: 'Ngono');
    final StorePlanPurchase purchase = StorePlanPurchase.of(
      user: plan.userModel.value,
      plan: plan.selectedSubscriptionPlan.value,
      section: plan.selectedSectionModel.value,
      method: plan.selectedPaymentMethod.value,
      amount: num.parse(amount),
      userId: 'store1',
    );
    final MockClient stripe = MockClient((http.Request request) async {
      sent.add(request);
      return http.Response(jsonEncode({'error': {'message': 'test'}}), 400);
    });
    final Future<void> done = http.runWithClient(() => plan.stripeMakePayment(amount: amount, purchase: purchase), () => stripe);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await done;
    await tester.pump(const Duration(milliseconds: 300));
    return plan;
  }

  /// The last toast runs out before the test ends.
  Future<void> toastsGone(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  }

  testWidgets('a plan priced in XAF: Stripe is refused before it is asked anything', (tester) async {
    final _PlanCheckout plan = await pay(tester, 'XAF', '15000');
    expect(sent, isEmpty, reason: 'no payment intent of 1500000 US cents');
    expect(find.text('Stripe cannot take payments in this currency. Choose another payment method.'), findsOneWidget);
    expect(plan.placed, 0);
    await toastsGone(tester);
  });

  testWidgets('a plan priced in USD: Stripe is asked for the price in US cents', (tester) async {
    final _PlanCheckout plan = await pay(tester, 'USD', '12.50');
    expect(sent.single.url.host, 'api.stripe.com');
    expect([sent.single.bodyFields['amount'], sent.single.bodyFields['currency']], ['1250', 'USD']);
    expect(plan.placed, 0, reason: 'the intent was refused: nothing paid');
    await toastsGone(tester);
  });

  test('Stripe takes only the currency its intent is in', () {
    expect(SubscriptionController.stripeRefusal('USD'), isNull);
    expect(SubscriptionController.stripeRefusal(' usd'), isNull);
    expect(SubscriptionController.stripeRefusal('XAF'), isNotNull);
    expect(SubscriptionController.stripeRefusal('GNF'), isNotNull);
    expect(SubscriptionController.stripeRefusal(null), isNotNull, reason: 'an unknown currency is not charged as USD');
  });
}
