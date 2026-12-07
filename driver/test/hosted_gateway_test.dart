import 'dart:convert';

import 'package:driver/app/wallet_screen/payment_list_screen.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/controllers/wallet_controller.dart';
import 'package:driver/lang/app_en.dart';
import 'package:driver/models/currency_model.dart';
import 'package:driver/models/payment_model/hosted_gateway_settings.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/payment/hosted_gateway/hosted_gateway_charge.dart';
import 'package:driver/payment/hosted_gateway/hosted_gateway_checkout.dart';
import 'package:driver/payment/hosted_gateway/hosted_gateway_direct.dart';
import 'package:driver/payment/hosted_gateway/hosted_gateway_screen.dart';
import 'package:driver/payment/hosted_gateway/hosted_gateway_service.dart';
import 'package:driver/payment/hosted_gateway/hosted_gateways.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/preferences.dart';
import 'package:driver/utils/region_service.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:driver/utils/transaction_guard.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// The hosted gateways (MyCoolPay, MyPVIT, Sebpay Cameroon and Guinea) in the
/// driver's wallet top-up: one country each, called with their settings'
/// keys like the other gateways, paid only on the provider's word (the
/// providers' calls are in hosted_gateway_direct_test.dart).
class _Backend implements HostedPaymentBackend {
  final List<Map<String, dynamic>> started = [];
  final List<({String id, bool abandon})> asked = [];
  HostedPaymentException? refuse;
  List<HostedPaymentState> answers = const [HostedPaymentState.pending];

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

void main() {
  late FakeFirebaseFirestore db;

  /// The regions as the admin panel writes them, and the four settings
  /// documents ([byDoc], by `settings/{id}`), read the way the wallet reads them.
  Future<void> setUpDb(Map<String, Map<String, dynamic>> byDoc) async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    for (final r in const [
      {'id': 'cm', 'name': 'Cameroun', 'countryCode': 'CM'},
      {'id': 'dla', 'name': 'Douala-Cameroun', 'countryCode': 'cm'},
      {'id': 'ga', 'name': 'Gabon', 'code': 'GB', 'countryCode': 'GA'},
      {'id': 'gn', 'name': 'Guinee', 'countryCode': 'GN'},
      {'id': 'in', 'name': 'India', 'countryCode': 'IN'},
      {'id': 'dkr', 'name': 'Dakar-Senegal', 'countryCode': 'SN'},
      {'id': 'abj', 'name': 'Abidjan', 'countryCode': 'CI'},
      {'id': 'nocountry', 'name': 'No country'},
    ]) {
      await db.collection('regions').doc(r['id']).set(r);
    }
    await RegionService.ensureLoaded(force: true);
    for (final e in byDoc.entries) {
      await db.collection('settings').doc(e.key).set(e.value);
    }
    await FireStoreUtils.getPaymentSettingsData();
  }

  Map<String, Map<String, dynamic>> allOn() => {for (final g in HostedGateways.all) g.settingsDoc: {'enable': true, 'isSandbox': true, 'name': g.label}};

  bool offered(String method, String? regionId) => HostedGatewaySettings.fromJson(RegionService.gatewaySettings(HostedGateways.of(method)!.prefsKey, regionId)).enable == true;

