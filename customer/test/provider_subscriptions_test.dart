// Client point 114 (APP-SPEC-114-PROVIDER-SUBSCRIPTIONS): a provider's
// subscription plans on the provider's page, bought on the website the F14
// way (question 2: the app writes a checkout request and opens the website's
// page for it), and the customer's provider subscriptions.
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/provider_subscription_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/finance/finance_topup_screen.dart';
import 'package:customer/screen_ui/on_demand_service/my_provider_subscriptions_screen.dart';
import 'package:customer/screen_ui/on_demand_service/provider_plans_section.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/provider_subscription_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_topup_rules.dart';
import 'package:customer/utils/provider_subscription_rules.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// A plan as the provider panel writes it (spec 3.1).
Map<String, dynamic> planDoc(
  String id, {
  String provider = 'p1',
  Object price = '20000',
  Object expiryDay = '30',
  Object enabled = true,
  List<String> points = const ['2 visits a month', 'Products included'],
  String region = 'yde',
}) =>
    {
      'id': id,
      'providerId': provider,
      'regionId': region,
      'sectionId': 'ondemand',
      'title': 'Home cleaning $id',
      'description': 'Kitchen and living room',
      'photo': '',
      'price': price,
      'expiryDay': expiryDay,
      'plan_points': points,
      'isEnable': enabled,
      'createdAt': Timestamp.fromDate(DateTime(2026, 11, 19)),
    };

