import 'dart:convert';

import 'package:driver/constant/constant.dart';
import 'package:driver/controllers/wallet_controller.dart';
import 'package:driver/lang/app_en.dart';
import 'package:driver/models/currency_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 21 Dec 2026: the Stripe sheet charges now (no custom flow), and its
/// payment intent is in US cents whatever the driver's currency: a 5000 XAF
/// top-up would have been charged 5000 USD. Stripe takes top-ups in USD
/// only, until this app charges its own currency as the customer app does.
void main() {
  final List<http.Request> sent = [];
  CurrencyModel? currencyBefore;
  late String Function() uidBefore;
  late Future<bool> Function() probeBefore;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    currencyBefore = Constant.currencyModel;
    uidBefore = TransactionGuard.uid;
    probeBefore = NetworkMonitor.probe;
    TransactionGuard.uid = () => 'driver1';
    NetworkMonitor.probe = () async => true;
    sent.clear();
  });

  tearDown(() {
    Constant.currencyModel = currencyBefore;
    TransactionGuard.uid = uidBefore;
    NetworkMonitor.probe = probeBefore;
    TransactionGuard.reset();
    Get.reset();
  });

  /// A Stripe top-up of [amount] by a driver whose live currency is
  /// [currency]. Stripe refuses the intent, so no sheet opens.
  Future<void> topUp(WidgetTester tester, String currency, String amount) async {
    await tester.pumpWidget(GetMaterialApp(translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), builder: EasyLoading.init(), home: const Scaffold(body: Text('top-up'))));
    Constant.currencyModel = CurrencyModel(id: currency.toLowerCase(), code: currency, symbol: currency, decimalDigits: currency == 'USD' ? 2 : 0);
    // Built directly, so onInit (Firestore reads) never runs.
    final WalletController wallet = WalletController()
      ..selectedPaymentMethod.value = 'stripe'
      ..userModel.value = UserModel(id: 'driver1', firstName: 'Jean', lastName: 'Driver');
    final MockClient stripe = MockClient((http.Request request) async {
      sent.add(request);
      return http.Response(jsonEncode({'error': {'message': 'test'}}), 400);
    });
    final Future<void> done = http.runWithClient(() => wallet.stripeMakePayment(amount: amount), () => stripe);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await done;
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// The last toast runs out before the test ends.
  Future<void> toastsGone(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  }

  testWidgets('a top-up in XAF: Stripe is refused before it is asked anything', (tester) async {
    await topUp(tester, 'XAF', '5000');
    expect(sent, isEmpty, reason: 'no payment intent of 500000 US cents');
    expect(find.text('Stripe cannot take payments in this currency. Choose another payment method.'), findsOneWidget);
    await toastsGone(tester);
  });

  testWidgets('a top-up in USD: Stripe is asked for the amount in US cents', (tester) async {
    await topUp(tester, 'USD', '12.50');
    expect(sent.single.url.host, 'api.stripe.com');
    expect([sent.single.bodyFields['amount'], sent.single.bodyFields['currency']], ['1250', 'USD']);
    await toastsGone(tester);
  });

  test('Stripe takes only the currency its intent is in', () {
    expect(WalletController.stripeRefusal('USD'), isNull);
    expect(WalletController.stripeRefusal(' usd'), isNull);
    expect(WalletController.stripeRefusal('XAF'), isNotNull);
    expect(WalletController.stripeRefusal('GNF'), isNotNull);
    expect(WalletController.stripeRefusal(null), isNotNull, reason: 'an unknown currency is not charged as USD');
  });
}