  group('one country each', () {
    test('PI-SPI (#92) shows in every UEMOA country and nowhere else', () async {
      await setUpDb({'pispi_settings': {'enable': true, 'isSandbox': true}});
      expect(offered(HostedGateways.pispi, 'dkr'), isTrue, reason: 'Senegal');
      expect(offered(HostedGateways.pispi, 'abj'), isTrue, reason: "Côte d'Ivoire");
      expect(offered(HostedGateways.pispi, 'cm'), isFalse, reason: 'Cameroon is CEMAC (XAF), not UEMOA');
      expect(offered(HostedGateways.pispi, 'gn'), isFalse, reason: 'Guinea is not in the UEMOA');
      expect(HostedGateways.of(HostedGateways.pispi)!.servedCountries, {'BJ', 'BF', 'CI', 'GW', 'ML', 'NE', 'SN', 'TG'});
      // The admin's list decides when it names regions.
      await setUpDb({'pispi_settings': {'enable': true, 'isSandbox': true, 'regionIds': ['abj']}});
      expect(offered(HostedGateways.pispi, 'abj'), isTrue);
      expect(offered(HostedGateways.pispi, 'dkr'), isFalse);
    });

    test('every gateway is switched on, each shows only in its own country', () async {
      await setUpDb(allOn());
      expect(offered(HostedGateways.myCoolPay, 'cm'), isTrue);
      expect(offered(HostedGateways.myCoolPay, 'dla'), isTrue, reason: 'every region of Cameroon, whatever the case of its code');
      expect(offered(HostedGateways.sebpayCm, 'cm'), isTrue);
      expect(offered(HostedGateways.myPvit, 'ga'), isTrue, reason: 'matched on countryCode, never on the free-text code');
      expect(offered(HostedGateways.sebpayGn, 'gn'), isTrue);
      expect(offered(HostedGateways.myCoolPay, 'ga'), isFalse, reason: 'Cameroon only');
      expect(offered(HostedGateways.myPvit, 'cm'), isFalse, reason: 'Gabon only, though both use XAF');
      expect(offered(HostedGateways.sebpayGn, 'cm'), isFalse);
      expect(offered(HostedGateways.sebpayCm, 'gn'), isFalse);
      expect(offered(HostedGateways.myCoolPay, 'in'), isFalse);
    });

    test('a driver whose region is unknown sees none of them (the other gateways are untouched)', () async {
      await setUpDb(allOn());
      for (final g in HostedGateways.all) {
        expect(offered(g.method, null), isFalse, reason: g.method);
        expect(offered(g.method, ''), isFalse, reason: g.method);
        expect(offered(g.method, 'no-such-region'), isFalse, reason: g.method);
        expect(offered(g.method, 'nocountry'), isFalse, reason: 'a region without a countryCode');
      }
      await Preferences.setString(Preferences.xenditSettings, jsonEncode({'enable': true}));
      expect(RegionService.gatewaySettings(Preferences.xenditSettings, null)['enable'], isTrue, reason: 'no region rule for the other gateways');
    });

    test('regionIds name exactly the regions a gateway shows in, whatever their country', () async {
      await setUpDb({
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
      await setUpDb({
        'mypvit_settings': {'enable': true, 'countryCode': 'cm'},
      });
      expect(offered(HostedGateways.myPvit, 'cm'), isTrue);
      expect(offered(HostedGateways.myPvit, 'ga'), isFalse);
    });

    test('switched off, never set up, or removed by the admin: not offered', () async {
      await setUpDb({
        'sebpay_cm_settings': {'enable': false},
        'sebpay_gn_settings': {'enable': true},
      });
      expect(offered(HostedGateways.sebpayCm, 'cm'), isFalse);
      expect(offered(HostedGateways.myCoolPay, 'cm'), isFalse, reason: 'no settings document');
      expect(Preferences.getString(Preferences.myCoolPaySettings), '');
      expect(offered(HostedGateways.sebpayGn, 'gn'), isTrue);
      await db.collection('settings').doc('sebpay_gn_settings').delete();
      await FireStoreUtils.getPaymentSettingsData();
      expect(Preferences.getString(Preferences.sebpayGnSettings), '', reason: 'nothing stale kept');
      expect(offered(HostedGateways.sebpayGn, 'gn'), isFalse);
    });

    test('the settings keep the keys like the other gateways, and nothing the cache cannot hold', () async {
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
      await setUpDb({
        'mycoolpay_settings': {'enable': true, 'publicKey': 'pk-1', 'privateKey': 'sk-1', 'regionIds': ['cm']},
      });
      final stored = jsonDecode(Preferences.getString(Preferences.myCoolPaySettings)) as Map;
      expect(stored['publicKey'], 'pk-1');
      expect(stored.containsKey('privateKey'), isFalse, reason: 'the server\'s secret is not cached');
      expect(stored.containsKey('regionIds'), isFalse);
      expect(HostedGatewaySettings.fromJson(RegionService.gatewaySettings(Preferences.myCoolPaySettings, 'cm')).text('publicKey'), 'pk-1');
      expect(offered(HostedGateways.myCoolPay, 'cm'), isTrue, reason: 'the regionIds still narrow it (RegionService)');
      expect(offered(HostedGateways.myCoolPay, 'dla'), isFalse);
    });
  });

  group('the gateway list and the currencies', () {
    test('each is a payment method of the top-up, stored under its own settings', () {
      for (final g in HostedGateways.all) {
        expect(PaymentGateway.values.byName(g.method).name, g.method);
        expect(RegExp(r'^[a-z0-9_]{2,40}$').hasMatch(g.financeKey), isTrue, reason: 'payment_receipts rule');
      }
      expect(HostedGateways.all.map((g) => g.prefsKey), [Preferences.myCoolPaySettings, Preferences.myPvitSettings, Preferences.sebpayCmSettings, Preferences.sebpayGnSettings, Preferences.pispiSettings]);
      expect(HostedGateways.all.map((g) => g.settingsDoc), ['mycoolpay_settings', 'mypvit_settings', 'sebpay_cm_settings', 'sebpay_gn_settings', 'pispi_settings']);
      expect(HostedGateways.isHosted('xendit'), isFalse);
    });

    test('XAF in Cameroon and Gabon, GNF in Guinea; whole amounts only', () {
      expect(HostedGatewayCharge.canCharge(HostedGateways.myCoolPay, 'XAF'), isTrue);
      expect(HostedGatewayCharge.canCharge(HostedGateways.myCoolPay, 'xaf '), isTrue);
      expect(HostedGatewayCharge.canCharge(HostedGateways.myCoolPay, 'GNF'), isFalse);
      expect(HostedGatewayCharge.canCharge(HostedGateways.sebpayGn, 'GNF'), isTrue);
      expect(HostedGatewayCharge.canCharge(HostedGateways.sebpayGn, 'XAF'), isFalse);
      expect(HostedGatewayCharge.canCharge('stripe', 'XAF'), isFalse);
      expect(HostedGatewayCharge.of(HostedGateways.myPvit, '1500.4', 'XAF')?.amountNum, 1500);
      expect(HostedGatewayCharge.of(HostedGateways.sebpayGn, '75000', 'GNF')?.currency, 'GNF');
      expect(HostedGatewayCharge.of(HostedGateways.myPvit, '1500', 'USD'), isNull);
      expect(HostedGatewayCharge.of(HostedGateways.myPvit, '0', 'XAF'), isNull);
      expect(HostedGatewayCharge.of(HostedGateways.myPvit, '0.3', 'XAF'), isNull);
      expect(HostedGatewayCharge.of(HostedGateways.myPvit, 'abc', 'XAF'), isNull);
      expect(HostedGatewayCharge.of(HostedGateways.myPvit, '1500', null), isNull);
    });

    test('the driver reads the brand, the top-up keeps the method name', () {
      expect(PaymentMethodLabel.of('myPvit'), 'MyPVIT');
      expect(PaymentMethodLabel.of('sebpayGn'), 'Sebpay');
      expect(PaymentMethodLabel.of('myCoolPay'), 'MyCoolPay');
      expect(PaymentMethodLabel.of('stripe'), 'stripe', reason: 'the others as the list always showed them');
      expect(PaymentMethodLabel.of('payFast'), 'payFast');
    });
  });

  group('a payment', () {
    late _Backend backend;

    Future<void> app(WidgetTester tester) async {
      await tester.pumpWidget(GetMaterialApp(translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), builder: EasyLoading.init(), home: const Scaffold(body: Text('top-up'))));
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
      expect(find.text('top-up'), findsNothing, reason: 'still on the gateway page');
      expect(find.text('Pay with MyCoolPay'), findsOneWidget);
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
      expect(backend.asked.last.abandon, isTrue);
    });

    testWidgets('the back button asks first; "Cancel" leaves through the server', (tester) async {
      await app(tester);
      final Future<HostedPaymentState?> result = Get.to<HostedPaymentState>(() => screen())!;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();
      expect(find.text('Cancel payment?'), findsOneWidget);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.byType(HostedGatewayScreen), findsOneWidget, reason: '"Continue" stays on the page');
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(await result, HostedPaymentState.cancelled);
      expect(backend.asked.last.abandon, isTrue);
    });

    testWidgets('paid while "Cancel payment?" is open: the question and the page both close, paid', (tester) async {
      await app(tester);
      final Future<HostedPaymentState?> result = Get.to<HostedPaymentState>(() => screen())!;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();
      expect(find.text('Cancel payment?'), findsOneWidget);
      backend.answers = [HostedPaymentState.paid];
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Cancel payment?'), findsNothing);
      expect(find.byType(HostedGatewayScreen), findsNothing);
      expect(find.text('top-up'), findsOneWidget);
      expect(await result, HostedPaymentState.paid);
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

    testWidgets('the backend is asked for the charge, the region and the top-up; the request carries no key; a refusal is explained', (tester) async {
      await app(tester);
      backend.refuse = const HostedPaymentException('gateway_not_in_region');
      final Future<HostedCheckoutOutcome> pending = HostedGatewayCheckout.pay(
        method: HostedGateways.myCoolPay,
        charge: HostedGatewayCharge.of(HostedGateways.myCoolPay, '5000', 'XAF')!,
        regionId: 'cm',
        purpose: 'driver_wallet_topup',
        name: ' Jean Driver ',
        phone: '+237699000000',
        email: '',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 300));
      final HostedCheckoutOutcome outcome = await pending;
      expect(outcome.paid, isFalse);
      expect(find.byType(HostedGatewayScreen), findsNothing);
      final Map<String, dynamic> request = backend.started.single;
      expect(request['gateway'], 'myCoolPay');
      expect(request['amount'], 5000);
      expect(request['currency'], 'XAF');
      expect(request['regionId'], 'cm');
      expect(request['purpose'], {'kind': 'driver_wallet_topup'});
      expect(request['customer'], {'name': 'Jean Driver', 'phone': '+237699000000'});
      expect(request.containsKey('reason'), isFalse);
      expect(jsonEncode(request).toLowerCase().contains('key'), isFalse);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('MyCoolPay is not available in your country. Choose another payment method.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    test('every outcome but paid tells the driver what happened', () {
      Get.addTranslations({'en_US': enUS});
      Get.locale = const Locale('en', 'US');
      expect(HostedGatewayCheckout.outcomeMessage(HostedPaymentState.paid, 'r'), isNull);
      for (final s in HostedPaymentState.values.where((s) => s != HostedPaymentState.paid)) {
        expect(HostedGatewayCheckout.outcomeMessage(s, 'REF1'), isNotEmpty, reason: s.name);
      }
      expect(HostedGatewayCheckout.outcomeMessage(HostedPaymentState.pending, 'REF1'), contains('REF1'));
      expect(HostedGatewayCheckout.outcomeMessage(HostedPaymentState.mismatch, 'REF1'), contains('REF1'));
      final gateway = HostedGateways.of(HostedGateways.sebpayGn)!;
      for (final reason in const ['gateway_off', 'gateway_not_configured', 'gateway_not_in_region', 'region_unknown', 'bad_currency', 'bad_amount', 'sign_in', 'gateway_refused', 'gateway_unreachable']) {
        final String message = HostedGatewayCheckout.refusalMessage(reason, gateway);
        expect(message, isNotEmpty, reason: reason);
        expect(message, isNot(contains('@')), reason: reason);
      }
    });
  });

  group('the wallet top-up (WalletController.hostedGatewayPayment)', () {
    late _Backend backend;
    late _Wallet wallet;
    CurrencyModel? currencyBefore;
    String? regionBefore;
    CurrencyModel? globalBefore;

    Future<void> app(WidgetTester tester) async {
      await tester.pumpWidget(GetMaterialApp(translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), builder: EasyLoading.init(), home: const Scaffold(body: Text('top-up'))));
    }

    setUp(() async {
      currencyBefore = Constant.currencyModel;
      regionBefore = RegionService.driverRegionId;
      globalBefore = RegionService.globalCurrency;
      // A driver of a Cameroon region, whose currency is XAF: the region's
      // currency becomes Constant.currencyModel the way the app sets it.
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      await db.collection('currencies').doc('xaf').set({'id': 'xaf', 'code': 'XAF', 'symbol': 'FCFA', 'name': 'CFA franc', 'decimalDigits': 0, 'enable': true, 'symbolAtRight': true});
      await db.collection('currencies').doc('usd').set({'id': 'usd', 'code': 'USD', 'symbol': r'$', 'name': 'US Dollar', 'decimalDigits': 2, 'enable': true});
      await db.collection('regions').doc('cm').set({'id': 'cm', 'name': 'Cameroun', 'countryCode': 'CM', 'currencyId': 'xaf'});
      await RegionService.ensureLoaded(force: true);
      RegionService.onGlobalCurrency(CurrencyModel(id: 'usd', code: 'USD', symbol: r'$', decimalDigits: 2, enable: true));
      await RegionService.applyDriver(UserModel(id: 'driver1', regionId: 'cm'));

      backend = _Backend();
      HostedGatewayService.backend = backend;
      HostedGatewayCheckout.showWebView = false;
      // Built directly, so onInit (Firestore reads) never runs.
      wallet = _Wallet()
        ..selectedPaymentMethod.value = HostedGateways.myCoolPay
        ..userModel.value = UserModel(id: 'driver1', firstName: 'Jean', lastName: 'Driver', countryCode: '+237', phoneNumber: '699000000', regionId: 'cm');
      wallet.topUpAmountController.value.text = '5000';
    });

    tearDown(() {
      HostedGatewayCheckout.showWebView = true;
      HostedGatewayService.backend = DirectHostedPaymentBackend();
      Constant.currencyModel = currencyBefore;
      RegionService.driverRegionId = regionBefore;
      RegionService.globalCurrency = globalBefore;
    });

    /// Starts the top-up and waits for the gateway page to be up.
    Future<({Future<void> done, bool Function() finished})> open(WidgetTester tester) async {
      bool finished = false;
      final Future<void> done = wallet.hostedGatewayPayment(amount: '5000').whenComplete(() => finished = true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(HostedGatewayScreen), findsOneWidget, reason: 'the gateway page is open');
      expect(wallet.topUps, 0, reason: 'nothing is credited before the server has spoken');
      return (done: done, finished: () => finished);
    }

    /// Lets the page close and the toasts (on the test clock) run out.
    Future<void> settle(WidgetTester tester, ({Future<void> done, bool Function() finished}) run) async {
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.byType(HostedGatewayScreen), findsNothing, reason: 'the gateway page closed');
      expect(run.finished(), isTrue, reason: 'the top-up ran to its end');
      await run.done;
    }

    test('seeded as a Cameroon driver paying in XAF', () {
      expect(Constant.currencyModel?.code, 'XAF');
      expect(RegionService.driverRegionId, 'cm');
    });

    testWidgets('the server says paid: the wallet is credited exactly once', (tester) async {
      await app(tester);
      backend.answers = [HostedPaymentState.pending, HostedPaymentState.paid];
      final run = await open(tester);
      await tester.pump(const Duration(seconds: 5));
      expect(wallet.topUps, 0, reason: 'still pending after the first poll');
      await tester.pump(const Duration(seconds: 4));
      await settle(tester, run);
      expect(wallet.topUps, 1);
      final Map<String, dynamic> request = backend.started.single;
      expect(request['gateway'], 'myCoolPay');
      expect(request['amount'], 5000);
      expect(request['currency'], 'XAF', reason: 'the driver region currency');
      expect(request['regionId'], 'cm');
      expect(request['purpose'], {'kind': 'driver_wallet_topup'});
      expect(request['customer'], {'name': 'Jean Driver', 'phone': '+237699000000'});
      await tester.pump(const Duration(seconds: 12));
      await tester.pumpAndSettle();
      expect(wallet.topUps, 1, reason: 'no second credit from a later tick');
    });

    for (final s in const [HostedPaymentState.failed, HostedPaymentState.cancelled, HostedPaymentState.mismatch, HostedPaymentState.expired]) {
      testWidgets('the server says ${s.name}: the wallet is never credited', (tester) async {
        await app(tester);
        backend.answers = [s];
        final run = await open(tester);
        await tester.pump(const Duration(seconds: 5));
        await settle(tester, run);
        expect(backend.asked, isNotEmpty);
        expect(wallet.topUps, 0);
      });
    }

    testWidgets('the driver leaves the page (cancelled): the wallet is never credited', (tester) async {
      await app(tester);
      final run = await open(tester);
      await tester.state<HostedGatewayScreenState>(find.byType(HostedGatewayScreen)).leave();
      await settle(tester, run);
      expect(backend.asked.last.abandon, isTrue);
      expect(wallet.topUps, 0);
    });

    testWidgets('no word from the server after coming back (pending): the wallet is never credited', (tester) async {
      await app(tester);
      final run = await open(tester);
      tester.state<HostedGatewayScreenState>(find.byType(HostedGatewayScreen)).cameBack();
      // The page waits 90 s (confirmFor) for the server's word, asking every 2 s.
      for (int i = 0; i < 47; i++) {
        await tester.pump(const Duration(seconds: 2));
      }
      await settle(tester, run);
      expect(backend.asked.length, greaterThan(1));
      expect(wallet.topUps, 0);
    });

    testWidgets('payStart refuses: no page, the wallet is never credited', (tester) async {
      await app(tester);
      backend.refuse = const HostedPaymentException('gateway_not_in_region');
      bool finished = false;
      final Future<void> done = wallet.hostedGatewayPayment(amount: '5000').whenComplete(() => finished = true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(HostedGatewayScreen), findsNothing);
      await settle(tester, (done: done, finished: () => finished));
      expect(backend.started, hasLength(1));
      expect(backend.asked, isEmpty);
      expect(wallet.topUps, 0);
    });
  });

  tearDown(() {
    Get.reset();
  });
}

/// The wallet controller with its success step counted instead of run.
class _Wallet extends WalletController {
  int topUps = 0;

  @override
  Future<void> walletTopUp() async => topUps++;
}
