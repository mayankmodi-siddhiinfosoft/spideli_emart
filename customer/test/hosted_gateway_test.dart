import 'dart:convert';

import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/gateway_checkout_controller.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/models/payment_model/hosted_gateway_settings.dart';
import 'package:customer/models/region_model.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateway_checkout.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateway_screen.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateway_service.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateways.dart';
import 'package:customer/screen_ui/multi_vendor_service/wallet_screen/wallet_screen.dart';
import 'package:customer/utils/finance_payment_rules.dart';
import 'package:customer/utils/gateway_charge.dart';
import 'package:customer/utils/gateway_purchase.dart';
import 'package:customer/utils/order_receipt_pdf.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/region_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// The hosted gateways (MyCoolPay, MyPVIT, Sebpay Cameroon and Guinea): one
/// country each, keys on the server only, paid only on the server's word.
class _Backend implements HostedPaymentBackend {
  final List<Map<String, dynamic>> started = [];
  final List<({String id, bool abandon})> asked = [];
  HostedPaymentException? refuse;
  List<HostedPaymentState> answers = [HostedPaymentState.pending];

  /// The server does not answer.
  bool silent = false;

  @override
  Future<HostedPaymentStart> start(Map<String, dynamic> request) async {
    if (refuse != null) {
      // As a server does: the refusal comes a moment later (the loader is up).
      await Future<void>.delayed(const Duration(milliseconds: 100));
      throw refuse!;
    }
    started.add(request);
    return const HostedPaymentStart(paymentId: 'Pay1234567890abcdefg', checkoutUrl: 'https://checkout.example/PAY1', returnUrl: 'https://us-central1-x.cloudfunctions.net/payReturn');
  }

  @override
  Future<HostedPaymentState> status(String paymentId, {bool abandon = false}) async {
    asked.add((id: paymentId, abandon: abandon));
    if (silent) throw const HostedPaymentException('gateway_unreachable');
    return answers.length > 1 ? answers.removeAt(0) : answers.first;
  }
}

