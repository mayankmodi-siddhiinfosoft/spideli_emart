// APP-SPEC-114-2 (one active plan at a time, 23 Dec 2026) for the plans of a
// provider (its page, its services' pages) and of a store (its page), and
// APP-SPEC-STORE-PLANS-STORE-PAID: the phone no longer records a store plan's
// purchase; until the server's API is wired, a store plan shows its details
// and "coming soon", and nothing is written.
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/provider_subscription_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/models/vendor_subscription_model.dart';
import 'package:customer/screen_ui/on_demand_service/provider_plans_section.dart';
import 'package:customer/screen_ui/subscriptions/one_plan_widgets.dart';
import 'package:customer/screen_ui/subscriptions/store_plans_section.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/provider_subscription_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/one_plan_rule.dart';
import 'package:customer/utils/provider_subscription_rules.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/store_subscription_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

final DateTime now = DateTime.now();
DateTime inDays(int d) => now.add(Duration(days: d));

/// A provider's plan as the provider panel writes it (#114 spec 3.1).
Map<String, dynamic> providerPlan(String id, {String provider = 'p1', String price = '20000', String expiryDay = '30'}) => {
      'id': id,
      'providerId': provider,
      'regionId': 'yde',
      'sectionId': 'ondemand',
      'title': 'Cleaning $id',
      'description': '',
      'photo': '',
      'price': price,
      'expiryDay': expiryDay,
      'plan_points': const ['2 visits a month'],
      'isEnable': true,
      'createdAt': Timestamp.fromDate(DateTime(2026, 11, 19)),
    };

/// A `provider_subscriptions` document as the server writes it (#114 3.2).
Map<String, dynamic> providerSub(String id, {required String plan, String provider = 'p1', String customer = 'amina', String status = 'active', DateTime? expiry, String? title}) => {
      'id': id,
      'planId': plan,
      'providerId': provider,
      'customerId': customer,
      'plan': {'id': plan, 'title': title ?? 'Cleaning $plan', 'price': '20000', 'expiryDay': '30'},
      'startDate': Timestamp.fromDate(inDays(-5)),
      'expiryDate': expiry == null ? null : Timestamp.fromDate(expiry),
      'status': status,
      'paymentId': 'psp_$id',
      'regionId': 'yde',
    };

/// A store's plan (`vendor_subscription_plans`).
Map<String, dynamic> storePlan(String id, {String store = 's1', String price = '15000', String expiryDay = '30'}) => {
      'id': id,
      'vendorID': store,
      'title': 'Breakfast $id',
      'description': 'Bread and coffee',
      'price': price,
      'expiryDay': expiryDay,
      'plan_points': const ['Every morning'],
      'isEnable': true,
    };

/// A `vendor_subscriptions` document (APP-SPEC-STORE-PLANS-STORE-PAID 2).
Map<String, dynamic> storeSub(String id, {required String plan, String store = 's1', String customer = 'amina', String status = 'active', DateTime? expiry}) => {
      'id': id,
      'planId': plan,
      'vendorID': store,
      'customerId': customer,
      'plan': {'id': plan, 'title': 'Breakfast $plan', 'price': '15000', 'expiryDay': '30'},
      'startDate': Timestamp.fromDate(inDays(-5)),
      'expiryDate': expiry == null ? null : Timestamp.fromDate(expiry),
      'status': status,
      'regionId': 'yde',
    };

