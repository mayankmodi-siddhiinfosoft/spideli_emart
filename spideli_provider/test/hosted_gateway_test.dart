import 'dart:convert';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/controller/subscription_controller.dart';
import 'package:spideliprovider/lang/app_en.dart';
import 'package:spideliprovider/model/payment_model/hosted_gateway_settings.dart';
import 'package:spideliprovider/model/subscription_plan_model.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateway_checkout.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateway_screen.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateway_service.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateways.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/region_service.dart';
import 'package:spideliprovider/utils/transaction_guard.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// The hosted gateways (MyCoolPay, MyPVIT, Sebpay Cameroon and Guinea) in the
/// plan checkout: one country each, keys in their settings documents (like
/// the other gateways), paid only on the gateway's word.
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

/// The plan checkout with its success step (giving the plan) counted instead
/// of written to Firestore. Built directly, so onInit (Firebase) never runs.
class _PlanCheckout extends SubscriptionController {
  int plansGiven = 0;

  @override
  Future<void> setOrder() async => plansGiven++;
}

void main() {
  late FakeFirebaseFirestore db;
  late Map<String, HostedGatewaySettings> loaded;

  /// The regions, then the four settings documents as the admin wrote them
  /// (absent = never set up), read the way the plan checkout reads them.
  Future<void> store(Map<String, Map<String, dynamic>> bySettingsDoc) async {
    for (final g in HostedGateways.all) {
      final data = bySettingsDoc[g.settingsDoc];
      final ref = db.collection(Setting).doc(g.settingsDoc);
      if (data == null) {
        await ref.delete();
      } else {
        await ref.set(data);
      }
    }
    loaded = await FireStoreUtils.getHostedGatewaySettings();
  }

  bool offered(String method, String? regionId) => RegionService.hostedGatewaySettings(HostedGateways.of(method)!, loaded[method], regionId).enable == true;

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.firestore = db;
    for (final r in const [('cm', 'CM'), ('dla', 'CM'), ('ga', 'GA'), ('gn', 'GN'), ('in', 'IN'), ('dkr', 'SN'), ('abj', 'CI'), ('nocountry', '')]) {
      await db.collection(RegionService.regionsCollection).doc(r.$1).set({'id': r.$1, 'name': r.$1, 'countryCode': r.$2});
    }
    await RegionService.ensureLoaded(force: true);
  });

  group('one country each', () {
    test('PI-SPI (#92) shows in every UEMOA country and nowhere else', () async {
      await store({'pispi_settings': {'enable': true, 'isSandbox': true}});
      expect(offered(HostedGateways.pispi, 'dkr'), isTrue, reason: 'Senegal');
      expect(offered(HostedGateways.pispi, 'abj'), isTrue, reason: "Côte d'Ivoire");
      expect(offered(HostedGateways.pispi, 'cm'), isFalse, reason: 'Cameroon is CEMAC (XAF), not UEMOA');
      expect(offered(HostedGateways.pispi, 'gn'), isFalse, reason: 'Guinea is not in the UEMOA');
      expect(HostedGateways.of(HostedGateways.pispi)!.servedCountries, {'BJ', 'BF', 'CI', 'GW', 'ML', 'NE', 'SN', 'TG'});
      // The admin's list decides when it names regions.
      await store({'pispi_settings': {'enable': true, 'isSandbox': true, 'regionIds': ['abj']}});
      expect(offered(HostedGateways.pispi, 'abj'), isTrue);
      expect(offered(HostedGateways.pispi, 'dkr'), isFalse);
    });

    test('every gateway is switched on, each shows only in its own country', () async {
      await store({for (final g in HostedGateways.all) g.settingsDoc: {'enable': true}});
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
      expect(offered(HostedGateways.myCoolPay, 'nocountry'), isFalse, reason: 'a region without countryCode is in no country');
    });

    test('a provider whose region is unknown sees none of them (the other gateways keep their rule)', () async {
      await store({for (final g in HostedGateways.all) g.settingsDoc: {'enable': true}});
      for (final g in HostedGateways.all) {
        expect(offered(g.method, null), isFalse, reason: g.method);
        expect(offered(g.method, ''), isFalse, reason: g.method);
        expect(offered(g.method, 'no-such-region'), isFalse, reason: g.method);
      }
      expect(RegionService.isAvailableInRegion(const ['cm'], null), isTrue, reason: 'unknown region hides nothing for the old gateways');
      expect(RegionService.isGatewayAvailable('xendit_settings', null), isTrue);
    });

    test('regionIds name exactly the regions a gateway shows in, whatever their country', () async {
      await store({
        'mycoolpay_settings': {
          'enable': true,
          'regionIds': ['dla', 'ga'],
        },
      });
      expect(offered(HostedGateways.myCoolPay, 'dla'), isTrue);
      expect(offered(HostedGateways.myCoolPay, 'cm'), isFalse, reason: 'not listed');
      expect(offered(HostedGateways.myCoolPay, 'ga'), isTrue, reason: 'listed: the list decides, even outside Cameroon');
      expect(offered(HostedGateways.myCoolPay, null), isFalse, reason: 'an unknown region still sees none');
    });

    test('the admin can move a gateway to another country with countryCode', () async {
      await store({
        'mypvit_settings': {'enable': true, 'countryCode': 'cm'},
      });
      expect(offered(HostedGateways.myPvit, 'cm'), isTrue);
      expect(offered(HostedGateways.myPvit, 'ga'), isFalse);
    });

    test('switched off, never set up, or removed: not offered, and nothing stale is kept', () async {
      await store({
        'sebpay_cm_settings': {'enable': false},
      });
      expect(offered(HostedGateways.sebpayCm, 'cm'), isFalse);
      expect(offered(HostedGateways.myCoolPay, 'cm'), isFalse, reason: 'no settings document');
      expect(loaded.containsKey(HostedGateways.myCoolPay), isFalse);

      await store({
        'sebpay_cm_settings': {
          'enable': true,
          'regionIds': ['dla'],
        },
      });
      expect(offered(HostedGateways.sebpayCm, 'dla'), isTrue);
      expect(offered(HostedGateways.sebpayCm, 'cm'), isFalse);

      await store({});
      expect(loaded, isEmpty, reason: 'the admin removed the document');
      expect(offered(HostedGateways.sebpayCm, 'dla'), isFalse);

      // Set up again without regionIds: the old list is forgotten.
      await store({
        'sebpay_cm_settings': {'enable': true},
      });
      expect(offered(HostedGateways.sebpayCm, 'cm'), isTrue);
    });

    test('the settings keep the document\'s keys (like the other gateways), as JSON, and the country rule keeps them', () async {
      final s = HostedGatewaySettings.fromJson({'enable': 'true', 'privateKey': 'priv-1', 'secretKey': 'sec-1', 'name': 'MyCoolPay', 'updatedAt': Object()});
      expect(s.enable, isTrue);
      expect(s.text('secretKey'), 'sec-1');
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
      mcp.enable = false;
      expect(HostedGatewaySettings.fromJson(mcp.toJson()).enable, isFalse, reason: 'switched off stays off once copied again');
      expect(s.toJson().containsKey('updatedAt'), isFalse, reason: 'only JSON-safe values');
      expect(() => jsonEncode(s.toJson()), returnsNormally);
      await store({
        'mycoolpay_settings': {
          'enable': true,
          'privateKey': 'priv-2',
          'publicKey': 'pub-2',
          'regionIds': ['cm'],
        },
      });
      final HostedGatewaySettings stored = loaded[HostedGateways.myCoolPay]!;
      expect(stored.text('publicKey'), 'pub-2');
      expect(stored.toJson().containsKey('regionIds'), isFalse, reason: 'RegionService keeps them');
      final HostedGatewaySettings checkout = RegionService.hostedGatewaySettings(HostedGateways.of(HostedGateways.myCoolPay)!, stored, 'cm');
      expect(checkout.enable, isTrue);
      expect(checkout.text('publicKey'), 'pub-2');
      expect(checkout.text('privateKey'), isEmpty, reason: '#92: never kept');
    });
  });

  group('the gateway list and the charge', () {
    test('each is a payment method of the plan checkout, with its logo', () {
      for (final g in HostedGateways.all) {
        expect(PaymentGateway.values.byName(g.method).name, g.method);
        expect(g.logo, startsWith('assets/images/'));
        expect(RegExp(r'^[a-z0-9_]{2,40}$').hasMatch(g.financeKey), isTrue, reason: 'payment_receipts rule');
      }
      expect(HostedGateways.isHosted('xendit'), isFalse);
      expect(HostedGateways.isHosted('sebpayGn'), isTrue);
    });

    test('the provider reads the brand, the purchase keeps the method name, the others read as before', () {
      expect(PaymentMethodLabel.of('myPvit'), 'MyPVIT');
      expect(PaymentMethodLabel.of('myCoolPay'), 'MyCoolPay');
      expect(PaymentMethodLabel.of('sebpayGn'), 'Sebpay');
      for (final m in PaymentGateway.values.where((m) => !HostedGateways.isHosted(m.name))) {
        expect(PaymentMethodLabel.of(m.name), m.name.capitalizeString(), reason: m.name);
      }
      expect(PaymentMethodLabel.of('free'), 'Free');
      expect(PaymentMethodLabel.of(''), '');
    });

    test('XAF in Cameroon and Gabon, GNF in Guinea; whole amounts only', () {
      expect(HostedGatewayCharge.of(HostedGateways.myCoolPay, '5000.0', 'XAF')?.amountNum, 5000);
      expect(HostedGatewayCharge.of(HostedGateways.myCoolPay, '5000', 'xaf ')?.currency, 'XAF');
      expect(HostedGatewayCharge.of(HostedGateways.myCoolPay, '5000', 'GNF'), isNull);
      expect(HostedGatewayCharge.of(HostedGateways.sebpayGn, '75000', 'GNF')?.amountNum, 75000);
      expect(HostedGatewayCharge.of(HostedGateways.sebpayGn, '75000', 'XAF'), isNull);
      expect(HostedGatewayCharge.of(HostedGateways.myPvit, '1500.4', 'XAF')?.amountNum, 1500);
      expect(HostedGatewayCharge.of(HostedGateways.myPvit, '1500.4', 'XAF')?.amountNum, isA<int>());
      expect(HostedGatewayCharge.of(HostedGateways.myPvit, '0', 'XAF'), isNull);
      expect(HostedGatewayCharge.of(HostedGateways.myPvit, 'abc', 'XAF'), isNull);
      expect(HostedGatewayCharge.of(HostedGateways.myPvit, '1500', null), isNull);
      expect(HostedGatewayCharge.of('stripe', '1500', 'XAF'), isNull);
    });
  });

  group('a payment', () {
    late _Backend backend;

    Future<void> app(WidgetTester tester) async {
      await tester.pumpWidget(GetMaterialApp(translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), builder: EasyLoading.init(), home: const Scaffold(body: Text('checkout'))));
    }

    HostedGatewayScreen screen() => const HostedGatewayScreen(
      start: HostedPaymentStart(paymentId: 'Pay1234567890abcdefg', checkoutUrl: 'https://checkout.example/PAY1', returnUrl: 'https://us-central1-x.cloudfunctions.net/payReturn'),
      title: 'MyCoolPay',
      pollEvery: Duration(seconds: 1),
      confirmEvery: Duration(milliseconds: 500),
      confirmFor: Duration(seconds: 5),
      showWebView: false,
    );

    Future<HostedCheckoutOutcome> payPlan({String method = HostedGateways.myCoolPay, String amount = '5000', String currency = 'XAF', String regionId = 'cm'}) =>
        HostedGatewayCheckout.pay(
          method: method,
          charge: HostedGatewayCharge.of(method, amount, currency)!,
          regionId: regionId,
          purpose: 'provider_subscription',
          reason: 'Gold plan',
          name: ' Ada Provider ',
          phone: '',
          email: 'ada@example.com',
        );

    setUp(() {
      backend = _Backend();
      HostedGatewayService.backend = backend;
      HostedGatewayCheckout.showWebView = false;
    });

    tearDown(() => HostedGatewayCheckout.showWebView = true);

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

    testWidgets('back asks before leaving, and only "Yes" leaves', (tester) async {
      await app(tester);
      final Future<HostedPaymentState?> result = Get.to<HostedPaymentState>(() => screen())!;
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pump();
      expect(find.text('Are you sure you want to cancel this payment?'), findsOneWidget);
      await tester.tap(find.text('No'));
      await tester.pump();
      expect(find.byType(HostedGatewayScreen), findsOneWidget, reason: 'still paying');
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pump();
      await tester.tap(find.text('Yes'));
      await tester.pumpAndSettle();
      expect(await result, HostedPaymentState.cancelled);
      expect(backend.asked.last.abandon, isTrue, reason: 'the server is told, and asked once more');
    });

    testWidgets('links to another app open outside, the gateway\'s pages inside', (tester) async {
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

    testWidgets('paid: the server was asked for the plan\'s charge, the region and the purpose, with no key; nothing is shown', (tester) async {
      await app(tester);
      backend.answers = [HostedPaymentState.paid];
      final Future<HostedCheckoutOutcome> pending = payPlan();
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      final HostedCheckoutOutcome outcome = await pending;
      expect(outcome.paid, isTrue);
      expect(outcome.paymentId, 'Pay1234567890abcdefg');
      expect(backend.started.single, {
        'gateway': 'myCoolPay',
        'amount': 5000,
        'currency': 'XAF',
        'regionId': 'cm',
        'purpose': {'kind': 'provider_subscription'},
        'reason': 'Gold plan',
        'lang': 'en',
        'customer': {'name': 'Ada Provider', 'email': 'ada@example.com'},
      });
      expect(jsonEncode(backend.started.single).toLowerCase().contains('key'), isFalse);
      expect(find.text('checkout'), findsOneWidget, reason: 'back on the checkout, which runs its own success step');
    });

    testWidgets('not paid: the provider is told why, with the reference', (tester) async {
      await app(tester);
      final Future<HostedCheckoutOutcome> pending = payPlan(method: HostedGateways.sebpayGn, amount: '75000', currency: 'GNF', regionId: 'gn');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      tester.state<HostedGatewayScreenState>(find.byType(HostedGatewayScreen)).cameBack();
      bool closed = false;
      pending.then((_) => closed = true);
      // The server never confirms: the screen gives up after confirmFor (90 s).
      for (int i = 0; i < 200 && !closed; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(closed, isTrue);
      final HostedCheckoutOutcome outcome = await pending;
      expect(outcome.paid, isFalse);
      expect(outcome.state, HostedPaymentState.pending);
      expect(backend.started.single['amount'], 75000);
      expect(backend.started.single['currency'], 'GNF');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('Pay1234567890abcdefg'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('a refusal to open is explained, and nothing opens', (tester) async {
      await app(tester);
      backend.refuse = const HostedPaymentException('gateway_not_in_region');
      final Future<HostedCheckoutOutcome> pending = payPlan(regionId: 'in');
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

    testWidgets('a charge the gateway cannot take is refused before anything opens', (tester) async {
      await app(tester);
      expect(HostedGatewayCharge.start(HostedGateways.myPvit, '5000', 'USD'), isNull);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('MyPVIT cannot take payments in this currency. Choose another payment method.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(backend.started, isEmpty);
    });

    test('every outcome but paid tells the provider what happened', () {
      expect(HostedGatewayCheckout.outcomeMessage(HostedPaymentState.paid, 'r'), isNull);
      for (final s in HostedPaymentState.values.where((s) => s != HostedPaymentState.paid)) {
        expect(HostedGatewayCheckout.outcomeMessage(s, 'REF1'), isNotEmpty, reason: s.name);
      }
      expect(HostedGatewayCheckout.outcomeMessage(HostedPaymentState.pending, 'REF1'), contains('REF1'));
    });
  });

  group('the plan is given only when the server says paid (SubscriptionController.hostedGatewayPayment)', () {
    late _Backend backend;
    late _PlanCheckout plan;

    Future<void> app(WidgetTester tester) async {
      await tester.pumpWidget(GetMaterialApp(translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), builder: EasyLoading.init(), home: const Scaffold(body: Text('plans'))));
    }

    /// Pay Now on the plan checkout; the flag turns true once it has ended.
    ({Future<void> run, bool Function() ended}) payNow({String amount = '5000.0'}) {
      bool ended = false;
      final Future<void> run = plan.hostedGatewayPayment(amount: amount).whenComplete(() => ended = true);
      return (run: run, ended: () => ended);
    }

    /// Runs the test clock until [ended] (the screen's timers are 4 s, 2 s
    /// and 90 s by default), then lets the routes settle.
    Future<void> runUntil(WidgetTester tester, bool Function() ended) async {
      for (int i = 0; i < 200 && !ended(); i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pumpAndSettle();
      expect(ended(), isTrue, reason: 'the checkout ended');
    }

    /// The last toast runs out before the test ends.
    Future<void> toastsGone(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    }

    /// The gateway page is open (payStart answered, the route pushed).
    Future<HostedGatewayScreenState> pageOpen(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(HostedGatewayScreen), findsOneWidget);
      return tester.state<HostedGatewayScreenState>(find.byType(HostedGatewayScreen));
    }

    setUp(() async {
      backend = _Backend();
      HostedGatewayService.backend = backend;
      HostedGatewayCheckout.showWebView = false;
      // Cameroon pays in XAF, Guinea in GNF: the provider's region decides the currency.
      await db.collection(Currency).doc('xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'decimal_degits': 0});
      await db.collection(Currency).doc('gnf').set({'id': 'gnf', 'code': 'GNF', 'name': 'Guinean franc', 'symbol': 'FG', 'decimal_degits': 0});
      await db.collection(RegionService.regionsCollection).doc('cm').set({'id': 'cm', 'name': 'cm', 'countryCode': 'CM', 'currencyId': 'xaf'});
      await db.collection(RegionService.regionsCollection).doc('gn').set({'id': 'gn', 'name': 'gn', 'countryCode': 'GN', 'currencyId': 'gnf'});
      await RegionService.ensureLoaded(force: true);
      RegionService.providerRegionId = 'cm';
      plan = _PlanCheckout();
      plan.selectedPaymentMethod.value = HostedGateways.myCoolPay;
      plan.selectedSubscriptionPlan.value = SubscriptionPlanModel(id: 'gold', name: 'Gold plan', price: '5000');
      plan.userModel.value = User(id: 'p1', firstName: 'Ada', lastName: 'Provider', email: 'ada@example.com', phoneNumber: '+237600000000');
    });

    tearDown(() {
      HostedGatewayCheckout.showWebView = true;
      RegionService.providerRegionId = null;
    });

    testWidgets('paid: the plan is given exactly once, for the region\'s currency', (tester) async {
      await app(tester);
      backend.answers = [HostedPaymentState.pending, HostedPaymentState.paid];
      final pay = payNow();
      await pageOpen(tester);
      expect(plan.plansGiven, 0, reason: 'nothing is given while the page is open');
      await tester.pump(const Duration(seconds: 5));
      expect(plan.plansGiven, 0, reason: 'pending is not paid');
      await runUntil(tester, pay.ended);
      expect(plan.plansGiven, 1);
      expect(backend.started.single, {
        'gateway': 'myCoolPay',
        'amount': 5000,
        'currency': 'XAF',
        'regionId': 'cm',
        'purpose': {'kind': 'provider_subscription'},
        'reason': 'Gold plan',
        'lang': 'en',
        'customer': {'name': 'Ada Provider', 'phone': '+237600000000', 'email': 'ada@example.com'},
      });
      await toastsGone(tester);
      expect(plan.plansGiven, 1, reason: 'and never again');
    });

    testWidgets('paid in Guinea: GNF and the provider\'s region go to the server', (tester) async {
      await app(tester);
      RegionService.providerRegionId = 'gn';
      plan.selectedPaymentMethod.value = HostedGateways.sebpayGn;
      backend.answers = [HostedPaymentState.paid];
      final pay = payNow(amount: '75000.0');
      await pageOpen(tester);
      await runUntil(tester, pay.ended);
      expect(plan.plansGiven, 1);
      expect(backend.started.single['currency'], 'GNF');
      expect(backend.started.single['amount'], 75000);
      expect(backend.started.single['regionId'], 'gn');
      await toastsGone(tester);
    });

    for (final HostedPaymentState answer in const [HostedPaymentState.failed, HostedPaymentState.cancelled, HostedPaymentState.mismatch, HostedPaymentState.expired]) {
      testWidgets('the server says ${answer.name}: no plan', (tester) async {
        await app(tester);
        backend.answers = [answer];
        final pay = payNow();
        await pageOpen(tester);
        await tester.pump(const Duration(seconds: 5));
        await runUntil(tester, pay.ended);
        expect(find.byType(HostedGatewayScreen), findsNothing);
        expect(backend.asked, isNotEmpty, reason: 'the server was asked');
        expect(plan.plansGiven, 0);
        await toastsGone(tester);
        expect(plan.plansGiven, 0);
      });
    }

    testWidgets('leaving the page (nothing paid): cancelled, no plan', (tester) async {
      await app(tester);
      final pay = payNow();
      final HostedGatewayScreenState page = await pageOpen(tester);
      await page.leave();
      await runUntil(tester, pay.ended);
      expect(backend.asked.last.abandon, isTrue);
      expect(plan.plansGiven, 0);
      await toastsGone(tester);
    });

    testWidgets('no word from the server after coming back: pending, no plan', (tester) async {
      await app(tester);
      final pay = payNow();
      final HostedGatewayScreenState page = await pageOpen(tester);
      page.cameBack();
      await tester.pump(const Duration(seconds: 60));
      expect(pay.ended(), isFalse, reason: 'still confirming (90 s)');
      await runUntil(tester, pay.ended);
      expect(backend.asked.length, greaterThan(2), reason: 'asked again and again');
      expect(plan.plansGiven, 0);
      expect(find.textContaining('Pay1234567890abcdefg'), findsOneWidget, reason: 'the reference is given for support');
      await toastsGone(tester);
    });

    testWidgets('payStart refused: nothing opens, no plan', (tester) async {
      await app(tester);
      backend.refuse = const HostedPaymentException('gateway_not_in_region');
      final pay = payNow();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      await runUntil(tester, pay.ended);
      expect(find.byType(HostedGatewayScreen), findsNothing);
      expect(backend.asked, isEmpty);
      expect(plan.plansGiven, 0);
      expect(find.text('MyCoolPay is not available in your country. Choose another payment method.'), findsOneWidget);
      await toastsGone(tester);
    });

    testWidgets('a currency the gateway does not take: payStart is never called, no plan', (tester) async {
      await app(tester);
      RegionService.providerRegionId = 'gn'; // GNF, but MyCoolPay takes XAF only
      final pay = payNow();
      await runUntil(tester, pay.ended);
      expect(backend.started, isEmpty);
      expect(plan.plansGiven, 0);
      await toastsGone(tester);
    });

    testWidgets('a second Pay Now while the first is open starts no second payment', (tester) async {
      await app(tester);
      backend.answers = [HostedPaymentState.pending, HostedPaymentState.paid];
      final first = payNow();
      // A double tap: the loader is up, payStart has not answered yet.
      final tap2 = payNow();
      await tester.pump();
      expect(tap2.ended(), isTrue, reason: 'ignored at once');
      await pageOpen(tester);
      // Again while the gateway page is open.
      final tap3 = payNow();
      await tester.pump();
      expect(tap3.ended(), isTrue, reason: 'ignored at once');
      expect(backend.started, hasLength(1));
      expect(find.byType(HostedGatewayScreen), findsOneWidget);
      expect(first.ended(), isFalse);
      await runUntil(tester, first.ended);
      expect(plan.plansGiven, 1);
      await toastsGone(tester);

      // Once it has ended, Pay Now works again (here: failed, so no plan).
      backend.answers = [HostedPaymentState.failed];
      final again = payNow();
      await pageOpen(tester);
      expect(backend.started, hasLength(2));
      await runUntil(tester, again.ended);
      expect(plan.plansGiven, 1);
      await toastsGone(tester);
    });

    testWidgets('a refused payStart frees Pay Now for another try', (tester) async {
      await app(tester);
      backend.refuse = const HostedPaymentException('gateway_unreachable');
      final first = payNow();
      await tester.pump(const Duration(milliseconds: 150));
      await runUntil(tester, first.ended);
      await toastsGone(tester);
      backend.refuse = null;
      backend.answers = [HostedPaymentState.paid];
      final second = payNow();
      await pageOpen(tester);
      await runUntil(tester, second.ended);
      expect(backend.started, hasLength(1));
      expect(plan.plansGiven, 1);
      await toastsGone(tester);
    });
  });

  tearDown(Get.reset);
}
