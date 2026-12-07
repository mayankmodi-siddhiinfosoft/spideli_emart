import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/controller/subscription_controller.dart';
import 'package:vendor/lang/app_en.dart';
import 'package:vendor/models/currency_model.dart';
import 'package:vendor/models/payment_model/hosted_gateway_settings.dart';
import 'package:vendor/models/region_model.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/payment/hosted_gateway/hosted_gateway_charge.dart';
import 'package:vendor/payment/hosted_gateway/hosted_gateway_checkout.dart';
import 'package:vendor/payment/hosted_gateway/hosted_gateway_screen.dart';
import 'package:vendor/payment/hosted_gateway/hosted_gateway_service.dart';
import 'package:vendor/payment/hosted_gateway/hosted_gateways.dart';
import 'package:vendor/utils/preferences.dart';
import 'package:vendor/utils/region_service.dart';
import 'package:vendor/utils/store_money.dart';
import 'package:vendor/utils/transaction_guard.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// The hosted gateways (MyCoolPay, MyPVIT, Sebpay Cameroon and Guinea) in the
/// store app's plan checkout: one country each, keys in their settings, the
/// plan granted only on the provider's word.
class _Backend implements HostedPaymentBackend {
  final List<Map<String, dynamic>> started = [];
  final List<({String id, bool abandon})> asked = [];
  HostedPaymentException? refuse;
  List<HostedPaymentState> answers = [HostedPaymentState.pending];

  /// The server does not answer.
  bool silent = false;

  @override
  Future<HostedPaymentStart> start(Map<String, dynamic> request) async {
    started.add(request);
    if (refuse != null) {
      // As a server does: the refusal comes a moment later (the loader is up).
      await Future<void>.delayed(const Duration(milliseconds: 100));
      throw refuse!;
    }
    return const HostedPaymentStart(paymentId: 'Pay1234567890abcdefg', checkoutUrl: 'https://checkout.example/PAY1', returnUrl: 'https://us-central1-x.cloudfunctions.net/payReturn');
  }

  @override
  Future<HostedPaymentState> status(String paymentId, {bool abandon = false}) async {
    asked.add((id: paymentId, abandon: abandon));
    if (silent) throw const HostedPaymentException('gateway_unreachable');
    return answers.length > 1 ? answers.removeAt(0) : answers.first;
  }
}

/// The plan checkout with its success step counted instead of run: recordPaid
/// writes the plan to the store (Firestore), which a test has not. Built
/// directly, so onInit (Firestore too) never runs.
class _PlanCheckout extends SubscriptionController {
  int placed = 0;

  @override
  Future<void> recordPaid(StorePlanPurchase purchase, {bool pageCloses = false}) async {
    placed++;
  }
}

StorePlanPurchase _purchase(SubscriptionController c, String amount) => StorePlanPurchase.of(
  user: c.userModel.value,
  plan: c.selectedSubscriptionPlan.value,
  section: c.selectedSectionModel.value,
  method: c.selectedPaymentMethod.value,
  amount: num.parse(amount),
  userId: 'u',
);