/// Yaounde, priced in XAF (FCFA, no decimals).
Future<void> seedRegion(FakeFirebaseFirestore db) async {
  await db.collection('currencies').doc('xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'decimal_degits': 0, 'symbolAtRight': true, 'isActive': true});
  await db.collection('regions').doc('yde').set({'id': 'yde', 'name': 'Yaounde', 'currencyId': 'xaf', 'publish': true});
  await RegionService.ensureLoaded(force: true);
}

void main() {
  setUp(TransactionGuard.reset);

  group('a plan, as the provider panel writes it (spec 3.1)', () {
    test('every field; the price a string; monthly or annual from expiryDay', () {
      final p = ProviderSubscriptionPlan.fromJson(planDoc('monthly'), id: 'monthly');
      expect((p.id, p.providerId, p.regionId, p.sectionId), ('monthly', 'p1', 'yde', 'ondemand'));
      expect((p.title, p.description, p.photo), ('Home cleaning monthly', 'Kitchen and living room', ''));
      expect((p.price, p.priceValue), ('20000', 20000));
      expect((p.days, p.isMonthly, p.isAnnual, p.periodKey), (30, true, false, 'Monthly'));
      expect(p.planPoints, ['2 visits a month', 'Products included']);
      expect(p.isEnable, isTrue);
      final a = ProviderSubscriptionPlan.fromJson(planDoc('annual', price: '200000', expiryDay: '365'));
      expect((a.id, a.periodKey, a.isAnnual, a.priceValue), ('annual', 'Annual', true, 200000), reason: 'no document id: the id field');
    });

    test('read tolerantly: numbers, spaces and separators, points as text, "true", missing fields', () {
      final p = ProviderSubscriptionPlan.fromJson({'price': 15000, 'expiryDay': 365, 'isEnable': 'true', 'plan_points': ' Weekly visit \n\n Products included ', 'title': '  Garden  '}, id: 'doc1');
      expect(p.id, 'doc1');
      expect((p.priceValue, p.periodKey, p.isEnable, p.title), (15000, 'Annual', true, 'Garden'));
      expect(p.planPoints, ['Weekly visit', 'Products included']);
      expect((p.providerId, p.regionId, p.sectionId, p.photo, p.description), ('', '', '', '', ''));
      double price(Object? v) => ProviderSubscriptionPlan.fromJson({'price': v}).priceValue;
      expect([price('20 000'), price('20 000'), price('20,000'), price('1500.50'), price(' 300 ')], [20000, 20000, 20000, 1500.5, 300]);
      expect([price('abc'), price(''), price(null)], [0, 0, 0], reason: 'unreadable: 0, never a crash');
      expect(ProviderSubscriptionPlan.fromJson({'plan_points': ['a', '', null, ' b ']}).planPoints, ['a', 'b']);
      expect(ProviderSubscriptionPlan.fromJson({'planPoints': ['older spelling']}).planPoints, ['older spelling']);
      expect(ProviderSubscriptionPlan.fromJson(const {}).planPoints, isEmpty);
      expect([for (final v in [true, 'true', 1]) ProviderSubscriptionPlan.fromJson({'isEnable': v}).isEnable], [true, true, true]);
      expect([for (final v in [false, 'false', 0, 'yes', null]) ProviderSubscriptionPlan.fromJson({'isEnable': v}).isEnable], [false, false, false, false, false]);
    });

    test('only "30" is monthly and "365" annual; another length is shown in days', () {
      String? key(Object? days) => ProviderSubscriptionPlan.fromJson({'expiryDay': days}).periodKey;
      expect([key('30'), key(' 365 '), key(30), key('30.0'), key(365)], ['Monthly', 'Annual', 'Monthly', 'Monthly', 'Annual']);
      expect([key('90'), key(''), key(null), key('-1'), key('x')], [null, null, null, null, null]);
      expect(ProviderSubscriptionPlan.fromJson({'expiryDay': '90'}).days, 90);
    });

    test('the provider page lists them cheapest first, then by title', () {
      final plans = [
        ProviderSubscriptionPlan.fromJson(planDoc('b', price: '20000')),
        ProviderSubscriptionPlan.fromJson(planDoc('c', price: '200000')),
        ProviderSubscriptionPlan.fromJson(planDoc('a', price: '20000')),
        ProviderSubscriptionPlan.fromJson(planDoc('d', price: '5000')),
      ]..sort(ProviderSubscriptionPlan.cheapestFirst);
      expect([for (final p in plans) p.id], ['d', 'a', 'b', 'c']);
    });
  });

  group('the provider page reads the enabled plans only (spec 4.2.1)', () {
    late FakeFirebaseFirestore db;

    setUp(() async {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      await seedRegion(db);
    });

    test('providerId == X and isEnable == true, cheapest first', () async {
      final plans = db.collection('provider_subscription_plans');
      await plans.doc('annual').set(planDoc('annual', price: '200000', expiryDay: '365'));
      await plans.doc('monthly').set(planDoc('monthly'));
      await plans.doc('off').set(planDoc('off', enabled: false));
      await plans.doc('other').set(planDoc('other', provider: 'p2'));
      expect([for (final p in await ProviderSubscriptionService.plansOf('p1')) p.id], ['monthly', 'annual']);
      expect([for (final p in await ProviderSubscriptionService.plansOf('p2')) p.id], ['other']);
      expect(await ProviderSubscriptionService.plansOf('nobody'), isEmpty);
      expect(await ProviderSubscriptionService.plansOf(''), isEmpty);
    });
  });

  group('the checkout request (spec 3.5; question 2 answered yes)', () {
    final plan = ProviderSubscriptionPlan.fromJson(planDoc('monthly'), id: 'monthly');
    const requestKeys = {'id', 'planId', 'providerId', 'customerId', 'method', 'regionId', 'sectionId', 'source', 'status', 'createdAt'};

    test('exactly the request: the plan, the provider, the customer and the method; status created, source app, server time; never an amount', () {
      final r = ProviderSubscriptionCheckouts.request(id: 'psc_Ab12Cd34', plan: plan, customerId: 'amina', method: 'mycoolpay');
      expect(r.keys.toSet(), requestKeys);
      expect((r['id'], r['planId'], r['providerId'], r['customerId'], r['method'], r['regionId'], r['sectionId']), ('psc_Ab12Cd34', 'monthly', 'p1', 'amina', 'mycoolpay', 'yde', 'ondemand'));
      expect((r['source'], r['status']), ('app', 'created'));
      expect(r['createdAt'], FieldValue.serverTimestamp());
      for (final String serverOnly in ['amount', 'price', 'currency', 'days', 'adminCommission', 'adminCommissionType', 'adminCommissionRate', 'providerEarning', 'plan', 'subscriptionId', 'paymentId']) {
        expect(r.containsKey(serverOnly), isFalse, reason: '$serverOnly: the website\'s server works it out');
      }
    });

    test('the methods a request may name, as the website names them', () {
      expect(ProviderSubscriptionCheckouts.methods, ['wallet', 'mycoolpay', 'mypvit', 'sebpay_cm', 'sebpay_gn', 'pispi']);
      for (final m in ['stripe', 'paypal', 'cod', 'Wallet', 'myCoolPay', '', null]) {
        expect(ProviderSubscriptionCheckouts.isMethod(m), isFalse, reason: '$m');
      }
      expect(ProviderSubscriptionCheckouts.newId('Ab12'), 'psc_Ab12');
    });

    test('created in Firestore with a psc_ id, as the request alone: nothing else is written', () async {
      final db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      ProviderSubscriptionService.uidSource = () => 'amina';
      final String id = await ProviderSubscriptionService.createCheckout(plan: plan, method: 'wallet');
      await pumpEventQueue();
      expect(id, startsWith('psc_'));
      expect(id.length, 'psc_'.length + 20, reason: 'a Firestore auto id');
      final Map<String, dynamic> stored = (await db.collection('provider_subscription_checkouts').doc(id).get()).data()!;
      expect(stored.keys.toSet(), requestKeys);
      expect((stored['id'], stored['customerId'], stored['method'], stored['status'], stored['source']), (id, 'amina', 'wallet', 'created', 'app'));
      expect(stored['createdAt'], isA<Timestamp>(), reason: 'the server time');
      for (final String collection in ['provider_subscriptions', 'provider_subscription_payments', 'wallet', 'users']) {
        expect((await db.collection(collection).get()).docs, isEmpty, reason: '$collection: only the website\'s server writes it');
      }
    });

    test('never another method, nor without a signed-in customer', () async {
      FireStoreUtils.fireStore = FakeFirebaseFirestore();
      ProviderSubscriptionService.uidSource = () => 'amina';
      await expectLater(ProviderSubscriptionService.createCheckout(plan: plan, method: 'stripe'), throwsArgumentError);
      ProviderSubscriptionService.uidSource = () => '';
      await expectLater(ProviderSubscriptionService.createCheckout(plan: plan, method: 'wallet'), throwsStateError);
    });
  });

  group('how the customer pays (spec section 2): the wallet, and each #92 gateway on for the plan\'s region and taking its currency', () {
    test('a gateway: switched on, regionIds empty or naming the region, and the plan\'s currency one it takes (F14\'s website rule)', () {
      bool on(String method, Map<String, dynamic>? settings, {String? region = 'yde', String? currency = 'XAF'}) =>
          ProviderSubscriptionCheckouts.gatewayOffered(method, settings, regionId: region, currency: currency);
      expect(on('mycoolpay', {'isEnabled': true}), isTrue, reason: 'empty regionIds: every region, as the website reads it');
      expect(on('mycoolpay', {'isEnabled': true, 'regionIds': ['yde', 'dla']}), isTrue);
      expect(on('mycoolpay', {'isEnabled': true, 'regionIds': ['dla']}), isFalse, reason: 'another region');
      expect(on('mycoolpay', {'isEnabled': false, 'enable': false}), isFalse);
      expect(on('mycoolpay', null), isFalse, reason: 'no settings document');
      expect(on('mycoolpay', {'isEnabled': true}, currency: 'XOF'), isFalse, reason: 'MyCoolPay takes XAF');
      expect(on('mycoolpay', {'isEnabled': true}, currency: ' xaf '), isTrue, reason: 'the code in any case');
      expect(on('mycoolpay', {'isEnabled': true}, region: null), isFalse, reason: 'a plan without a region');
      expect(on('mycoolpay', {'isEnabled': true}, currency: null), isFalse, reason: 'a region without a currency');
      expect(on('mypvit', {'enable': true}), isTrue);
      expect(on('sebpay_gn', {'enable': true}), isFalse, reason: 'Sebpay Guinee takes GNF');
      expect(on('sebpay_gn', {'enable': true}, currency: 'GNF'), isTrue);
      expect(on('pispi', {'isEnabled': true, 'isSandbox': false}, currency: 'XOF'), isTrue, reason: 'the website runs PI-SPI live: the app\'s sandbox-only rule is for its own calls');
      expect(on('wallet', {'isEnabled': true}), isFalse, reason: 'not a gateway');
      expect(on('stripe', {'isEnabled': true}), isFalse, reason: 'not one the website runs');
    });

    test('the wallet whenever signed in, then the offered gateways in order; a guest none', () {
      expect(ProviderSubscriptionCheckouts.available(signedIn: true, gateways: {'pispi', 'mycoolpay'}), ['wallet', 'mycoolpay', 'pispi']);
      expect(ProviderSubscriptionCheckouts.available(signedIn: true, gateways: {}), ['wallet'], reason: 'the wallet always');
      expect(ProviderSubscriptionCheckouts.available(signedIn: true, gateways: {'stripe'}), ['wallet']);
      expect(ProviderSubscriptionCheckouts.available(signedIn: false, gateways: {'mycoolpay'}), isEmpty, reason: 'a guest signs in first');
    });

    test('the wallet pays only what its balance covers (the server refuses a short one)', () {
      expect(ProviderSubscriptionCheckouts.walletCovers(25000, 20000), isTrue);
      expect(ProviderSubscriptionCheckouts.walletCovers(20000, 20000), isTrue);
      expect(ProviderSubscriptionCheckouts.walletCovers(19999.5, 20000), isFalse);
      expect(ProviderSubscriptionCheckouts.walletCovers(null, 20000), isFalse);
      expect((ProviderSubscriptionCheckouts.label('wallet'), ProviderSubscriptionCheckouts.label('sebpay_cm'), ProviderSubscriptionCheckouts.label('pispi')), ('Wallet', 'Sebpay', 'PI-SPI'));
    });

    test('read from each gateway\'s settings, for a plan of Yaounde in XAF', () async {
      final db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      await seedRegion(db);
      final settings = db.collection('settings');
      await settings.doc('mycoolpay_settings').set({'isEnabled': true, 'regionIds': ['yde']});
      await settings.doc('mypvit_settings').set({'isEnabled': true, 'regionIds': ['lbv']});
      await settings.doc('sebpay_cm_settings').set({'enable': true, 'regionIds': []});
      await settings.doc('sebpay_gn_settings').set({'enable': true});
      await settings.doc('pispi_settings').set({'isEnabled': true});
      final plan = ProviderSubscriptionPlan.fromJson(planDoc('monthly'), id: 'monthly');
      expect(await ProviderSubscriptionService.websiteGateways(plan), {'mycoolpay', 'sebpay_cm'});
      final nowhere = ProviderSubscriptionPlan.fromJson(planDoc('x', region: 'unknown'));
      expect(await ProviderSubscriptionService.websiteGateways(nowhere), isEmpty, reason: 'no known region: no currency, no gateway');
    });
  });

  group('the website\'s page (question 2) and its errors, as F14 handles them', () {
    const id = 'psc_Ab12Cd34Ef56Gh78Ij90';
    final page = ProviderSubscriptionCheckouts.page(id);

    test('the page of the request', () {
      expect(page.toString(), 'https://spideli.com/provider-subscription/app/psc_Ab12Cd34Ef56Gh78Ij90');
    });

    test('Retry only when this page is not found or failing; F14 keeps its own page', () {
      bool e(int status, {Uri? uri, Uri? started, bool shown = false}) => FinanceTopups.pageError(status: status, uri: uri, started: started, shown: shown, id: id, pageUri: page);
      expect(e(404, uri: page), isTrue, reason: 'Android: not built yet, or the request unknown');
      expect(e(404, started: page), isTrue, reason: 'iOS names no page: the one started stands in');
      expect(e(500, uri: page), isTrue);
      expect(e(503, started: page), isTrue);
      expect(e(404, uri: Uri.parse('https://www.spideli.com/provider-subscription/app/$id/')), isTrue);
      for (final refusal in [400, 403, 410, 422]) {
        expect(e(refusal, uri: page), isFalse, reason: '$refusal: the website\'s own answer, which the customer reads');
      }
      expect(e(404, uri: page, shown: true), isFalse, reason: 'once shown, the page\'s forms answer for themselves');
      expect(e(404, uri: FinanceTopups.page(id)), isFalse, reason: 'a top-up\'s page is not this one');
      expect(e(404, uri: Uri.parse('https://spideli.com/provider-subscription/monthly')), isFalse, reason: 'the signed-in website page');
      expect(e(404, uri: Uri.parse('https://pay.mycoolpay.example/checkout/$id')), isFalse, reason: 'the gateway\'s page shows its own answer');
      // F14 unchanged: without pageUri, the top-up's own page.
      expect(FinanceTopups.pageError(status: 404, uri: FinanceTopups.page(id), shown: false, id: id), isTrue);
      expect(FinanceTopups.pageError(status: 404, uri: page, shown: false, id: id), isFalse);
    });

    test('what each status tells the customer, and where they go next (spec 3.5)', () {
      expect((ProviderSubscriptionCheckouts.title(TopupStatus.completed), ProviderSubscriptionCheckouts.message(TopupStatus.completed)),
          ('Subscribed successfully', 'Your subscription is active. You will find it in My provider subscriptions.'));
      expect(ProviderSubscriptionCheckouts.next(TopupStatus.completed), CheckoutNext.showMine);
      expect((ProviderSubscriptionCheckouts.title(TopupStatus.paidNotCredited), ProviderSubscriptionCheckouts.message(TopupStatus.paidNotCredited)),
          ('Payment received', 'We received your payment; our team is recording your subscription.'));
      expect(ProviderSubscriptionCheckouts.next(TopupStatus.paidNotCredited), CheckoutNext.close, reason: 'paid: never "try again" here');
      expect((ProviderSubscriptionCheckouts.title(TopupStatus.failed), ProviderSubscriptionCheckouts.message(TopupStatus.failed)),
          ('Payment not completed', 'The payment did not go through. You were not charged.'));
      expect((ProviderSubscriptionCheckouts.title(TopupStatus.created), ProviderSubscriptionCheckouts.message(TopupStatus.created)), ('Payment not completed', 'The payment was not started.'));
      expect([ProviderSubscriptionCheckouts.next(TopupStatus.failed), ProviderSubscriptionCheckouts.next(TopupStatus.created)], [CheckoutNext.stay, CheckoutNext.stay]);
      const reassure = 'If you paid, your subscription starts once the payment is confirmed.';
      expect((ProviderSubscriptionCheckouts.title(TopupStatus.paying), ProviderSubscriptionCheckouts.message(TopupStatus.paying)), ('Payment in progress', reassure));
      expect((ProviderSubscriptionCheckouts.title(null), ProviderSubscriptionCheckouts.message(null)), ('Payment not confirmed', reassure));
      expect([ProviderSubscriptionCheckouts.next(TopupStatus.paying), ProviderSubscriptionCheckouts.next(null)], [CheckoutNext.close, CheckoutNext.close], reason: 'it may still complete');
      expect([for (final s in TopupStatus.values) s.key], ['created', 'paying', 'completed', 'failed', 'paid_not_credited'], reason: 'the statuses of spec 3.5');
    });
  });

  group('F14\'s in-app browser on the request\'s page', () {
    const id = 'psc_Ab12Cd34Ef56Gh78Ij90';
    final page = ProviderSubscriptionCheckouts.page(id).toString();

    // The "Payment in progress" banner spins: never pumpAndSettle while it shows.
    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
    }

    Future<(Map<String, dynamic>?, bool)> run(WidgetTester tester, StreamController<Map<String, dynamic>?> status, Future<void> Function() during,
        {Future<Map<String, dynamic>?> Function()? readNow}) async {
      Map<String, dynamic>? result;
      bool closed = false;
      await tester.pumpWidget(GetMaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await Navigator.of(context).push<Map<String, dynamic>?>(MaterialPageRoute(
                  builder: (_) => FinanceTopupScreen(
                    topupId: id,
                    title: 'MyCoolPay',
                    page: ProviderSubscriptionCheckouts.page(id),
                    leaveMessage: ProviderSubscriptionCheckouts.leaveMessage,
                    showWebView: false,
                    status: status.stream,
                    readNow: readNow ?? () async => null,
                  ),
                ));
                closed = true;
              },
              child: const Text('subscribe'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('subscribe'));
      await settle(tester);
      await during();
      return (result, closed);
    }

    testWidgets('this page not found (not built yet) or failing: the panel and Retry, in Android\'s order and iOS\'s', (tester) async {
      final status = StreamController<Map<String, dynamic>?>();
      await run(tester, status, () async {
        final s = tester.state<FinanceTopupScreenState>(find.byType(FinanceTopupScreen));
        // Android, as seen on the phone: the HTTP error, then started, then finished.
        s.httpError(404, Uri.parse(page));
        s.pageStarted(page);
        s.pageFinished(page);
        await settle(tester);
        expect(find.text('Could not open the payment page.'), findsOneWidget);
        await tester.tap(find.text('Retry'));
        await tester.pump();
        // iOS: started, then the HTTP error naming no page, then finished.
        s.pageStarted(page);
        s.httpError(500, null);
        s.pageFinished(page);
        await settle(tester);
        expect(find.text('Retry'), findsOneWidget, reason: 'iOS: answered again, Retry is back');
        await tester.tap(find.text('Retry'));
        await tester.pump();
        s.pageStarted(page);
        s.pageFinished(page);
        await settle(tester);
        expect(find.text('Could not open the payment page.'), findsNothing, reason: 'the page loaded');
        status.add({'status': 'completed'});
        await settle(tester);
      });
      unawaited(status.close());
    });

    testWidgets('another page\'s 404, or the website\'s own refusal, is shown as it is', (tester) async {
      final status = StreamController<Map<String, dynamic>?>();
      await run(tester, status, () async {
        final s = tester.state<FinanceTopupScreenState>(find.byType(FinanceTopupScreen));
        s.pageStarted(page);
        s.httpError(404, FinanceTopups.page(id));
        s.httpError(410, Uri.parse(page));
        s.httpError(403, null);
        s.pageFinished(page);
        await settle(tester);
        expect(find.text('Could not open the payment page.'), findsNothing);
        status.add({'status': 'completed'});
        await settle(tester);
      });
      unawaited(status.close());
    });

    testWidgets('created, then paying (banner), then completed: closes with the request', (tester) async {
      final status = StreamController<Map<String, dynamic>?>();
      final (r, closed) = await run(tester, status, () async {
        status.add({'status': 'created'});
        await tester.pump();
        expect(find.text('Payment in progress'), findsNothing);
        status.add({'status': 'paying'});
        await tester.pump();
        expect(find.text('Payment in progress'), findsOneWidget);
        status.add({'status': 'completed', 'subscriptionId': 'ps_1'});
        await settle(tester);
      });
      expect((closed, r?['status'], r?['subscriptionId']), (true, 'completed', 'ps_1'));
      unawaited(status.close());
    });

    testWidgets('failed and paid_not_credited close too', (tester) async {
      for (final s in ['failed', 'paid_not_credited']) {
        final status = StreamController<Map<String, dynamic>?>();
        final (r, closed) = await run(tester, status, () async {
          status.add({'status': s, 'failureReason': 'refused'});
          await settle(tester);
        });
        expect((closed, r?['status'], r?['failureReason']), (true, s, 'refused'));
        unawaited(status.close());
      }
    });

    testWidgets('leaving asks first, in the subscription\'s words; the request\'s own last word comes back', (tester) async {
      final status = StreamController<Map<String, dynamic>?>();
      final (r, closed) = await run(tester, status, () async {
        status.add({'status': 'created'});
        await tester.pump();
        await tester.tap(find.byIcon(Icons.arrow_back));
        await settle(tester);
        expect(find.text('Leave the payment?'), findsOneWidget);
        expect(find.text(ProviderSubscriptionCheckouts.leaveMessage), findsOneWidget);
        expect(find.text('If you already paid, the money reaches your wallet once the payment is confirmed, even if you leave.'), findsNothing, reason: 'a subscription, not a top-up');
        await tester.tap(find.text('Leave'));
        await settle(tester);
      }, readNow: () async => {'status': 'paying'});
      expect((closed, r?['status']), (true, 'paying'), reason: 'the website had just started it: never "not started"');
      unawaited(status.close());
    });
  });

  group('the plans on a provider\'s page, and subscribing', () {
    late FakeFirebaseFirestore db;

    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> phone(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
    }

    Widget host(Widget home) => GetMaterialApp(theme: DsTheme.light(), home: home);

    Widget section(String providerId) => host(Scaffold(body: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16), child: ProviderPlansSection(providerId: providerId, providerName: 'Awa Ndiaye')))));

    setUp(() async {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      Constant.currencyModel = CurrencyModel(code: 'XAF', symbol: 'FCFA', decimal: 0, symbolatright: true);
      Constant.userModel = null;
      ProviderSubscriptionService.uidSource = () => 'amina';
      await seedRegion(db);
      final plans = db.collection('provider_subscription_plans');
      await plans.doc('monthly').set(planDoc('monthly'));
      await plans.doc('annual').set(planDoc('annual', price: '200000', expiryDay: '365', points: const ['24 visits a year']));
      await plans.doc('off').set(planDoc('off', enabled: false));
      await db.collection('settings').doc('mycoolpay_settings').set({'isEnabled': true});
      await db.collection('settings').doc('pispi_settings').set({'isEnabled': true});
    });

    tearDown(() => Constant.userModel = null);

    testWidgets('the enabled plans: title, price in the plan\'s currency, monthly or annual, what it includes, Subscribe', (tester) async {
      await phone(tester);
      await tester.pumpWidget(section('p1'));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Subscriptions'), findsOneWidget);
      expect(find.text('Home cleaning monthly'), findsOneWidget);
      expect(find.text('Home cleaning annual'), findsOneWidget);
      expect(find.text('Home cleaning off'), findsNothing, reason: 'switched off by the provider');
      expect(find.text('20000 FCFA'), findsOneWidget);
      expect(find.text('200000 FCFA'), findsOneWidget);
      expect(find.text('Monthly'), findsOneWidget);
      expect(find.text('Annual'), findsOneWidget);
      expect(find.text('2 visits a month'), findsOneWidget);
      expect(find.text('24 visits a year'), findsOneWidget);
      expect(find.text('Subscribe'), findsNWidgets(2));
    });

    testWidgets('a provider who sells none: nothing on the page', (tester) async {
      await phone(tester);
      await tester.pumpWidget(section('p9'));
      await settle(tester);
      expect(find.text('Subscriptions'), findsNothing);
      expect(find.text('Subscribe'), findsNothing);
    });

    testWidgets('a guest sees the plans and is asked to sign in to subscribe', (tester) async {
      await phone(tester);
      await tester.pumpWidget(section('p1'));
      await settle(tester);
      await tester.tap(find.text('Subscribe').first);
      await settle(tester);
      expect(find.text('Please log in to subscribe'), findsOneWidget);
      expect(find.text('Log In'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(find.text('Please log in to subscribe'), findsNothing);
      expect(find.byType(ProviderSubscribeScreen), findsNothing, reason: 'no checkout for a guest');
    });

    testWidgets('signed in: Subscribe opens the plan with the wallet and its balance, and the gateways the website takes there', (tester) async {
      await phone(tester);
      Constant.userModel = UserModel(id: 'amina', walletAmount: 25000);
      await db.collection('users').doc('amina').set({'id': 'amina', 'wallet_amount': 25000});
      await tester.pumpWidget(section('p1'));
      await settle(tester);
      await tester.tap(find.text('Subscribe').first);
      await settle(tester);
      expect(find.byType(ProviderSubscribeScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(find.text('Home cleaning monthly'), findsOneWidget);
      expect(find.text('20000 FCFA / Monthly'), findsOneWidget);
      expect(find.text('Kitchen and living room'), findsOneWidget);
      expect(find.text('Awa Ndiaye'), findsOneWidget);
      expect(find.text('Wallet'), findsOneWidget);
      expect(find.text('25000 FCFA'), findsOneWidget, reason: 'the main wallet\'s balance');
      expect(find.text('MyCoolPay'), findsOneWidget, reason: 'on in every region, and Yaounde is in XAF');
      expect(find.text('PI-SPI'), findsNothing, reason: 'PI-SPI takes XOF');
      expect(find.text('Insufficient wallet balance'), findsNothing);
      expect(find.byIcon(Icons.radio_button_checked), findsOneWidget, reason: 'the wallet, chosen first');
      expect(tester.widget<DsButton>(find.widgetWithText(DsButton, 'Pay Now')).onPressed, isNotNull);
    });

    testWidgets('a wallet short of the price stays listed, greyed out with the reason; a gateway is chosen instead', (tester) async {
      await phone(tester);
      Constant.userModel = UserModel(id: 'amina', walletAmount: 500);
      await db.collection('users').doc('amina').set({'id': 'amina', 'wallet_amount': 500});
      await tester.pumpWidget(host(ProviderSubscribeScreen(plan: ProviderSubscriptionPlan.fromJson(planDoc('monthly'), id: 'monthly'), providerName: 'Awa Ndiaye')));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('500 FCFA'), findsOneWidget);
      expect(find.text('Insufficient wallet balance'), findsOneWidget);
      expect(find.text('MyCoolPay'), findsOneWidget);
      expect(find.byIcon(Icons.radio_button_checked), findsOneWidget, reason: 'MyCoolPay, the first method that can pay');
      expect(tester.widget<DsButton>(find.widgetWithText(DsButton, 'Pay Now')).onPressed, isNotNull);
    });

    testWidgets('a short wallet and no gateway there: listed, but nothing can pay', (tester) async {
      await phone(tester);
      Constant.userModel = UserModel(id: 'amina', walletAmount: 500);
      await db.collection('users').doc('amina').set({'id': 'amina', 'wallet_amount': 500});
      await db.collection('settings').doc('mycoolpay_settings').set({'isEnabled': false});
      await tester.pumpWidget(host(ProviderSubscribeScreen(plan: ProviderSubscriptionPlan.fromJson(planDoc('monthly'), id: 'monthly'), providerName: 'Awa Ndiaye')));
      await settle(tester);
      expect(find.text('Wallet'), findsOneWidget, reason: 'the wallet always');
      expect(find.text('MyCoolPay'), findsNothing);
      expect(find.byIcon(Icons.radio_button_checked), findsNothing);
      expect(tester.widget<DsButton>(find.widgetWithText(DsButton, 'Pay Now')).onPressed, isNull);
    });
  });

  group('My provider subscriptions (spec 3.2 and 4.2.3)', () {
    final now = DateTime(2026, 11, 20, 12);
    ProviderSubscription sub(String status, DateTime? expiry) => ProviderSubscription.fromJson({'status': status, if (expiry != null) 'expiryDate': Timestamp.fromDate(expiry)});

    test('active until its expiry; a passed expiry reads Expired; cancelled stays cancelled', () {
      expect(sub('active', DateTime(2026, 12, 20)).statusAt(now), 'active');
      expect(sub('active', DateTime(2026, 11, 19)).statusAt(now), 'expired', reason: 'nothing on the server expires it');
      expect(sub('active', now).statusAt(now), 'expired', reason: 'it ends at its expiry time');
      expect(sub('cancelled', DateTime(2026, 12, 20)).statusAt(now), 'cancelled');
      expect(sub('cancelled', DateTime(2026, 11, 1)).statusAt(now), 'cancelled', reason: 'cancelled says more than expired');
      expect(sub('expired', DateTime(2026, 12, 20)).statusAt(now), 'expired', reason: 'as stored');
      expect(sub('', DateTime(2026, 12, 20)).statusAt(now), 'active');
      expect(sub('Active', null).statusAt(now), 'active', reason: 'no expiry date: running');
    });

    test('the plan as bought, the dates and ids, read tolerantly', () {
      final s = ProviderSubscription.fromJson({
        'id': 'ps_1',
        'planId': 'monthly',
        'providerId': 'p1',
        'customerId': 'amina',
        'plan': planDoc('monthly', price: 18000),
        'startDate': '2026-11-19T10:00:00',
        'expiryDate': Timestamp.fromDate(DateTime(2026, 12, 19, 10)),
        'createdAt': DateTime(2026, 11, 19, 10).millisecondsSinceEpoch,
        'status': 'active',
        'paymentId': 'psp_1',
        'regionId': 'yde',
        'sectionId': 'ondemand',
      }, id: 'ps_1');
      expect((s.id, s.planId, s.providerId, s.customerId, s.paymentId, s.priceRegionId), ('ps_1', 'monthly', 'p1', 'amina', 'psp_1', 'yde'));
      expect((s.plan?.title, s.plan?.priceValue, s.plan?.periodKey), ('Home cleaning monthly', 18000, 'Monthly'), reason: 'the snapshot, not today\'s plan');
      expect(s.startDate?.toDate(), DateTime(2026, 11, 19, 10));
      expect(s.createdAt?.toDate(), DateTime(2026, 11, 19, 10));
      expect(ProviderSubscription.fromJson({'plan': planDoc('x', region: 'dla')}).priceRegionId, 'dla', reason: 'no region of its own: the plan\'s');
      expect(ProviderSubscription.fromJson({'plan': 'not a map'}).plan, isNull);
    });

    test('newest first: by purchase time, else by start', () {
      ProviderSubscription at(String id, {DateTime? created, DateTime? start}) =>
          ProviderSubscription.fromJson({if (created != null) 'createdAt': Timestamp.fromDate(created), if (start != null) 'startDate': Timestamp.fromDate(start)}, id: id);
      final list = [at('old', created: DateTime(2026, 1, 1)), at('new', created: DateTime(2026, 11, 1)), at('mid', start: DateTime(2026, 6, 1)), at('none')]..sort(ProviderSubscription.newestFirst);
      expect([for (final s in list) s.id], ['new', 'mid', 'old', 'none']);
    });

    test('the customer\'s own, from Firestore, newest first; each provider\'s name read once', () async {
      final db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      ProviderSubscriptionService.uidSource = () => 'amina';
      final subs = db.collection('provider_subscriptions');
      await subs.doc('ps_old').set({'customerId': 'amina', 'providerId': 'p_names', 'createdAt': Timestamp.fromDate(DateTime(2026, 10, 1))});
      await subs.doc('ps_new').set({'customerId': 'amina', 'providerId': 'p_names', 'createdAt': Timestamp.fromDate(DateTime(2026, 11, 19))});
      await subs.doc('ps_other').set({'customerId': 'moussa', 'providerId': 'p_names', 'createdAt': Timestamp.fromDate(DateTime(2026, 11, 20))});
      expect([for (final s in await ProviderSubscriptionService.mySubscriptions()) s.id], ['ps_new', 'ps_old']);
      await db.collection('users').doc('p_names').set({'firstName': 'Awa', 'lastName': 'Ndiaye'});
      expect(await ProviderSubscriptionService.providerName('p_names'), 'Awa Ndiaye');
      await db.collection('users').doc('p_names').update({'firstName': 'Changed'});
      expect(await ProviderSubscriptionService.providerName('p_names'), 'Awa Ndiaye', reason: 'read once per provider');
      expect(await ProviderSubscriptionService.providerName(''), '');
    });

    testWidgets('the list: the plan as bought, the provider, the period and the status', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
      final db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      Constant.currencyModel = CurrencyModel(code: 'XAF', symbol: 'FCFA', decimal: 0, symbolatright: true);
      ProviderSubscriptionService.uidSource = () => 'amina';
      await seedRegion(db);
      final DateTime today = DateTime.now();
      Future<void> add(String id, String status, Map<String, dynamic> plan, DateTime start, DateTime expiry) => db.collection('provider_subscriptions').doc(id).set({
            'id': id,
            'customerId': 'amina',
            'providerId': 'p_list',
            'plan': plan,
            'status': status,
            'regionId': 'yde',
            'startDate': Timestamp.fromDate(start),
            'expiryDate': Timestamp.fromDate(expiry),
            'createdAt': Timestamp.fromDate(start),
          });
      await add('ps_running', 'active', planDoc('monthly'), today.subtract(const Duration(days: 5)), today.add(const Duration(days: 25)));
      await add('ps_lapsed', 'active', planDoc('annual', price: '200000', expiryDay: '365'), today.subtract(const Duration(days: 400)), today.subtract(const Duration(days: 35)));
      await db.collection('users').doc('p_list').set({'firstName': 'Awa', 'lastName': 'Ndiaye'});
      await tester.pumpWidget(GetMaterialApp(theme: DsTheme.light(), home: const MyProviderSubscriptionsScreen()));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull);
      expect(find.text('My provider subscriptions'), findsOneWidget);
      expect(find.text('Home cleaning monthly'), findsOneWidget);
      expect(find.text('Home cleaning annual'), findsOneWidget);
      expect(find.text('Awa Ndiaye'), findsNWidgets(2));
      expect(find.text('20000 FCFA / Monthly'), findsOneWidget);
      expect(find.text('200000 FCFA / Annual'), findsOneWidget);
      expect(find.text('Active'), findsOneWidget);
      expect(find.text('Expired'), findsOneWidget, reason: 'its expiry date passed, though stored active');
    });
  });
}
