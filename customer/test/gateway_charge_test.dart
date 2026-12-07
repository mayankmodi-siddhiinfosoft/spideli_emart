import 'dart:convert';
import 'dart:io';

import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/cart_controller.dart';
import 'package:customer/controllers/gateway_checkout_controller.dart';
import 'package:customer/controllers/wallet_controller.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/payment_model/flutter_wave_model.dart';
import 'package:customer/models/payment_model/mercado_pago_model.dart';
import 'package:customer/models/payment_model/mid_trans.dart';
import 'package:customer/models/payment_model/orange_money.dart';
import 'package:customer/models/payment_model/pay_fast_model.dart';
import 'package:customer/models/payment_model/pay_stack_model.dart';
import 'package:customer/models/payment_model/paypal_model.dart';
import 'package:customer/models/payment_model/razorpay_model.dart';
import 'package:customer/models/payment_model/stripe_model.dart';
import 'package:customer/models/payment_model/xendit.dart';
import 'package:customer/models/region_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/screen_ui/multi_vendor_service/wallet_screen/wallet_screen.dart' show PaymentGateway;
import 'package:customer/screen_ui/widgets/gateway_availability.dart';
import 'package:customer/utils/finance_payment_rules.dart';
import 'package:customer/utils/gateway_charge.dart';
import 'package:customer/utils/gateway_purchase.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/region_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
// The gateways are called through package:http's top-level functions (as
// everywhere in lib/); the tests hand them a mock client.
// ignore: depend_on_referenced_packages
import 'package:http/http.dart' as http;
// ignore: depend_on_referenced_packages
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Every customer checkout charges the order's own currency, in the unit each
/// gateway takes (client point 98 audit, 12 Nov 2026). Before, each gateway
/// was given a fixed currency with the order's amount: a 15 000 XAF cart paid
/// by Stripe asked for 15 000 USD.
void main() {
  const String paypalXaf = 'PayPal cannot take payments in XAF. Choose another payment method.';

  group('what each gateway is given', () {
    test('a 15 000 XAF cart: Stripe gets 15000 XAF (no decimals there either), not 15 000 USD', () {
      final GatewayCharge c = GatewayCharge.of('stripe', '15000.0', 'XAF')!;
      expect(c.gateway, FinanceGateways.stripe);
      expect(c.currency, 'XAF');
      expect(c.units, 15000);
    });

    test('Stripe elsewhere: USD in cents, INR in paise', () {
      expect(GatewayCharge.of('stripe', 12.5, 'USD')!.units, 1250);
      expect(GatewayCharge.of('stripe', '105.5', 'INR')!.units, 10550);
      expect(GatewayCharge.of('stripe', '105.5', 'INR')!.currency, 'INR');
    });

    test('Flutterwave and Orange Money take major units, in XAF', () {
      final GatewayCharge fw = GatewayCharge.of('flutterWave', '15000.0', 'XAF')!;
      expect([fw.currency, fw.amount], ['XAF', '15000']);
      final GatewayCharge om = GatewayCharge.of('orangeMoney', '15000.0', 'XAF')!;
      expect([om.currency, om.amount], ['XAF', '15000']);
    });

    test('PayPal: two decimals in its own currencies, never XAF', () {
      final GatewayCharge c = GatewayCharge.of('paypal', '12.5', 'USD')!;
      expect([c.currency, c.amount], ['USD', '12.50']);
      expect(GatewayCharge.of('paypal', '20', 'EUR')!.amount, '20.00');
      expect(GatewayCharge.of('paypal', '15000', 'XAF'), isNull);
      expect(GatewayCharge.canCharge('paypal', 'XAF'), isFalse);
      expect(GatewayCharge.refusal('paypal', '15000', 'XAF'), paypalXaf);
    });

    test('PayStack: kobo / pesewas / cents, not in XAF', () {
      final GatewayCharge c = GatewayCharge.of('payStack', '1250.75', 'NGN')!;
      expect([c.currency, c.units], ['NGN', 125075]);
      expect(GatewayCharge.of('payStack', '10', 'GHS')!.units, 1000);
      expect(GatewayCharge.of('payStack', '15000', 'XAF'), isNull);
    });

    test('Razorpay: INR only, in exact paise', () {
      expect(GatewayCharge.of('razorpay', '105.5', 'INR')!.units, 10550);
      expect(GatewayCharge.of('razorpay', '1500', 'INR')!.units, 150000);
      expect(GatewayCharge.of('razorpay', '1500', 'INR')!.amountNum, 1500);
      expect(GatewayCharge.of('razorpay', '15000', 'XAF'), isNull);
    });

    test('Midtrans: whole rupiah only', () {
      expect(GatewayCharge.of('midTrans', '15000.0', 'IDR')!.units, 15000);
      expect(GatewayCharge.of('midTrans', '15000.5', 'IDR'), isNull);
      expect(GatewayCharge.refusal('midTrans', '15000.5', 'IDR'), 'Midtrans cannot charge this amount. Choose another payment method.');
    });

    test('Mercado Pago and Xendit take a number in their currencies', () {
      final GatewayCharge mp = GatewayCharge.of('mercadoPago', '49.9', 'BRL')!;
      expect([mp.currency, mp.amountNum], ['BRL', 49.9]);
      final GatewayCharge xe = GatewayCharge.of('xendit', '15000.0', 'IDR')!;
      expect([xe.currency, xe.amountNum], ['IDR', 15000]);
      expect(GatewayCharge.of('xendit', '99.5', 'PHP')!.amountNum, 99.5);
      expect(GatewayCharge.of('mercadoPago', '15000', 'XAF'), isNull);
      expect(GatewayCharge.of('xendit', '15000', 'XAF'), isNull);
    });

    test('PayFast: ZAR only; Orange Money: XAF only', () {
      expect(GatewayCharge.of('payFast', '100', 'ZAR')!.amount, '100.00');
      expect(GatewayCharge.of('payFast', '15000', 'XAF'), isNull);
      expect(GatewayCharge.of('orangeMoney', '5000', 'XOF'), isNull);
    });

    test('an amount between two of the currency\'s units is rounded as the app shows it', () {
      expect(GatewayCharge.of('stripe', '15000.4', 'XAF')!.units, 15000);
      expect(GatewayCharge.of('stripe', '12.345', 'USD')!.units, 1235);
    });

    test('no known currency, or no amount: nothing is charged, and the customer is told', () {
      expect(GatewayCharge.of('stripe', '15000', null), isNull);
      expect(GatewayCharge.of('stripe', '15000', ' '), isNull);
      expect(GatewayCharge.refusal('stripe', '15000', null), 'This payment method cannot be used right now. Choose another one.');
      for (final Object? amount in ['', 'abc', 0, '-5', null]) {
        expect(GatewayCharge.of('stripe', amount, 'XAF'), isNull, reason: '$amount');
      }
      expect(GatewayCharge.refusal('stripe', '', 'XAF'), 'Stripe cannot charge this amount. Choose another payment method.');
    });

    test('the currency is read as an ISO code', () {
      expect(GatewayCharge.of('stripe', '100', ' xaf ')!.currency, 'XAF');
    });

    test('the wallet and cash on delivery are not gateways: they take any currency', () {
      expect(GatewayCharge.keyOf('wallet'), isNull);
      expect(GatewayCharge.keyOf('cod'), isNull);
      expect(GatewayCharge.canCharge('wallet', 'XAF'), isTrue);
      expect(GatewayCharge.canCharge('cod', null), isTrue);
    });

    test('every gateway of the app has its currencies in the table', () {
      for (final PaymentGateway g in PaymentGateway.values) {
        if (g == PaymentGateway.wallet || g == PaymentGateway.cod) continue;
        final String? key = GatewayCharge.keyOf(g.name);
        expect(key, isNotNull, reason: g.name);
        expect(FinanceGateways.of(key!), isNotNull, reason: g.name);
      }
    });

    test('the refusals are in the English file (the French test checks French)', () {
      for (final String key in ['@method cannot take payments in @currency. Choose another payment method.', '@method cannot charge this amount. Choose another payment method.']) {
        expect(enUS[key], key);
      }
    });
  });

  group('an active gateway that cannot charge the currency is listed greyed out', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Preferences.initPref();
      _seedRegions();
    });

    tearDown(() => RegionService.seedForTest());

    test('the reason, in the words of the Finance pay sheet', () {
      expect(GatewayCharge.unavailableReason('paypal', 'XAF'), 'Not available for payments in XAF');
      expect(GatewayCharge.unavailableReason('razorpay', ' xaf'), 'Not available for payments in XAF');
      expect(GatewayCharge.unavailableReason('stripe', 'XAF'), isNull);
      expect(GatewayCharge.unavailableReason('orangeMoney', 'XAF'), isNull);
      expect(GatewayCharge.unavailableReason('wallet', 'XAF'), isNull);
      expect(GatewayCharge.unavailableReason('cod', 'XAF'), isNull);
      // An unknown currency greys nothing (paying it is still refused).
      expect(GatewayCharge.unavailableReason('paypal', null), isNull);
    });

    test('it stays switched on in its settings, so the checkout lists it', () async {
      await Preferences.setString(Preferences.paypalSettings, jsonEncode({'isEnabled': true}));
      expect(RegionService.gatewaySettings(Preferences.paypalSettings, 'yde')['isEnabled'], isTrue);
    });

    test('it is never the default choice, and a remembered choice of it is dropped', () async {
      await Preferences.setString(Preferences.paypalSettings, jsonEncode({'isEnabled': true}));
      await Preferences.setString(Preferences.stripeSettings, jsonEncode({'isEnabled': true}));
      await Preferences.setString(Preferences.razorpaySettings, jsonEncode({'isEnabled': true}));
      expect(GatewayCharge.canChargeIn('paypal', 'yde'), isFalse);
      expect(GatewayCharge.canChargeIn('razorpay', 'yde'), isFalse);
      expect(GatewayCharge.canChargeIn('stripe', 'yde'), isTrue);
      expect(GatewayCharge.canChargeIn('razorpay', 'in'), isTrue);
      expect(GatewayCharge.canChargeIn('wallet', 'yde'), isTrue);
      expect(GatewayCharge.isUsable('paypal', 'yde'), isFalse);
      expect(GatewayCharge.isUsable('stripe', 'yde'), isTrue);
      expect(GatewayCharge.isUsable('wallet', 'yde'), isTrue);
      expect(GatewayCharge.isUsable('razorpay', 'in'), isTrue);
    });

    testWidgets('the row is greyed out with the reason, and a tap does not choose it', (tester) async {
      int taps = 0;
      Widget row(String method, String currency) => GatewayAvailability(
            method: method,
            currency: currency,
            child: InkWell(onTap: () => taps++, child: Padding(padding: const EdgeInsets.all(16), child: Text(method))),
          );
      await tester.pumpWidget(GetMaterialApp(
        translationsKeys: const {'en_US': enUS},
        locale: const Locale('en', 'US'),
        home: Scaffold(body: Column(children: [row('paypal', 'XAF'), row('stripe', 'XAF')])),
      ));
      expect(find.text('Not available for payments in XAF'), findsOneWidget);
      expect(tester.widget<Opacity>(find.ancestor(of: find.text('paypal'), matching: find.byType(Opacity))).opacity, 0.55);
      await tester.tap(find.text('paypal'), warnIfMissed: false);
      expect(taps, 0, reason: 'PayPal cannot be chosen for XAF');
      await tester.tap(find.text('stripe'));
      expect(taps, 1);
      expect(find.ancestor(of: find.text('stripe'), matching: find.byType(Opacity)), findsNothing);
    });
  });

  group('the checkouts send each gateway the order\'s currency', () {
    late List<http.Request> sent;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Preferences.initPref();
      _seedRegions();
      sent = <http.Request>[];
      // The loader and toasts appear and go at once: their animations would
      // need the test's clock while the gateways answer on the real one.
      EasyLoading.instance.animationDuration = Duration.zero;
    });

    tearDown(() => RegionService.seedForTest());

    Future<void> app(WidgetTester tester) =>
        tester.pumpWidget(GetMaterialApp(translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), builder: EasyLoading.init(), home: const Scaffold()));

    /// Runs [checkout] with every request answered by [reply] (by default a
    /// refusal, so no gateway page opens), and recorded in [sent].
    Future<void> run(WidgetTester tester, Future<void> Function() checkout, {http.Response Function(http.Request)? reply}) async {
      final MockClient client = MockClient((http.Request request) async {
        sent.add(request);
        // A network's delay: the checkout's loader is up before the answer
        // closes it (an instant answer would close it before it shows).
        await Future<void>.delayed(const Duration(milliseconds: 30));
        return reply != null ? reply(request) : http.Response(jsonEncode({'error': {'message': 'test'}, 'status': false, 'message': 'test'}), 400);
      });
      await tester.runAsync(() async {
        await http.runWithClient(checkout, () => client);
        // The toast and the loader finish on the real clock (EasyLoading).
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> settle(WidgetTester tester) async {
      // Let the last toast run out on the real clock, then on the test's.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2500)));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      Get.reset();
    }

    CartController cart(String regionId) {
      final CartController c = CartController();
      c.vendorModel.value = VendorModel(id: 'v1', regionId: regionId);
      c.userModel.value = UserModel(id: 'u1', email: 'a@b.cm', firstName: 'A', lastName: 'B', phoneNumber: '699000000');
      _gateways(c);
      return c;
    }

    testWidgets('a 15 000 XAF cart: Stripe, Flutterwave and Orange Money are asked for 15000 XAF', (tester) async {
      await app(tester);
      final CartController c = cart('yde');
      expect(c.chargeCurrency, 'XAF');

      await run(tester, () => c.stripeMakePayment(amount: '15000.0'));
      expect(sent.single.url.host, 'api.stripe.com');
      expect(sent.single.bodyFields['amount'], '15000');
      expect(sent.single.bodyFields['currency'], 'XAF');

      sent.clear();
      await run(tester, () => c.flutterWaveInitiatePayment(context: tester.element(find.byType(Scaffold)), amount: '15000.0'));
      final Map<String, dynamic> fw = jsonDecode(sent.single.body);
      expect([fw['amount'], fw['currency']], ['15000', 'XAF']);

      sent.clear();
      await run(
        tester,
        () => c.orangeMakePayment(context: tester.element(find.byType(Scaffold)), amount: '15000.0'),
        reply: (r) => r.url.path.endsWith('/token') ? http.Response(jsonEncode({'access_token': 't'}), 200) : http.Response('{}', 400),
      );
      final Map<String, dynamic> om = jsonDecode(sent.last.body);
      expect(sent.last.url.path, '/orange-money-webpay/cm/v1/webpayment');
      expect([om['amount'], om['currency']], ['15000', 'XAF']);
      await settle(tester);
    });

    testWidgets('a 15 000 XAF cart: the gateways that cannot charge XAF are refused before any request', (tester) async {
      await app(tester);
      final CartController c = cart('yde');
      final BuildContext context = tester.element(find.byType(Scaffold));
      await run(tester, () async => c.paypalPaymentSheet('15000.0', context));
      expect(find.text(paypalXaf), findsOneWidget);
      await run(tester, () => c.payStackPayment('15000.0'));
      await run(tester, () => c.razorpayMakePayment(amount: '15000.0'));
      await run(tester, () => c.mercadoPagoMakePayment(context: context, amount: '15000.0'));
      await run(tester, () => c.xenditPayment(context, '15000.0'));
      await run(tester, () => c.midtransMakePayment(context: context, amount: '15000.0'));
      await run(tester, () async => c.payFastPayment(context: context, amount: '15000.0'));
      expect(sent, isEmpty, reason: 'no gateway was asked for XAF it cannot take');
      expect(find.text('PayFast cannot take payments in XAF. Choose another payment method.'), findsOneWidget);
      await settle(tester);
    });

    testWidgets('an India cart: the Razorpay order is created for the exact paise in INR', (tester) async {
      await app(tester);
      final CartController c = cart('in');
      // The order is refused (500): no Razorpay page opens in the test.
      await run(tester, () => c.razorpayMakePayment(amount: '105.5'), reply: (_) => http.Response('', 500));
      expect(sent.single.url.path, endsWith('payments/razorpay/createorder'));
      expect(sent.single.bodyFields['amount'], '10550');
      expect(sent.single.bodyFields['currency'], 'INR');
      sent.clear();
      await run(tester, () => c.stripeMakePayment(amount: '105.5'));
      expect([sent.single.bodyFields['amount'], sent.single.bodyFields['currency']], ['10550', 'INR']);
      await settle(tester);
    });

    testWidgets('PayStack, Mercado Pago, Midtrans and Xendit in their own currencies', (tester) async {
      await app(tester);
      final BuildContext context = tester.element(find.byType(Scaffold));

      await run(tester, () => cart('ng').payStackPayment('1250.75'));
      expect(sent.single.url.host, 'api.paystack.co');
      expect([sent.single.bodyFields['amount'], sent.single.bodyFields['currency']], ['125075', 'NGN']);

      sent.clear();
      await run(tester, () => cart('br').mercadoPagoMakePayment(context: context, amount: '49.9'));
      final Map<String, dynamic> item = (jsonDecode(sent.single.body)['items'] as List).single;
      expect([item['currency_id'], item['unit_price']], ['BRL', 49.9]);

      sent.clear();
      await run(tester, () => cart('id').midtransMakePayment(context: context, amount: '15000.0'));
      expect(jsonDecode(sent.single.body)['transaction_details']['gross_amount'], 15000);

      sent.clear();
      await run(tester, () => cart('id').xenditPayment(context, '15000.0'));
      final Map<String, dynamic> invoice = jsonDecode(sent.single.body);
      expect([invoice['amount'], invoice['currency']], [15000, 'IDR']);
      await settle(tester);
    });

    testWidgets('a wallet top-up is charged in the customer\'s currency; a Finance payment in its own', (tester) async {
      await app(tester);
      final CurrencyModel? global = Constant.currencyModel;
      // No customer region: the customer's currency is the global one (XAF on live).
      Constant.currencyModel = CurrencyModel(id: 'xaf', code: 'XAF', decimal: 0);
      try {
        final WalletController w = WalletController();
        w.userModel.value = UserModel(id: 'u1', email: 'a@b.cm');
        _gateways(w);
        await run(tester, () => w.stripeMakePayment(amount: '15000'));
        expect([sent.single.bodyFields['amount'], sent.single.bodyFields['currency']], ['15000', 'XAF']);
        await run(tester, () async => w.paypalPaymentSheet('15000', tester.element(find.byType(Scaffold))));
        expect(find.text(paypalXaf), findsOneWidget);
        expect(sent, hasLength(1));

        // Spideli Finance sets its currency and units; a gateway that cannot
        // charge it fails the payment with the reason (no toast, no page).
        sent.clear();
        String? failed;
        w.onPaid = (method, reference) async {};
        w.onPaymentFailed = (method, message) => failed = message;
        w.chargeCurrency = 'USD';
        w.chargeUnits = 1250;
        await run(tester, () => w.stripeMakePayment(amount: '12.50'));
        expect([sent.single.bodyFields['amount'], sent.single.bodyFields['currency']], ['1250', 'USD']);
        w.chargeCurrency = 'XAF';
        w.chargeUnits = null;
        await run(tester, () async => w.paypalPaymentSheet('15000', tester.element(find.byType(Scaffold))));
        expect(failed, paypalXaf);
      } finally {
        Constant.currencyModel = global;
      }
      await settle(tester);
    });

    testWidgets('a plan bought from a store charges the price in the store\'s currency', (tester) async {
      await app(tester);
      final GatewayCheckoutController plan = GatewayCheckoutController(amount: '15000', regionId: 'yde', currency: 'XAF', description: 'Plan', purchase: GatewayPurchase(scope: 'plan:p', writes: (_, _) async => const []));
      _gateways(plan);
      plan.selectedPaymentMethod.value = PaymentGateway.stripe.name;
      await run(tester, () => plan.pay(tester.element(find.byType(Scaffold))));
      expect([sent.single.bodyFields['amount'], sent.single.bodyFields['currency']], ['15000', 'XAF']);
      plan.selectedPaymentMethod.value = PaymentGateway.paypal.name;
      await run(tester, () => plan.pay(tester.element(find.byType(Scaffold))));
      expect(find.text(paypalXaf), findsOneWidget);
      expect(sent, hasLength(1));
      await settle(tester);
    });
  });

  group('no checkout sends a fixed currency any more', () {
    const List<String> checkouts = [
      'cart_controller',
      'wallet_controller',
      'gift_card_controller',
      'on_demand_payment_controller',
      'cab_booking_controller',
      'my_cab_booking_controller',
      'intercity_home_controller',
      'parcel_order_confirmation_controller',
      'rental_order_details_controller',
      'gateway_checkout_controller',
    ];
    // What the checkouts used to send, whatever the order's currency.
    const List<String> fixed = [
      'currencyCode: "USD"',
      '\'currency\': "USD"',
      '"currency": "USD"',
      'currency: "ZAR"',
      '"currency_id": "BRL"',
      '"currency": "NGN"',
      '\'currency\': \'IDR\'',
      'currency: \'USD\'',
      ': \'USD\',',
      '\'amount\': amount * 100',
      'double.parse(amount) * 100',
      'double.parse(totalAmount) * 100',
    ];
    String code(String path) => File(path).readAsLinesSync().where((l) => !l.trimLeft().startsWith('//')).join('\n');

    for (final String name in checkouts) {
      test(name, () {
        final String source = code('lib/controllers/$name.dart');
        for (final String literal in fixed) {
          expect(source.contains(literal), isFalse, reason: '$name still sends $literal');
        }
        // INR is left only in Paytm's request (never called; Paytm is INR-only).
        expect('"currency": "INR"'.allMatches(source).length, 'initiatepaytmpayment'.allMatches(source).length, reason: name);
        if (name == 'gateway_checkout_controller') return;
        // Each of its ten gateways starts from a charge in the checkout's currency.
        final Set<String> charged = RegExp(r'(?:gatewayCharge|_charge)\(PaymentGateway\.(\w+)\.name').allMatches(source).map((m) => m.group(1)!).toSet();
        expect(charged, containsAll(['stripe', 'paypal', 'payStack', 'mercadoPago', 'flutterWave', 'payFast', 'razorpay', 'midTrans', 'orangeMoney', 'xendit']), reason: name);
      });
    }

    test('every payment list greys out a gateway that cannot charge its currency', () {
      for (final String screen in [
        'multi_vendor_service/cart_screen/select_payment_screen.dart',
        'multi_vendor_service/wallet_screen/payment_list_screen.dart',
        'multi_vendor_service/gift_card/select_gift_payment_screen.dart',
        'parcel_service/parcel_order_confirmation.dart',
        'on_demand_service/on_demand_payment_screen.dart',
        'cab_service_screens/cab_booking_screen.dart',
        'cab_service_screens/intercity_home_screen.dart',
        'cab_service_screens/my_cab_booking_screen.dart',
        'rental_service/rental_home_screen.dart',
        'rental_service/rental_order_details_screen.dart',
        'subscriptions/gateway_checkout_screen.dart',
      ]) {
        expect(code('lib/screen_ui/$screen').contains('GatewayAvailability(method:'), isTrue, reason: screen);
      }
    });

    test('no checkout picks by default a gateway that cannot charge its currency', () {
      for (final String name in [...checkouts.where((n) => n != 'wallet_controller' && n != 'gateway_checkout_controller'), 'rental_home_controller']) {
        final String source = code('lib/controllers/$name.dart');
        final List<String> picks = RegExp(r'\} else if \(([^\n]*)\) \{\n\s+selectedPaymentMethod\.value = PaymentGateway\.(\w+)\.name;')
            .allMatches(source)
            .where((m) => m.group(2) != 'wallet' && m.group(2) != 'cod')
            .map((m) => m.group(1)!)
            .toList();
        // The ten older gateways, and the five hosted ones (PI-SPI the fifth,
        // #92) either as one branch each or as a loop over HostedGateways.all.
        expect(picks.length, anyOf(10, 15), reason: name);
        expect(picks.where((condition) => !condition.contains('GatewayCharge.canChargeIn(')), isEmpty, reason: name);
        expect(picks.length == 15 || source.contains('GatewayCharge.canChargeIn(g.method'), isTrue, reason: '$name: the hosted gateways are picked by default only when they can charge');
      }
    });

    test('no screen creates a Razorpay order itself (the controller checks the currency first)', () {
      for (final File f in Directory('lib/screen_ui').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
        expect(code(f.path).contains('createOrderRazorPay('), isFalse, reason: f.path);
      }
    });
  });
}