void main() {
  final regions = [
    RegionModel(id: 'cm', name: 'Cameroun', countryCode: 'CM', currencyId: 'xaf'),
    RegionModel(id: 'dla', name: 'Douala-Cameroun', countryCode: 'cm ', currencyId: 'xaf'),
    RegionModel(id: 'ga', name: 'Gabon', countryCode: 'GA', currencyId: 'xaf'),
    RegionModel(id: 'gn', name: 'Guinee', countryCode: 'GN', currencyId: 'gnf'),
    RegionModel(id: 'in', name: 'India', countryCode: 'IN', currencyId: 'inr'),
    RegionModel(id: 'dkr', name: 'Dakar-Senegal', countryCode: 'SN', currencyId: 'xof'),
    RegionModel(id: 'abj', name: 'Abidjan', countryCode: 'CI', currencyId: 'xof'),
    RegionModel(id: 'old', name: 'Region without a country', currencyId: 'xaf'),
  ];
  final currencies = {
    'xaf': CurrencyModel(id: 'xaf', code: 'XAF', symbol: 'FCFA', decimalDigits: 0),
    'gnf': CurrencyModel(id: 'gnf', code: 'GNF', symbol: 'FG', decimalDigits: 0),
    'inr': CurrencyModel(id: 'inr', code: 'INR', symbol: '₹', decimalDigits: 2),
    'xof': CurrencyModel(id: 'xof', code: 'XOF', symbol: 'CFA', decimalDigits: 0),
  };

  Future<void> store(Map<String, Map<String, dynamic>> byPrefsKey, {Map<String, List<String>> regionIds = const {}}) async {
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    for (final g in HostedGateways.all) {
      final data = byPrefsKey[g.prefsKey];
      // As FireStoreUtils.getPaymentSettingsData stores them.
      RegionService.rememberGatewayRegions(g.prefsKey, regionIds[g.prefsKey]);
      await Preferences.setString(g.prefsKey, data == null ? '' : jsonEncode(HostedGatewaySettings.fromJson(data).toJson()));
    }
  }

  bool offered(String method, String? regionId) => HostedGatewaySettings.fromJson(RegionService.gatewaySettings(HostedGateways.of(method)!.prefsKey, regionId)).enable == true;

  setUp(() => RegionService.seedForTest(regions: regions, currencies: currencies));

  tearDown(() {
    RegionService.seedForTest();
    RegionService.storeRegionId = null;
    Get.reset();
  });

  group('one country each', () {
    test('PI-SPI (#92) shows in every UEMOA country and nowhere else', () async {
      await store({Preferences.pispiSettings: {'enable': true, 'isSandbox': true}});
      expect(offered(HostedGateways.pispi, 'dkr'), isTrue, reason: 'Senegal');
      expect(offered(HostedGateways.pispi, 'abj'), isTrue, reason: "Côte d'Ivoire");
      expect(offered(HostedGateways.pispi, 'cm'), isFalse, reason: 'Cameroon is CEMAC (XAF), not UEMOA');
      expect(offered(HostedGateways.pispi, 'gn'), isFalse, reason: 'Guinea is not in the UEMOA');
      expect(HostedGateways.of(HostedGateways.pispi)!.servedCountries, {'BJ', 'BF', 'CI', 'GW', 'ML', 'NE', 'SN', 'TG'});
      // The admin's list decides when it names regions.
      await store({Preferences.pispiSettings: {'enable': true, 'isSandbox': true}}, regionIds: {Preferences.pispiSettings: ['abj']});
      expect(offered(HostedGateways.pispi, 'abj'), isTrue);
      expect(offered(HostedGateways.pispi, 'dkr'), isFalse);
    });

    test('the regions document gives the country', () {
      expect(RegionModel.fromJson({'name': 'Cameroun', 'countryCode': 'CM'}, docId: 'cm').countryCode, 'CM');
      expect(RegionModel.fromJson({'name': 'Old'}, docId: 'old').countryCode, isNull);
    });

    test('every gateway is switched on, each shows only in its own country', () async {
      await store({for (final g in HostedGateways.all) g.prefsKey: {'enable': true}});
      expect(offered(HostedGateways.myCoolPay, 'cm'), isTrue);
      expect(offered(HostedGateways.myCoolPay, 'dla'), isTrue, reason: 'every region of Cameroon, whatever the case of its code');
      expect(offered(HostedGateways.sebpayCm, 'cm'), isTrue);
      expect(offered(HostedGateways.myPvit, 'ga'), isTrue);
      expect(offered(HostedGateways.sebpayGn, 'gn'), isTrue);
      expect(offered(HostedGateways.myCoolPay, 'ga'), isFalse, reason: 'Cameroon only');
      expect(offered(HostedGateways.myPvit, 'cm'), isFalse, reason: 'Gabon only, though both use XAF');
      expect(offered(HostedGateways.sebpayGn, 'cm'), isFalse);
      expect(offered(HostedGateways.sebpayCm, 'gn'), isFalse);
      expect(offered(HostedGateways.myCoolPay, 'in'), isFalse);
      expect(offered(HostedGateways.myCoolPay, 'old'), isFalse, reason: 'a region without a country matches none');
    });

    test('a store whose region is unknown sees none of them (the other gateways show)', () async {
      await store({for (final g in HostedGateways.all) g.prefsKey: {'enable': true}});
      for (final g in HostedGateways.all) {
        expect(offered(g.method, null), isFalse, reason: g.method);
        expect(offered(g.method, ''), isFalse, reason: g.method);
        expect(offered(g.method, 'no-such-region'), isFalse, reason: g.method);
      }
      expect(RegionService.isAvailableInRegion(const ['cm'], null), isTrue, reason: 'the other gateways keep today\'s rule');
      expect(RegionService.isGatewayAvailable('stripeSettings', null), isTrue);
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

    test('switched off, or never set up, it is not offered', () async {
      await store({'sebpayCmSettings': {'enable': false}});
      expect(offered(HostedGateways.sebpayCm, 'cm'), isFalse);
      expect(offered(HostedGateways.myCoolPay, 'cm'), isFalse, reason: 'no settings document');
      expect(RegionService.gatewaySettings('myCoolPaySettings', 'cm'), isEmpty);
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

  group('the gateway list and the charge', () {
    test('each is a payment method with its settings document, its currency and its logo', () {
      expect(HostedGateways.all.map((g) => g.settingsDoc), ['mycoolpay_settings', 'mypvit_settings', 'sebpay_cm_settings', 'sebpay_gn_settings', 'pispi_settings']);
      expect(HostedGateways.all.map((g) => g.prefsKey), [Preferences.myCoolPaySettings, Preferences.myPvitSettings, Preferences.sebpayCmSettings, Preferences.sebpayGnSettings, Preferences.pispiSettings]);
      for (final g in HostedGateways.all) {
        expect(PaymentGateway.values.byName(g.method).name, g.method);
        expect(HostedGateways.isHosted(g.method), isTrue);
        expect(g.logo, startsWith('assets/images/'));
      }
      expect(HostedGateways.isHosted(PaymentGateway.orangeMoney.name), isFalse);
      expect(HostedGateways.isHosted(null), isFalse);
    });

    test('XAF in Cameroon and Gabon, GNF in Guinea; whole amounts only', () {
      expect(HostedGatewayCharge.canCharge(HostedGateways.myCoolPay, 'XAF'), isTrue);
      expect(HostedGatewayCharge.canCharge(HostedGateways.myCoolPay, 'xaf'), isTrue);
      expect(HostedGatewayCharge.canCharge(HostedGateways.myCoolPay, 'GNF'), isFalse);
      expect(HostedGatewayCharge.canCharge(HostedGateways.sebpayGn, 'GNF'), isTrue);
      expect(HostedGatewayCharge.canCharge(HostedGateways.sebpayGn, 'XAF'), isFalse);
      expect(HostedGatewayCharge.of(HostedGateways.myPvit, '1500.4', 'XAF')?.amountNum, 1500);
      expect(HostedGatewayCharge.of(HostedGateways.myPvit, 15000.0, 'XAF')?.amountNum, 15000);
      expect(HostedGatewayCharge.of(HostedGateways.sebpayGn, '75000', 'gnf')?.currency, 'GNF');
      expect(HostedGatewayCharge.of(HostedGateways.myPvit, '0', 'XAF'), isNull);
      expect(HostedGatewayCharge.of(HostedGateways.myPvit, 'abc', 'XAF'), isNull);
      expect(HostedGatewayCharge.of(HostedGateways.myPvit, '1500', null), isNull);
      expect(HostedGatewayCharge.of(PaymentGateway.stripe.name, '1500', 'XAF'), isNull, reason: 'only the hosted gateways');
      expect(HostedGatewayCharge.refusal(HostedGateways.myPvit, '1500', 'USD'), '@method cannot take payments in this currency. Choose another payment method.'.trParams({'method': 'MyPVIT'}));
    });

    test('the store reads the brand, the subscription keeps the method name; the others read as before', () {
      expect(PaymentMethodLabel.of('myPvit'), 'MyPVIT');
      expect(PaymentMethodLabel.of('sebpayGn'), 'Sebpay');
      expect(PaymentMethodLabel.of('sebpayCm'), 'Sebpay');
      expect(PaymentMethodLabel.of('myCoolPay'), 'MyCoolPay');
      for (final m in PaymentGateway.values.where((m) => !HostedGateways.isHosted(m.name))) {
        expect(PaymentMethodLabel.of(m.name), m.name.capitalizeString(), reason: m.name);
      }
      expect(PaymentMethodLabel.of(''), '');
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

    testWidgets('the back button asks first, and only "Yes" leaves', (tester) async {
      await app(tester);
      final Future<HostedPaymentState?> result = Get.to<HostedPaymentState>(() => screen())!;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();
      expect(find.text('Are you sure you want to cancel this payment?'), findsOneWidget);
      await tester.tap(find.text('No'));
      await tester.pumpAndSettle();
      expect(find.byType(HostedGatewayScreen), findsOneWidget, reason: 'still paying');
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Yes'));
      await tester.pumpAndSettle();
      expect(await result, HostedPaymentState.cancelled);
      expect(backend.asked.last.abandon, isTrue);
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

    testWidgets('a refusal to open is explained, and nothing opens', (tester) async {
      await app(tester);
      backend.refuse = const HostedPaymentException('gateway_not_in_region');
      final Future<HostedCheckoutOutcome> pending = HostedGatewayCheckout.pay(
        method: HostedGateways.myCoolPay,
        charge: HostedGatewayCharge.of(HostedGateways.myCoolPay, '5000', 'XAF')!,
        regionId: 'in',
        purpose: 'store_subscription',
      );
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

    testWidgets('the plan checkout asks the server for the plan price in the store\'s currency and region, and sends no key', (tester) async {
      await app(tester);
      backend.refuse = const HostedPaymentException('gateway_refused');
      RegionService.storeRegionId = 'cm';
      final SubscriptionController controller = SubscriptionController();
      controller.selectedPaymentMethod.value = HostedGateways.sebpayCm;
      controller.selectedSubscriptionPlan.value.name = 'Gold';
      controller.userModel.value = UserModel(firstName: 'Awa', lastName: 'Ngono', phoneNumber: '677000000', email: 'awa@example.com');
      final Future<void> pending = controller.hostedGatewayPayment(amount: '15000.0', purchase: _purchase(controller, '15000.0'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      await pending;
      expect(backend.started, hasLength(1));
      final Map<String, dynamic> request = backend.started.single;
      expect(request['gateway'], 'sebpayCm');
      expect(request['amount'], 15000);
      expect(request['currency'], 'XAF');
      expect(request['regionId'], 'cm');
      expect(request['purpose'], {'kind': 'store_subscription'});
      expect(request['reason'], 'Gold');
      expect(request['customer'], {'name': 'Awa Ngono', 'phone': '677000000', 'email': 'awa@example.com'});
      expect(jsonEncode(request).toLowerCase(), isNot(contains('key')));
      // The loader closes (its animation), then the toast shows.
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Sebpay refused the payment. Try again or choose another payment method.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('a plan priced in another currency is refused before the server is asked', (tester) async {
      await app(tester);
      RegionService.storeRegionId = 'in';
      final SubscriptionController controller = SubscriptionController();
      controller.selectedPaymentMethod.value = HostedGateways.myCoolPay;
      await controller.hostedGatewayPayment(amount: '15000', purchase: _purchase(controller, '15000'));
      expect(backend.started, isEmpty);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('MyCoolPay cannot take payments in this currency. Choose another payment method.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    group('the plan is granted only when the server says paid', () {
      setUp(() {
        HostedGatewayCheckout.showWebView = false;
        RegionService.storeRegionId = 'cm';
      });

      tearDown(() => HostedGatewayCheckout.showWebView = true);

      _PlanCheckout plan() {
        final _PlanCheckout c = _PlanCheckout();
        c.selectedPaymentMethod.value = HostedGateways.myCoolPay;
        c.selectedSubscriptionPlan.value.name = 'Gold';
        c.userModel.value = UserModel(firstName: 'Awa', lastName: 'Ngono', phoneNumber: '677000000');
        return c;
      }

      /// The plan payment has started: the gateway page is up, nothing granted yet.
      Future<void> opened(WidgetTester tester, _PlanCheckout c) async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(HostedGatewayScreen), findsOneWidget);
        expect(c.placed, 0, reason: 'nothing is granted while the page is open');
      }

      /// The page has closed: the payment method returns having granted the
      /// plan [placed] times, and [toast] shows and runs out.
      Future<void> closed(WidgetTester tester, Future<void> paying, _PlanCheckout c, {required int placed, required Finder toast}) async {
        await tester.pumpAndSettle();
        await paying;
        expect(c.placed, placed, reason: placed == 0 ? 'not paid: the plan must not be granted' : 'paid: granted once');
        expect(find.byType(HostedGatewayScreen), findsNothing);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 300));
        expect(toast, findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
      }

      testWidgets('paid: the plan is granted exactly once', (tester) async {
        await app(tester);
        backend.answers = [HostedPaymentState.pending, HostedPaymentState.paid];
        final _PlanCheckout c = plan();
        final Future<void> paying = c.hostedGatewayPayment(amount: '15000.0', purchase: _purchase(c, '15000.0'));
        await opened(tester, c);
        await tester.pump(const Duration(seconds: 5));
        expect(find.byType(HostedGatewayScreen), findsOneWidget, reason: 'the first answer was pending');
        expect(c.placed, 0);
        await tester.pump(const Duration(seconds: 4));
        await closed(tester, paying, c, placed: 1, toast: find.text('Payment Successful!!'.tr));
        expect(c.placed, 1);
        await tester.pump(const Duration(seconds: 20));
        expect(c.placed, 1, reason: 'the server keeps saying paid; the plan is not granted again');
        expect(backend.started, hasLength(1));
      });

      for (final HostedPaymentState s in [HostedPaymentState.failed, HostedPaymentState.cancelled, HostedPaymentState.mismatch, HostedPaymentState.expired]) {
        testWidgets('the server says ${s.name}: no plan', (tester) async {
          await app(tester);
          backend.answers = [s];
          final _PlanCheckout c = plan();
          final Future<void> paying = c.hostedGatewayPayment(amount: '15000.0', purchase: _purchase(c, '15000.0'));
          await opened(tester, c);
          await tester.pump(const Duration(seconds: 5));
          await closed(tester, paying, c, placed: 0, toast: find.text(HostedGatewayCheckout.outcomeMessage(s, 'Pay1234567890abcdefg')!));
          expect(c.placed, 0);
        });
      }

      testWidgets('leaving the page: cancelled, no plan', (tester) async {
        await app(tester);
        final _PlanCheckout c = plan();
        final Future<void> paying = c.hostedGatewayPayment(amount: '15000.0', purchase: _purchase(c, '15000.0'));
        await opened(tester, c);
        await tester.state<HostedGatewayScreenState>(find.byType(HostedGatewayScreen)).leave();
        await closed(tester, paying, c, placed: 0, toast: find.text('Payment cancelled'.tr));
        expect(backend.asked.last.abandon, isTrue);
        expect(c.placed, 0);
      });

      testWidgets('no word from the server after coming back: pending, no plan', (tester) async {
        await app(tester);
        final _PlanCheckout c = plan();
        final Future<void> paying = c.hostedGatewayPayment(amount: '15000.0', purchase: _purchase(c, '15000.0'));
        await opened(tester, c);
        tester.state<HostedGatewayScreenState>(find.byType(HostedGatewayScreen)).cameBack();
        for (int i = 0; i < 46; i++) {
          await tester.pump(const Duration(seconds: 2));
        }
        await closed(tester, paying, c, placed: 0, toast: find.textContaining('Pay1234567890abcdefg'));
        expect(c.placed, 0);
      });

      testWidgets('payStart refuses: no page, no plan', (tester) async {
        await app(tester);
        backend.refuse = const HostedPaymentException('gateway_refused');
        final _PlanCheckout c = plan();
        final Future<void> paying = c.hostedGatewayPayment(amount: '15000.0', purchase: _purchase(c, '15000.0'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        await paying;
        expect(backend.started, hasLength(1));
        expect(find.byType(HostedGatewayScreen), findsNothing);
        expect(c.placed, 0);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('MyCoolPay refused the payment. Try again or choose another payment method.'), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(c.placed, 0);
      });

      testWidgets('a plan priced in another currency: the server is not asked, no plan', (tester) async {
        await app(tester);
        RegionService.storeRegionId = 'in';
        final _PlanCheckout c = plan();
        await c.hostedGatewayPayment(amount: '15000', purchase: _purchase(c, '15000'));
        expect(backend.started, isEmpty);
        expect(c.placed, 0);
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
      });
    });

    test('every outcome but paid tells the store what happened', () {
      expect(HostedGatewayCheckout.outcomeMessage(HostedPaymentState.paid, 'r'), isNull);
      for (final s in HostedPaymentState.values.where((s) => s != HostedPaymentState.paid)) {
        expect(HostedGatewayCheckout.outcomeMessage(s, 'REF1'), isNotEmpty, reason: s.name);
      }
      expect(HostedGatewayCheckout.outcomeMessage(HostedPaymentState.pending, 'REF1'), contains('REF1'));
    });
  });
}