Future<void> seedRegion(FakeFirebaseFirestore db) async {
  await db.collection('currencies').doc('xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'decimal_degits': 0, 'symbolAtRight': true, 'isActive': true});
  await db.collection('regions').doc('yde').set({'id': 'yde', 'name': 'Yaounde', 'currencyId': 'xaf', 'publish': true});
  await RegionService.ensureLoaded(force: true);
}

String waitText(DateTime until) => 'You already have an active plan here. You can buy another one after ${onePlanDay(until)}.';

void main() {
  setUp(TransactionGuard.reset);

  group('the rule (spec 114-2 section 2)', () {
    ProviderSubscription sub(String plan, {String provider = 'p1', String status = 'active', DateTime? expiry}) =>
        ProviderSubscription.fromJson(providerSub('s_$plan', plan: plan, provider: provider, status: status, expiry: expiry));

    test('no plan: every plan can be bought', () {
      final OnePlanRule rule = OnePlanRule.forProvider(const [], 'p1', now: now);
      expect([rule.hasActive, rule.until, rule.offerFor('monthly'), rule.offerFor('annual')], [false, null, OnePlanOffer.buy, OnePlanOffer.buy]);
    });

    test('an active plan: it is the current one; the other plans of that provider wait for its end', () {
      final OnePlanRule rule = OnePlanRule.forProvider([sub('monthly', expiry: inDays(25))], 'p1', now: now);
      expect(rule.offerFor('monthly'), OnePlanOffer.current);
      expect(rule.offerFor('annual'), OnePlanOffer.wait);
      expect(rule.until, inDays(25));
      expect(rule.active.single.title, 'Cleaning monthly');
    });

    test('another provider\'s plans are not affected', () {
      final OnePlanRule rule = OnePlanRule.forProvider([sub('monthly', expiry: inDays(25))], 'p2', now: now);
      expect([rule.hasActive, rule.offerFor('other')], [false, OnePlanOffer.buy]);
    });

    test('expired (whatever is stored) or cancelled: not active', () {
      expect(OnePlanRule.forProvider([sub('monthly', expiry: inDays(-1))], 'p1', now: now).hasActive, isFalse, reason: 'ended yesterday, stored active');
      expect(OnePlanRule.forProvider([sub('monthly', status: 'cancelled', expiry: inDays(25))], 'p1', now: now).hasActive, isFalse, reason: 'cancelled before its end');
      expect(OnePlanRule.forProvider([sub('monthly', status: 'CANCELLED ', expiry: null)], 'p1', now: now).hasActive, isFalse);
    });

    test('no expiryDate: active and never ends; no date to wait for', () {
      final OnePlanRule rule = OnePlanRule.forProvider([sub('lifetime')], 'p1', now: now);
      expect([rule.hasActive, rule.neverEnds, rule.until, rule.offerFor('lifetime'), rule.offerFor('monthly')], [true, true, null, OnePlanOffer.current, OnePlanOffer.wait]);
    });

    test('several active (bought before the rule): the last expiryDate counts, each is current', () {
      final OnePlanRule rule = OnePlanRule.forProvider([sub('monthly', expiry: inDays(10)), sub('annual', expiry: inDays(300)), sub('old', expiry: inDays(-3))], 'p1', now: now);
      expect(rule.until, inDays(300));
      expect(rule.active.map((p) => p.planId), ['annual', 'monthly']);
      expect([rule.offerFor('monthly'), rule.offerFor('annual'), rule.offerFor('old')], [OnePlanOffer.current, OnePlanOffer.current, OnePlanOffer.wait]);
    });

    test('stores: vendor_subscriptions by vendorID; a paused plan is active', () {
      VendorSubscriptionModel s(String plan, {String store = 's1', String status = 'active', DateTime? expiry}) => VendorSubscriptionModel.fromJson(storeSub('v_$plan', plan: plan, store: store, status: status, expiry: expiry));
      expect(OnePlanRule.forStore([s('weekly', status: 'paused', expiry: inDays(6))], 's1', now: now).offerFor('monthly'), OnePlanOffer.wait);
      expect(OnePlanRule.forStore([s('weekly', expiry: inDays(6))], 's2', now: now).hasActive, isFalse, reason: 'another store');
      expect(OnePlanRule.forStore([s('weekly', status: 'cancelled', expiry: inDays(6))], 's1', now: now).hasActive, isFalse);
      expect(OnePlanRule.forStore([s('weekly', expiry: inDays(-1))], 's1', now: now).hasActive, isFalse);
      expect(OnePlanRule.forStore([s('forever')], 's1', now: now).neverEnds, isTrue);
    });

    test('the texts, in English, French and Arabic', () {
      for (final String key in [
        'Your plan with this provider',
        'Your plan with this store',
        'Your current plan',
        'You already have an active plan here. You can buy another one after @date.',
        'You already have an active plan here. It does not end.',
        StorePlanPay.comingSoon,
      ]) {
        expect(enUS[key], key);
        expect(frFR[key], isNotEmpty, reason: key);
        expect(arAR[key], isNotEmpty, reason: key);
      }
      expect(frFR['You already have an active plan here. You can buy another one after @date.'], contains('@date'));
      expect(arAR['You already have an active plan here. You can buy another one after @date.'], contains('@date'));
    });
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> phone(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(Get.reset);
  }

  Widget host(Widget child) => GetMaterialApp(theme: DsTheme.light(), builder: EasyLoading.init(), home: Scaffold(body: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16), child: child))));

  group('a provider\'s plans (its page and its services\' pages, spec 114-2 section 3)', () {
    late FakeFirebaseFirestore db;

    setUp(() async {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      Constant.currencyModel = CurrencyModel(code: 'XAF', symbol: 'FCFA', decimal: 0, symbolatright: true);
      Constant.userModel = UserModel(id: 'amina', walletAmount: 25000);
      ProviderSubscriptionService.uidSource = () => 'amina';
      await seedRegion(db);
      final plans = db.collection('provider_subscription_plans');
      await plans.doc('monthly').set(providerPlan('monthly'));
      await plans.doc('annual').set(providerPlan('annual', price: '200000', expiryDay: '365'));
      await plans.doc('other').set(providerPlan('other', provider: 'p2'));
    });

    tearDown(() {
      Constant.userModel = null;
      ProviderSubscriptionPay.available = false;
    });

    Future<void> show(WidgetTester tester, String providerId) async {
      await phone(tester);
      await tester.pumpWidget(host(ProviderPlansSection(providerId: providerId, providerName: 'Awa Ndiaye')));
      await settle(tester);
      expect(tester.takeException(), isNull);
    }

    testWidgets('no plan: no box, every plan has Subscribe', (tester) async {
      await show(tester, 'p1');
      expect(find.text('Your plan with this provider'), findsNothing);
      expect(find.text('Subscribe'), findsNWidgets(2));
      expect(find.text('Your current plan'), findsNothing);
    });

    testWidgets('an active plan: the box with its title and end; "Current plan" and "Your current plan" (disabled) on it; the other plan waits, no Subscribe', (tester) async {
      await db.collection('provider_subscriptions').doc('ps1').set(providerSub('ps1', plan: 'monthly', expiry: inDays(25), title: 'Monthly cleaning (as bought)'));
      await show(tester, 'p1');
      expect(find.text('Your plan with this provider'), findsOneWidget);
      expect(find.text('Monthly cleaning (as bought)'), findsOneWidget, reason: 'plan.title of the subscription');
      expect(find.text('Valid until ${onePlanDay(inDays(25))}'), findsOneWidget);
      expect(find.text('Current plan'), findsOneWidget);
      final Finder current = find.widgetWithText(DsButton, 'Your current plan');
      expect(current, findsOneWidget);
      expect(tester.widget<DsButton>(current).onPressed, isNull, reason: 'disabled');
      expect(find.text(waitText(inDays(25))), findsOneWidget, reason: 'on the annual plan');
      expect(find.text('Subscribe'), findsNothing);
      await tester.tap(find.text('Cleaning annual'));
      await tester.tap(find.text('Your current plan'));
      await settle(tester);
      expect(find.byType(DsSheet), findsNothing, reason: 'nothing to buy here now');
    });

    testWidgets('another provider\'s plan can be bought', (tester) async {
      await db.collection('provider_subscriptions').doc('ps1').set(providerSub('ps1', plan: 'monthly', expiry: inDays(25)));
      await show(tester, 'p2');
      expect(find.text('Your plan with this provider'), findsNothing);
      expect(find.text('Subscribe'), findsOneWidget);
      await tester.tap(find.text('Subscribe'));
      await settle(tester);
      expect(find.descendant(of: find.byType(DsSheet), matching: find.text(ProviderSubscriptionPay.comingSoon)), findsOneWidget);
    });

    testWidgets('expired or cancelled: as with no plan', (tester) async {
      await db.collection('provider_subscriptions').doc('ps1').set(providerSub('ps1', plan: 'monthly', expiry: inDays(-1)));
      await db.collection('provider_subscriptions').doc('ps2').set(providerSub('ps2', plan: 'annual', status: 'cancelled', expiry: inDays(200)));
      await show(tester, 'p1');
      expect(find.text('Your plan with this provider'), findsNothing);
      expect(find.text('Subscribe'), findsNWidgets(2));
    });

    testWidgets('no expiryDate: active for ever; the other plans say it does not end', (tester) async {
      await db.collection('provider_subscriptions').doc('ps1').set(providerSub('ps1', plan: 'monthly'));
      await show(tester, 'p1');
      expect(find.text('Never expires'), findsOneWidget);
      expect(find.text('You already have an active plan here. It does not end.'), findsOneWidget);
      expect(find.text('Subscribe'), findsNothing);
    });

    testWidgets('someone else\'s subscription changes nothing; a guest sees the plans', (tester) async {
      await db.collection('provider_subscriptions').doc('ps1').set(providerSub('ps1', plan: 'monthly', customer: 'bob', expiry: inDays(25)));
      await show(tester, 'p1');
      expect(find.text('Subscribe'), findsNWidgets(2));
      Constant.userModel = null;
      await db.collection('provider_subscriptions').doc('ps2').set(providerSub('ps2', plan: 'monthly', expiry: inDays(25)));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(host(const ProviderPlansSection(providerId: 'p1')));
      await settle(tester);
      expect(find.text('Subscribe'), findsNWidgets(2), reason: 'a guest has no plan');
    });
  });

  group('a store\'s plans (its page): one plan at a time, and "coming soon" (APP-SPEC-STORE-PLANS-STORE-PAID)', () {
    late FakeFirebaseFirestore db;
    final VendorModel store = VendorModel.fromJson({'id': 's1', 'title': 'QA Bakery', 'author': 'owner1', 'regionId': 'yde', 'wallet_amount': 0});

    setUp(() async {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      Constant.currencyModel = CurrencyModel(code: 'XAF', symbol: 'FCFA', decimal: 0, symbolatright: true);
      Constant.userModel = UserModel(id: 'amina', walletAmount: 25000);
      StoreSubscriptionService.uidSource = () => 'amina';
      await seedRegion(db);
      await db.collection('users').doc('amina').set({'id': 'amina', 'wallet_amount': 25000});
      await db.collection('users').doc('owner1').set({'id': 'owner1', 'wallet_amount': 0});
      await db.collection('vendors').doc('s1').set({'id': 's1', 'title': 'QA Bakery', 'author': 'owner1', 'regionId': 'yde', 'wallet_amount': 0});
      final plans = db.collection('vendor_subscription_plans');
      await plans.doc('weekly').set(storePlan('weekly', price: '5000', expiryDay: '7'));
      await plans.doc('monthly').set(storePlan('monthly'));
      await plans.doc('elsewhere').set(storePlan('elsewhere', store: 's2'));
    });

    tearDown(() {
      Constant.userModel = null;
      StorePlanPay.available = false;
      StorePlanPay.start = StorePlanPay.notWired;
      Constant.selectedLocation = ShippingAddress();
    });

    Future<void> show(WidgetTester tester) async {
      await phone(tester);
      await tester.pumpWidget(host(StorePlansSection(vendor: store)));
      await settle(tester);
      expect(tester.takeException(), isNull);
    }

    /// Nothing a purchase writes: no subscription, payment or wallet line,
    /// the customer's, the store's and the owner's balances as they were.
    Future<void> nothingWritten() async {
      for (final String c in ['vendor_subscriptions', 'vendor_subscription_payments', 'wallet']) {
        expect((await db.collection(c).get()).docs.where((d) => !d.id.startsWith('seed_')), isEmpty, reason: '$c: the phone records no purchase');
      }
      expect((await db.collection('users').doc('amina').get()).data()?['wallet_amount'], 25000);
      expect((await db.collection('users').doc('owner1').get()).data()?['wallet_amount'], 0);
      expect((await db.collection('vendors').doc('s1').get()).data()?['wallet_amount'], 0);
    }

    testWidgets('no plan: the plan shows its details and "coming soon"; nothing is written or charged', (tester) async {
      await show(tester);
      expect(find.text('Your plan with this store'), findsNothing);
      expect(find.text('Subscribe'), findsNWidgets(2));
      expect(find.text('Renew'), findsNothing, reason: 'no early renewal (spec 114-2 section 4)');
      await tester.tap(find.text('Breakfast weekly'));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(StoreSubscribeScreen), findsNothing, reason: 'no address, no payment');
      final Finder sheet = find.byType(DsSheet);
      expect(sheet, findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text('Bread and coffee')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text('Every morning')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.textContaining('QA Bakery', findRichText: true)), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text(StorePlanPay.comingSoon)), findsOneWidget);
      await tester.tap(find.descendant(of: sheet, matching: find.text('Close')));
      await settle(tester);
      await nothingWritten();
    });

    testWidgets('an active plan (paused counts): the box, "Your current plan" on it, the other plan waits; the plan of another store is not on this page', (tester) async {
      await db.collection('vendor_subscriptions').doc('seed_v1').set(storeSub('seed_v1', plan: 'weekly', status: 'paused', expiry: inDays(6)));
      await show(tester);
      expect(find.text('Your plan with this store'), findsOneWidget);
      expect(find.text('Breakfast weekly'), findsNWidgets(2), reason: 'in the box and on its card');
      expect(find.text('Valid until ${onePlanDay(inDays(6))}'), findsOneWidget);
      expect(find.text('Current plan'), findsOneWidget);
      expect(tester.widget<DsButton>(find.widgetWithText(DsButton, 'Your current plan')).onPressed, isNull);
      expect(find.text(waitText(inDays(6))), findsOneWidget);
      expect(find.text('Subscribe'), findsNothing);
      await tester.tap(find.text('Breakfast monthly'));
      await settle(tester);
      expect(find.byType(DsSheet), findsNothing);
      await nothingWritten();
    });

    testWidgets('a plan of another store, expired or cancelled: as with no plan', (tester) async {
      await db.collection('vendor_subscriptions').doc('seed_v1').set(storeSub('seed_v1', plan: 'elsewhere', store: 's2', expiry: inDays(20)));
      await db.collection('vendor_subscriptions').doc('seed_v2').set(storeSub('seed_v2', plan: 'weekly', expiry: inDays(-2)));
      await db.collection('vendor_subscriptions').doc('seed_v3').set(storeSub('seed_v3', plan: 'monthly', status: 'cancelled', expiry: inDays(20)));
      await show(tester);
      expect(find.text('Your plan with this store'), findsNothing);
      expect(find.text('Subscribe'), findsNWidgets(2));
    });

    testWidgets('no expiryDate (a plan that never expires): it does not end', (tester) async {
      await db.collection('vendor_subscriptions').doc('seed_v1').set(storeSub('seed_v1', plan: 'monthly'));
      await show(tester);
      expect(find.text('Never expires'), findsOneWidget);
      expect(find.text('You already have an active plan here. It does not end.'), findsOneWidget);
    });

    testWidgets('once the API is wired: the subscribe screen hands the plan to it and writes nothing', (tester) async {
      StorePlanPay.available = true;
      final List<String> asked = [];
      StorePlanPay.start = ({required VendorSubscriptionPlanModel plan, required VendorModel vendor, required ShippingAddress address, required DateTime startDate}) async {
        asked.add('${plan.id} ${vendor.id}');
        return {'status': 'error', 'code': 'active_plan', 'message': 'You already have an active plan here.'};
      };
      Constant.selectedLocation = ShippingAddress(address: 'Bastos, Yaounde');
      await show(tester);
      await tester.tap(find.text('Breakfast weekly'));
      await settle(tester);
      expect(find.byType(StoreSubscribeScreen), findsOneWidget);
      expect(find.textContaining('Renewal is manual'), findsNothing);
      await tester.tap(find.text('Continue to payment'));
      await settle(tester);
      await tester.pump(const Duration(seconds: 4));
      expect(asked, ['weekly s1']);
      expect(find.byType(StoreSubscribeScreen), findsOneWidget, reason: 'refused: the customer stays');
      expect(find.text('You already have an active plan here.'), findsOneWidget, reason: 'the server\'s message');
      await tester.pump(const Duration(seconds: 4));
      await nothingWritten();
    });
  });
}
