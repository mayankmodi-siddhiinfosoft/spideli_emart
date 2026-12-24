import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spideliprovider/controller/subscription_controller.dart';
import 'package:spideliprovider/lang/app_en.dart';
import 'package:spideliprovider/model/currency_model.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/services/region_service.dart';
import 'package:spideliprovider/utils/transaction_guard.dart';

/// 21 Dec 2026: the Stripe sheet charges now (no custom flow), and its
/// payment intent is in US cents whatever the provider's currency: a 5000 XAF
/// plan would have been charged 5000 USD. Stripe takes plans priced in USD
/// only, until this app charges its own currency as the customer app does.

/// The plan checkout with its success step counted instead of written to
/// Firestore. Built directly, so onInit (Firebase) never runs.
class _PlanCheckout extends SubscriptionController {
  int plansGiven = 0;

  @override
  Future<void> setOrder() async => plansGiven++;
}

void main() {
  final List<http.Request> sent = [];
  CurrencyModel? globalBefore;
  String? regionBefore;
  late Future<bool> Function() probeBefore;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    globalBefore = RegionService.globalCurrency;
    regionBefore = RegionService.providerRegionId;
    probeBefore = NetworkMonitor.probe;
    NetworkMonitor.probe = () async => true;
    sent.clear();
  });

  tearDown(() {
    RegionService.globalCurrency = globalBefore;
    RegionService.providerRegionId = regionBefore;
    NetworkMonitor.probe = probeBefore;
    TransactionGuard.reset();
    Get.reset();
  });

  /// A plan of [amount] paid by Stripe by a provider whose live currency is
  /// [currency]. Stripe refuses the intent, so no sheet opens.
  Future<_PlanCheckout> pay(WidgetTester tester, String currency, String amount) async {
    await tester.pumpWidget(GetMaterialApp(translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), builder: EasyLoading.init(), home: const Scaffold(body: Text('plans'))));
    // No region of the provider: the live currency is the global one.
    RegionService.providerRegionId = null;
    RegionService.globalCurrency = CurrencyModel(id: currency.toLowerCase(), code: currency, symbol: currency, decimal: currency == 'USD' ? 2 : 0);
    final _PlanCheckout plan = _PlanCheckout()
      ..selectedPaymentMethod.value = 'stripe'
      ..userModel.value = User(id: 'p1', firstName: 'Ada', lastName: 'Provider');
    final MockClient stripe = MockClient((http.Request request) async {
      sent.add(request);
      return http.Response(jsonEncode({'error': {'message': 'test'}}), 400);
    });
    final Future<void> done = http.runWithClient(() => plan.stripeMakePayment(amount: amount), () => stripe);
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
    final _PlanCheckout plan = await pay(tester, 'XAF', '5000');
    expect(sent, isEmpty, reason: 'no payment intent of 500000 US cents');
    expect(find.text('Stripe cannot take payments in this currency. Choose another payment method.'), findsOneWidget);
    expect(plan.plansGiven, 0);
    await toastsGone(tester);
  });

  testWidgets('a plan priced in USD: Stripe is asked for the price in US cents', (tester) async {
    final _PlanCheckout plan = await pay(tester, 'USD', '12.50');
    expect(sent.single.url.host, 'api.stripe.com');
    expect([sent.single.bodyFields['amount'], sent.single.bodyFields['currency']], ['1250', 'USD']);
    expect(plan.plansGiven, 0, reason: 'the intent was refused: nothing paid');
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