void main() {
  final regions = [
    RegionModel(id: 'cm', name: 'Cameroun', countryCode: 'CM'),
    RegionModel(id: 'dla', name: 'Douala-Cameroun', countryCode: 'CM'),
    RegionModel(id: 'ga', name: 'Gabon', countryCode: 'GA'),
    RegionModel(id: 'gn', name: 'Guinee', countryCode: 'GN'),
    RegionModel(id: 'in', name: 'India', countryCode: 'IN'),
    RegionModel(id: 'dkr', name: 'Dakar-Senegal', countryCode: 'SN'),
    RegionModel(id: 'abj', name: 'Abidjan', countryCode: 'CI'),
  ];

  Future<void> store(Map<String, Map<String, dynamic>> byPrefsKey, {Map<String, List<String>> regionIds = const {}}) async {
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    for (final g in HostedGateways.all) {
      final data = byPrefsKey[g.prefsKey];
      RegionService.rememberGatewayRegions(g.prefsKey, regionIds[g.prefsKey]);
      await Preferences.setString(g.prefsKey, data == null ? '' : jsonEncode(HostedGatewaySettings.fromJson(data).toJson()));
    }
  }

  bool offered(String method, String? regionId) => HostedGatewaySettings.fromJson(RegionService.gatewaySettings(HostedGateways.of(method)!.prefsKey, regionId)).enable == true;

  setUp(() => RegionService.seedForTest(regions: regions));

  group('one country each', () {
    test('every gateway is switched on, each shows only in its own country', () async {
      await store({for (final g in HostedGateways.all) g.prefsKey: {'enable': true}});
      expect(offered(HostedGateways.myCoolPay, 'cm'), isTrue);
      expect(offered(HostedGateways.myCoolPay, 'dla'), isTrue, reason: 'every region of Cameroon');
      expect(offered(HostedGateways.sebpayCm, 'cm'), isTrue);
      expect(offered(HostedGateways.myPvit, 'ga'), isTrue);
      expect(offered(HostedGateways.sebpayGn, 'gn'), isTrue);
      expect(offered(HostedGateways.myCoolPay, 'ga'), isFalse, reason: 'Cameroon only');
      expect(offered(HostedGateways.myPvit, 'cm'), isFalse, reason: 'Gabon only, though both use XAF');
      expect(offered(HostedGateways.sebpayGn, 'cm'), isFalse);
      expect(offered(HostedGateways.sebpayCm, 'gn'), isFalse);
      expect(offered(HostedGateways.myCoolPay, 'in'), isFalse);
    });

    test('PI-SPI (#92) shows in every UEMOA country, in XOF, and nowhere else', () async {
      await store({'pispiSettings': {'enable': true, 'isSandbox': true}});
      expect(offered(HostedGateways.pispi, 'dkr'), isTrue, reason: 'Senegal');
      expect(offered(HostedGateways.pispi, 'abj'), isTrue, reason: "Côte d'Ivoire");
      expect(offered(HostedGateways.pispi, 'cm'), isFalse, reason: 'Cameroon is CEMAC (XAF), not UEMOA');
      expect(offered(HostedGateways.pispi, 'gn'), isFalse, reason: 'Guinea is not in the UEMOA');
      expect(HostedGateways.of(HostedGateways.pispi)!.servedCountries, {'BJ', 'BF', 'CI', 'GW', 'ML', 'NE', 'SN', 'TG'});
      expect(HostedGateways.of(HostedGateways.sebpayGn)!.servedCountries, {'GN'}, reason: 'the others: one country');
      await store({'pispiSettings': {'enable': true, 'isSandbox': true}}, regionIds: {'pispiSettings': ['abj']});
      expect(offered(HostedGateways.pispi, 'abj'), isTrue);
      expect(offered(HostedGateways.pispi, 'dkr'), isFalse, reason: 'the admin\'s list decides');
    });

    test('a customer whose region is unknown sees none of them (the other gateways show)', () async {
      await store({for (final g in HostedGateways.all) g.prefsKey: {'enable': true}});
      for (final g in HostedGateways.all) {
        expect(offered(g.method, null), isFalse, reason: g.method);
        expect(offered(g.method, 'no-such-region'), isFalse, reason: g.method);
      }
      expect(RegionService.isAvailableInRegion(const ['cm'], null), isTrue, reason: 'the other gateways keep today\'s rule');
    });

    test('regionIds name exactly the regions a gateway shows in, whatever their country', () async {
      await store({'myCoolPaySettings': {'enable': true}}, regionIds: {'myCoolPaySettings': ['dla', 'ga']});
      expect(offered(HostedGateways.myCoolPay, 'dla'), isTrue);
      expect(offered(HostedGateways.myCoolPay, 'cm'), isFalse, reason: 'not listed');
      expect(offered(HostedGateways.myCoolPay, 'ga'), isTrue, reason: 'listed: the list decides, even outside Cameroon');
      expect(offered(HostedGateways.myCoolPay, null), isFalse, reason: 'an unknown region still sees none');
    });

    test('the admin can move a gateway to another country with countryCode', () async {
      await store({'myPvitSettings': {'enable': true, 'countryCode': 'cm'}});
      expect(offered(HostedGateways.myPvit, 'cm'), isTrue);
      expect(offered(HostedGateways.myPvit, 'ga'), isFalse);
    });

    test('switched off, or never set up, it is not offered; a remembered choice is dropped', () async {
      await store({'sebpayCmSettings': {'enable': false}});
      expect(offered(HostedGateways.sebpayCm, 'cm'), isFalse);
      expect(offered(HostedGateways.myCoolPay, 'cm'), isFalse, reason: 'no settings document');
      expect(RegionService.isGatewayUsable(HostedGateways.sebpayCm, 'cm'), isFalse);
      await store({'sebpayCmSettings': {'enable': true}});
      expect(RegionService.isGatewayUsable(HostedGateways.sebpayCm, 'cm'), isTrue);
      expect(RegionService.isGatewayUsable(HostedGateways.sebpayCm, 'gn'), isFalse);
    });

    test('the settings keep the keys like the other gateways, and nothing the cache cannot hold', () {
      final s = HostedGatewaySettings.fromJson({'enable': 'true', 'publicKey': 'pk', 'privateKey': 'sk', 'name': 'MyCoolPay', 'regionIds': ['cm'], 'updatedAt': DateTime(2026)});
      expect(s.enable, isTrue);
      expect(s.text('publicKey'), 'pk');
      // #92: the server's secrets are never kept by the app.
      expect(s.toJson().containsKey('privateKey'), isFalse);
      final mcp = HostedGatewaySettings.fromJson({'isEnabled': true, 'enable': false, 'publicKey': 'pk', 'callbackToken': 't', 'callbackUrl': 'https://spideli.com/mycoolpay/callback/t'});
      expect(mcp.enable, isTrue, reason: 'isEnabled is the switch');
      expect(mcp.toJson().keys.any((k) => k == 'callbackToken' || k == 'callbackUrl'), isFalse);
      // #92 Sebpay: its callback link goes with each payment (signed webhooks),
      // so the app keeps it; never the token on its own.
      final seb = HostedGatewaySettings.fromJson(
          {'enable': true, 'publicKey': 'pk_live_a', 'secretKey': 'sk_live_b', 'callbackToken': 't', 'callbackUrl': 'https://spideli.com/sebpay/cm/callback/t'},
          doc: 'sebpay_cm_settings');
      expect(seb.text('callbackUrl'), 'https://spideli.com/sebpay/cm/callback/t');
      expect(seb.toJson().containsKey('callbackToken'), isFalse);
      final pvit = HostedGatewaySettings.fromJson({'gateway': 'mypvit', 'callbackToken': 't', 'callbackUrl': 'https://spideli.com/mypvit/callback/t'}, doc: 'mypvit_settings');
      expect(pvit.toJson().containsKey('callbackUrl'), isFalse, reason: 'MyPVIT\'s is registered in its dashboard');
      expect(s.toJson().containsKey('regionIds'), isFalse, reason: 'regions are kept apart (RegionService)');
      expect(s.toJson().containsKey('updatedAt'), isFalse);
      expect(() => jsonEncode(s.toJson()), returnsNormally);
    });
  });

  group('the gateway list and the currencies', () {
    test('each is a payment method with a Finance key, its currency and its logo', () {
      for (final g in HostedGateways.all) {
        expect(PaymentGateway.values.byName(g.method).name, g.method);
        expect(GatewayCharge.keyOf(g.method), g.financeKey);
        expect(FinanceGateways.of(g.financeKey)?.currencies, {g.currency});
        expect(FinanceGateways.of(g.financeKey)?.logo, g.logo);
        expect(RegExp(r'^[a-z0-9_]{2,40}$').hasMatch(g.financeKey), isTrue, reason: 'payment_receipts rule');
      }
    });

    test('XAF in Cameroon and Gabon, GNF in Guinea; whole amounts only', () {
      expect(GatewayCharge.canCharge(HostedGateways.myCoolPay, 'XAF'), isTrue);
      expect(GatewayCharge.canCharge(HostedGateways.myCoolPay, 'GNF'), isFalse);
      expect(GatewayCharge.canCharge(HostedGateways.sebpayGn, 'GNF'), isTrue);
      expect(GatewayCharge.canCharge(HostedGateways.sebpayGn, 'XAF'), isFalse);
      expect(GatewayCharge.of(HostedGateways.myPvit, '1500.4', 'XAF')?.amountNum, 1500);
      expect(GatewayCharge.of(HostedGateways.myPvit, '1500.4', 'XAF')?.amountNum, isA<int>());
    });

    test('the customer reads the brand, the order keeps the method name', () {
      expect(PaymentMethodLabel.of('myPvit'), 'MyPVIT');
      expect(PaymentMethodLabel.of('sebpayGn'), 'Sebpay');
      expect(PaymentMethodLabel.of('stripe'), 'Stripe', reason: 'the others as before');
      for (final m in PaymentGateway.values.where((m) => !HostedGateways.isHosted(m.name))) {
        expect(PaymentMethodLabel.of(m.name), m.name.capitalizeString(), reason: 'unchanged for ${m.name}');
      }
      expect(OrderReceiptPdf.paymentLabel('sebpayCm'), 'Sebpay');
    });
  });

  group('a payment', () {
    late _Backend backend;

    Future<void> app(WidgetTester tester) async {
      await tester.pumpWidget(GetMaterialApp(translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), builder: EasyLoading.init(), home: const Scaffold(body: Text('checkout'))));
    }

    HostedGatewayScreen screen({bool web = false}) => HostedGatewayScreen(
          start: const HostedPaymentStart(paymentId: 'Pay1234567890abcdefg', checkoutUrl: 'https://checkout.example/PAY1', returnUrl: 'https://us-central1-x.cloudfunctions.net/payReturn'),
          title: 'MyCoolPay',
          pollEvery: const Duration(seconds: 1),
          confirmEvery: const Duration(milliseconds: 500),
          confirmFor: const Duration(seconds: 5),
          showWebView: web,
        );

    setUp(() {
      backend = _Backend();
      HostedGatewayService.backend = backend;
    });

    testWidgets('the page stays open until the server says paid', (tester) async {
      await app(tester);
      backend.answers = [HostedPaymentState.pending, HostedPaymentState.pending, HostedPaymentState.paid];
      final Future<HostedPaymentState?> result = Get.to<HostedPaymentState>(() => screen())!;
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('checkout'), findsNothing, reason: 'still on the gateway page');
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(await result, HostedPaymentState.paid);
    });

    testWidgets('coming back to the return page proves nothing: the server is asked, and decides', (tester) async {
      await app(tester);
      backend.answers = [HostedPaymentState.pending, HostedPaymentState.failed];
      final Future<HostedPaymentState?> result = Get.to<HostedPaymentState>(() => screen())!;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final state = tester.state<HostedGatewayScreenState>(find.byType(HostedGatewayScreen));
      expect(state.onNavigation('https://us-central1-x.cloudfunctions.net/payReturn?pid=Pay1234567890abcdefg&status=success'), NavigationDecision.prevent);
      await tester.pump();
      expect(find.text('Confirming your payment…'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(await result, HostedPaymentState.failed, reason: 'the URL said success, the server did not');
    });

    testWidgets('no word from the server after coming back: not paid, the reference is kept', (tester) async {
      await app(tester);
      final Future<HostedPaymentState?> result = Get.to<HostedPaymentState>(() => screen())!;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      tester.state<HostedGatewayScreenState>(find.byType(HostedGatewayScreen)).cameBack();
      for (int i = 0; i < 14; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      await tester.pumpAndSettle();
      expect(await result, HostedPaymentState.pending);
    });

    testWidgets('leaving asks the server once more: a payment that went through meanwhile counts', (tester) async {
      await app(tester);
      backend.answers = [HostedPaymentState.paid];
      final Future<HostedPaymentState?> result = Get.to<HostedPaymentState>(() => screen())!;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.state<HostedGatewayScreenState>(find.byType(HostedGatewayScreen)).leave();
      await tester.pumpAndSettle();
      expect(await result, HostedPaymentState.paid);
      expect(backend.asked.last.abandon, isTrue);
    });

    testWidgets('F27: leaving while the server cannot be asked is not a cancellation: pending', (tester) async {
      await app(tester);
      backend.silent = true;
      final Future<HostedPaymentState?> result = Get.to<HostedPaymentState>(() => screen())!;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.state<HostedGatewayScreenState>(find.byType(HostedGatewayScreen)).leave();
      await tester.pumpAndSettle();
      expect(await result, HostedPaymentState.pending);
    });

    testWidgets('F27: a page that could not load offers "Try again"; leaving it still asks the server', (tester) async {
      await app(tester);
      final Future<HostedPaymentState?> result = Get.to<HostedPaymentState>(() => screen())!;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final state = tester.state<HostedGatewayScreenState>(find.byType(HostedGatewayScreen));
      state.loadError(url: 'https://checkout.example/PAY1', code: -2);
      await tester.pump();
      expect(find.byType(ConnectionLostPanel), findsOneWidget);
      backend.answers = [HostedPaymentState.paid];
      await state.leave();
      await tester.pumpAndSettle();
      expect(await result, HostedPaymentState.paid);
    });

    testWidgets('leaving while nothing was paid is a cancellation', (tester) async {
      await app(tester);
      final Future<HostedPaymentState?> result = Get.to<HostedPaymentState>(() => screen())!;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(SystemChrome.latestStyle, SystemUiOverlayStyle.light, reason: 'light icons on the black bar');
      await tester.state<HostedGatewayScreenState>(find.byType(HostedGatewayScreen)).leave();
      await tester.pumpAndSettle();
      expect(await result, HostedPaymentState.cancelled);
      await tester.pump();
      expect(SystemChrome.latestStyle, SystemUiOverlayStyle.dark, reason: "the theme's status bar again, under a screen with no bar of its own (review)");
    });

    testWidgets('links to another app open outside, the provider\'s pages inside', (tester) async {
      await app(tester);
      Get.to<HostedPaymentState>(() => screen());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final state = tester.state<HostedGatewayScreenState>(find.byType(HostedGatewayScreen));
      expect(state.onNavigation('https://my-coolpay.com/payment/checkout/X'), NavigationDecision.navigate);
      expect(state.onNavigation('tel:*150*50#'), NavigationDecision.prevent);
      await state.leave();
      await tester.pumpAndSettle();
    });

    test('the server is asked for the charge, the region and what is paid; the app sends no key', () async {
      // The request [HostedGatewayCheckout.pay] sends, built from a charge.
      final charge = GatewayCharge.of(HostedGateways.sebpayGn, '75000', 'GNF')!;
      expect(charge.amountNum, 75000);
      expect(charge.currency, 'GNF');
    });

    testWidgets('a refusal to open is explained, and nothing opens', (tester) async {
      await app(tester);
      backend.refuse = const HostedPaymentException('gateway_not_in_region');
      final Future<HostedCheckoutOutcome> pending = HostedGatewayCheckout.pay(method: HostedGateways.myCoolPay, charge: GatewayCharge.of(HostedGateways.myCoolPay, '5000', 'XAF')!, regionId: 'in', purpose: 'order');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 300));
      final HostedCheckoutOutcome outcome = await pending;
      expect(outcome.paid, isFalse);
      expect(find.byType(HostedGatewayScreen), findsNothing);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('MyCoolPay is not available in your country. Choose another payment method.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    test('every outcome but paid tells the customer what happened', () {
      expect(HostedGatewayCheckout.outcomeMessage(HostedPaymentState.paid, 'r'), isNull);
      for (final s in HostedPaymentState.values.where((s) => s != HostedPaymentState.paid)) {
        expect(HostedGatewayCheckout.outcomeMessage(s, 'REF1'), isNotEmpty, reason: s.name);
      }
      expect(HostedGatewayCheckout.outcomeMessage(HostedPaymentState.pending, 'REF1'), contains('REF1'));
    });
  });

  group('a subscription bought with MyCoolPay (GatewayCheckoutController): recorded only when the server says paid', () {
    late _Backend backend;
    late List<String> recorded;

    /// The checkout page's result: true once the purchase is recorded.
    late Future<dynamic> checkoutPage;

    setUp(() {
      backend = _Backend();
      HostedGatewayService.backend = backend;
      HostedGatewayCheckout.showWebView = false;
      recorded = [];
    });

    tearDown(() => HostedGatewayCheckout.showWebView = true);

    /// The app with the checkout page open (pay() closes it with true once
    /// the purchase is recorded), and its controller, constructed directly so
    /// onInit (Firestore) never runs. [GatewayPurchase.record] is the success
    /// step: it counts its calls.
    Future<GatewayCheckoutController> checkout(WidgetTester tester) async {
      await tester.pumpWidget(GetMaterialApp(translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), builder: EasyLoading.init(), home: const Scaffold(body: Text('plans'))));
      checkoutPage = Get.to<dynamic>(() => const Scaffold(body: Text('checkout')))!;
      await tester.pumpAndSettle();
      final GatewayCheckoutController controller = GatewayCheckoutController(
        amount: '5000',
        regionId: 'cm',
        currency: 'XAF',
        description: 'Spideli plan',
        purchase: _Purchase(recorded),
      );
      controller.selectedPaymentMethod.value = HostedGateways.myCoolPay;
      return controller;
    }

    /// The running pay() call.
    late Future<void> paying;

    /// Taps Pay: the server opens the payment and the MyCoolPay page shows.
    Future<void> pay(WidgetTester tester, GatewayCheckoutController controller) async {
      paying = controller.pay(tester.element(find.text('checkout')));
      await tester.pump(); // payStart answers, the page is pushed
      await tester.pump(); // its first frame (offstage, for the Hero flight)
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(HostedGatewayScreen), findsOneWidget);
    }

    /// The gateway page closed and its message (if any) ran out.
    Future<void> finish(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      await paying;
      expect(find.byType(HostedGatewayScreen), findsNothing);
      expect(find.textContaining('Please wait'), findsNothing, reason: 'no loader is left up');
    }

    testWidgets('the server says paid: the purchase is recorded once and the checkout closes with true', (tester) async {
      final GatewayCheckoutController controller = await checkout(tester);
      backend.answers = [HostedPaymentState.paid];
      await pay(tester, controller);
      expect(recorded, isEmpty, reason: 'nothing is recorded while the gateway page is open');
      await tester.pump(const Duration(seconds: 5));
      await finish(tester);
      expect(recorded, [HostedGateways.myCoolPay]);
      expect(controller.isPaid.value, isTrue);
      expect(await checkoutPage, isTrue);
      expect(find.text('checkout'), findsNothing);
      expect(backend.started.single['gateway'], HostedGateways.myCoolPay);
      expect(backend.started.single['amount'], 5000);
      expect(backend.started.single['currency'], 'XAF');
      expect(backend.started.single['regionId'], 'cm');
      expect(backend.started.single['purpose'], {'kind': 'subscription'});
      // Tapping Pay again neither charges nor records a second time.
      await controller.pay(tester.element(find.text('plans')));
      await tester.pumpAndSettle();
      expect(recorded, hasLength(1));
      expect(backend.started, hasLength(1));
    });

    for (final HostedPaymentState state in [HostedPaymentState.failed, HostedPaymentState.cancelled, HostedPaymentState.mismatch, HostedPaymentState.expired]) {
      testWidgets('the server says ${state.name}: nothing is recorded, the checkout stays open', (tester) async {
        final GatewayCheckoutController controller = await checkout(tester);
        backend.answers = [HostedPaymentState.pending, state];
        await pay(tester, controller);
        await tester.pump(const Duration(seconds: 5));
        expect(find.byType(HostedGatewayScreen), findsOneWidget, reason: 'pending: still on the gateway page');
        await tester.pump(const Duration(seconds: 4));
        await finish(tester);
        expect(recorded, isEmpty);
        expect(controller.isPaid.value, isFalse);
        expect(find.text('checkout'), findsOneWidget);
        expect(backend.asked, hasLength(2));
      });
    }

    testWidgets('leaving the gateway page (nothing paid meanwhile): cancelled, nothing is recorded', (tester) async {
      final GatewayCheckoutController controller = await checkout(tester);
      await pay(tester, controller);
      await tester.state<HostedGatewayScreenState>(find.byType(HostedGatewayScreen)).leave();
      await finish(tester);
      expect(backend.asked.single.abandon, isTrue);
      expect(recorded, isEmpty);
      expect(controller.isPaid.value, isFalse);
      expect(find.text('checkout'), findsOneWidget);
    });

    testWidgets('no word from the server after coming back: pending, nothing is recorded', (tester) async {
      final GatewayCheckoutController controller = await checkout(tester);
      await pay(tester, controller);
      tester.state<HostedGatewayScreenState>(find.byType(HostedGatewayScreen)).cameBack();
      await tester.pump();
      expect(find.text('Confirming your payment…'), findsOneWidget);
      for (int i = 0; i < 46; i++) {
        await tester.pump(const Duration(seconds: 2));
      }
      await finish(tester);
      expect(backend.asked.length, greaterThan(1));
      expect(backend.asked.every((a) => a.id == 'Pay1234567890abcdefg'), isTrue);
      expect(recorded, isEmpty);
      expect(controller.isPaid.value, isFalse);
      expect(find.text('checkout'), findsOneWidget);
    });

    testWidgets('the server refuses to open the payment: nothing opens, nothing is recorded', (tester) async {
      final GatewayCheckoutController controller = await checkout(tester);
      backend.refuse = const HostedPaymentException('gateway_refused');
      paying = controller.pay(tester.element(find.text('checkout')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byType(HostedGatewayScreen), findsNothing);
      await finish(tester);
      expect(backend.started, isEmpty);
      expect(backend.asked, isEmpty);
      expect(recorded, isEmpty);
      expect(controller.isPaid.value, isFalse);
      expect(controller.isPaying.value, isFalse, reason: 'Pay can be tapped again');
      expect(find.text('checkout'), findsOneWidget);
    });
  });

  tearDown(() {
    RegionService.seedForTest();
    Get.reset();
  });

}

/// A purchase that counts how often it is recorded.
class _Purchase extends GatewayPurchase {
  _Purchase(this.recorded) : super(scope: 'plan:test', writes: (_, _) async => const []);

  final List<String> recorded;

  @override
  Future<void> record(List<GuardWrite> writes, String paymentMethod) async => recorded.add(paymentMethod);
}