/// Yaounde (XAF), India (INR), Nigeria (NGN), Brazil (BRL), Indonesia (IDR).
void _seedRegions() {
  RegionService.seedForTest(
    regions: [
      RegionModel(id: 'yde', name: 'Yaounde-Cameroun', countryCode: 'CM', currencyId: 'xaf'),
      RegionModel(id: 'in', name: 'India', countryCode: 'IN', currencyId: 'inr'),
      RegionModel(id: 'ng', name: 'Lagos', countryCode: 'NG', currencyId: 'ngn'),
      RegionModel(id: 'br', name: 'Sao Paulo', countryCode: 'BR', currencyId: 'brl'),
      RegionModel(id: 'id', name: 'Jakarta', countryCode: 'ID', currencyId: 'idr'),
    ],
    currencies: {
      'xaf': CurrencyModel(id: 'xaf', code: 'XAF', decimal: 0),
      'inr': CurrencyModel(id: 'inr', code: 'INR', decimal: 2),
      'ngn': CurrencyModel(id: 'ngn', code: 'NGN', decimal: 2),
      'brl': CurrencyModel(id: 'brl', code: 'BRL', decimal: 2),
      'idr': CurrencyModel(id: 'idr', code: 'IDR', decimal: 0),
    },
  );
}

/// Every gateway switched on with test values (nothing is sent anywhere: the
/// tests answer every request themselves).
void _gateways(dynamic c) {
  c.stripeModel.value = StripeModel(isEnabled: true, stripeSecret: 'sk_test_x', clientpublishableKey: 'pk_test_x');
  c.payPalModel.value = PayPalModel(isEnabled: true, paypalClient: 'c', paypalSecret: 's');
  c.payStackModel.value = PayStackModel(isEnable: true, secretKey: 'sk_test_x', callbackURL: 'https://example.test/cb');
  c.mercadoPagoModel.value = MercadoPagoModel(isEnabled: true, accessToken: 'TEST-x');
  c.flutterWaveModel.value = FlutterWaveModel(isEnable: true, secretKey: 'FLWSECK_TEST-x');
  c.payFastModel.value = PayFastModel(isEnable: true, merchantId: 'm', merchantKey: 'k', isSandbox: true);
  c.razorPayModel.value = RazorPayModel(isEnabled: true, razorpayKey: 'rzp_test_x', razorpaySecret: 's', isSandboxEnabled: true);
  c.midTransModel.value = MidTrans(enable: true, serverKey: 'SB-x', isSandbox: true);
  c.orangeMoneyModel.value = OrangeMoney(enable: true, auth: 'x', isSandbox: false, merchantKey: 'm', returnUrl: 'r', cancelUrl: 'c', notifUrl: 'n');
  c.xenditModel.value = Xendit(enable: true, apiKey: 'xnd_development_x', isSandbox: true);
}
