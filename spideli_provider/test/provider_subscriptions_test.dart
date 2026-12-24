import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:spideliprovider/controller/profile_controller.dart';
import 'package:spideliprovider/controller/provider_subscriptions_controller.dart';
import 'package:spideliprovider/controller/wallet_controller.dart';
import 'package:spideliprovider/lang/app_ar.dart';
import 'package:spideliprovider/lang/app_en.dart';
import 'package:spideliprovider/lang/app_fr.dart';
import 'package:spideliprovider/main.dart';
import 'package:spideliprovider/model/provider_service_model.dart';
import 'package:spideliprovider/model/provider_subscription_model.dart';
import 'package:spideliprovider/model/provider_subscription_payment_model.dart';
import 'package:spideliprovider/model/provider_subscription_plan_model.dart';
import 'package:spideliprovider/model/topupTranHistory.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/provider_region.dart';
import 'package:spideliprovider/services/provider_subscription_service.dart';
import 'package:spideliprovider/services/region_service.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/ui/profile/edit_profile_screen.dart';
import 'package:spideliprovider/ui/provider_subscriptions/provider_subscriptions_screen.dart';
import 'package:spideliprovider/ui/wallet/wallet_screen.dart';
import 'package:spideliprovider/utils/dark_theme_provider.dart';

/// Client point 114 in the Provider app (APP-SPEC-114 §3, §4.1, §8): the plans
/// a provider sells to their own clients, their subscribers and payments, the
/// provider's management zone, and the subscription credits in the wallet.
void main() {
  late FakeFirebaseFirestore db;

  /// The twelve fields of §3.1, and nothing else.
  const Set<String> planFields = {'id', 'providerId', 'regionId', 'sectionId', 'title', 'description', 'photo', 'price', 'expiryDay', 'plan_points', 'isEnable', 'createdAt'};

  Future<Object?> field(String path, String name) async => (await db.doc(path).get()).data()?[name];

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.firestore = db;
    ProviderSubscriptionService.clearClientNames();
    // 'cm' is published (FCFA, after the amount, no decimals); 'old' is not.
    await db.collection('regions').doc('cm').set({'id': 'cm', 'name': 'Cameroun', 'countryCode': 'CM', 'currencyId': 'xaf'});
    await db.collection('regions').doc('old').set({'id': 'old', 'name': 'Old zone', 'publish': false});
    await db.collection('currencies').doc('xaf').set({'id': 'xaf', 'code': 'XAF', 'symbol': 'FCFA', 'symbolAtRight': true, 'decimal_degits': 0, 'isActive': true});
    await RegionService.ensureLoaded(force: true);
  });

  tearDown(() {
    MyAppState.currentUser = null;
    RegionService.clearProvider();
  });

  group('a plan (§3.1)', () {
    test('the form needs a title and a price above 0', () {
      expect(ProviderSubscriptionPlanModel.validate(title: '', price: '100', decimals: 0), 'Please enter a title for the plan');
      expect(ProviderSubscriptionPlanModel.validate(title: '   ', price: '100', decimals: 0), 'Please enter a title for the plan');
      for (final int decimals in [0, 2]) {
        for (final String price in ['', '0', '0.00', '000', '0,000', '-5', 'abc', '1e3', '.']) {
          expect(ProviderSubscriptionPlanModel.validate(title: 'Home cleaning', price: price, decimals: decimals), 'Please enter a price greater than 0', reason: '$price, $decimals decimals');
        }
        expect(ProviderSubscriptionPlanModel.validate(title: 'Home cleaning', price: '20000', decimals: decimals), isNull);
        expect(ProviderSubscriptionPlanModel.validate(title: 'Home cleaning', price: '20,000', decimals: decimals), isNull);
      }
      // A price with decimals in a currency that has none (XAF, XOF, GNF).
      for (final String price in ['12,5', '12.5', '20000.0', '20000.50', '2,00', '20,0000', '1,000.000', '1.000,000']) {
        expect(ProviderSubscriptionPlanModel.validate(title: 'Home cleaning', price: price, decimals: 0), 'This currency has no decimals: please enter a whole number, like 20000', reason: price);
      }
      // Too many decimals, or a price that reads two ways.
      expect(ProviderSubscriptionPlanModel.validate(title: 'Home cleaning', price: '12.555', decimals: 2), isNull, reason: 'thousands');
      for (final (String price, int decimals) in [('12.5555', 2), ('1.5.5', 2), ('1,500', 3), ('20.000', 3), ('1,00,000', 2)]) {
        expect(ProviderSubscriptionPlanModel.validate(title: 'Home cleaning', price: price, decimals: decimals), 'Please enter the price with at most @count decimals and no thousands separator, like 20000 or 12.5', reason: price);
      }
      // The messages are shown through .tr: every language has them.
      for (final String key in [
        'Please enter a title for the plan',
        'Please enter a price greater than 0',
        'This currency has no decimals: please enter a whole number, like 20000',
        'Please enter the price with at most @count decimals and no thousands separator, like 20000 or 12.5',
      ]) {
        expect(enUS[key], key);
        expect(frFR[key], isNotNull, reason: key);
        expect(lnAr[key], isNotNull, reason: key);
        // The @count the form fills in is kept in every language.
        if (key.contains('@count')) {
          expect(frFR[key], contains('@count'));
          expect(lnAr[key], contains('@count'));
        }
      }
    });

    test('the price is stored as a plain positive number, in the currency’s decimals', () {
      String? price(String raw, int decimals) => ProviderSubscriptionPlanModel.normalizePrice(raw, decimals: decimals);
      for (final int decimals in [0, 2]) {
        expect(price('20000', decimals), '20000');
        expect(price(' 20000 ', decimals), '20000');
        expect(price('12.', decimals), '12');
        expect(price('0150', decimals), '150');
        expect(price('0', decimals), isNull);
        expect(price('1e3', decimals), isNull);
        expect(price('-5', decimals), isNull);
        // Thousands separators: a ".", "," or space before exactly three digits.
        expect(price('20,000', decimals), '20000', reason: '$decimals decimals');
        expect(price('20.000', decimals), '20000', reason: '$decimals decimals');
        expect(price('20 000', decimals), '20000', reason: '$decimals decimals');
        expect(price('20\u00A0000', decimals), '20000', reason: '$decimals decimals');
        expect(price('20\u202F000', decimals), '20000', reason: '$decimals decimals');
        expect(price('1,000,000', decimals), '1000000', reason: '$decimals decimals');
        expect(price('1.000.000', decimals), '1000000', reason: '$decimals decimals');
        // Mixed or badly placed separators are not guessed at.
        expect(price('1,000.000', decimals), isNull, reason: '$decimals decimals');
        expect(price('20,0000', decimals), isNull, reason: '$decimals decimals');
        expect(price('1,00,000', decimals), isNull, reason: '$decimals decimals');
        expect(price('2000,000', decimals), isNull, reason: '$decimals decimals');
      }
      // No decimals at all in XAF, XOF and GNF.
      for (final String raw in ['12,5', '12.5', '20000.0', '20000.00', '0.5']) {
        expect(price(raw, 0), isNull, reason: raw);
      }
      // At most the currency's decimals, with "." or "," as the point.
      expect(price('12,5', 2), '12.5');
      expect(price('12.50', 2), '12.5');
      expect(price('20000.0', 2), '20000');
      expect(price('0.5', 2), '0.5');
      expect(price('12.505', 2), '12505', reason: 'three digits after one separator group thousands');
      expect(price('12.5055', 2), isNull);
      expect(price('1,234.56', 2), '1234.56');
      expect(price('1.234,56', 2), '1234.56');
      expect(price('1 234,56', 2), '1234.56');
      expect(price('1,234,56', 2), isNull);
      // With three decimals "1,500" is 1500 or 1.5: refused.
      expect(price('1,500', 3), isNull);
      expect(price('1,5', 3), '1.5');
      expect(price('1,500.250', 3), '1500.25');
      expect(price('1,000,000', 3), '1000000');
      // A negative decimals count reads as none.
      expect(price('12.5', -1), isNull);
      expect(price('20,000', -1), '20000');
    });

    test('the Customer app reads every stored price as the same number', () {
      // customer/lib/models/provider_subscription_model.dart, amountOf: plain
      // digits with "." as the point go through double.tryParse unchanged.
      for (final (String raw, int decimals, double value) in [('20,000', 0, 20000.0), ('20 000', 0, 20000.0), ('1.234,56', 2, 1234.56), ('0150', 2, 150.0), ('12,50', 2, 12.5)]) {
        final String stored = ProviderSubscriptionPlanModel.normalizePrice(raw, decimals: decimals)!;
        expect(stored, matches(RegExp(r'^[1-9]\d*(\.\d*[1-9])?$|^0\.\d*[1-9]$')), reason: raw);
        expect(double.tryParse(stored), value, reason: raw);
      }
    });

    test('the document holds exactly the fields of §3.1, whatever a panel added', () {
      final ProviderSubscriptionPlanModel plan = ProviderSubscriptionPlanModel.fromJson({
        'providerId': 'p1',
        'regionId': 'cm',
        'sectionId': 'sec1',
        'title': 'Home cleaning',
        'price': '20000',
        'expiryDay': '30',
        'plan_points': [' 2 visits a month ', '', null],
        'isEnable': true,
        'updatedBy': 'panel',
      }, docId: 'pl1');
      expect(plan.id, 'pl1');
      expect(plan.planPoints, ['2 visits a month']);
      expect(plan.photo, '');
      expect(plan.toJson().keys.toSet(), planFields);
      // A plan stored without the flag is not offered.
      expect(ProviderSubscriptionPlanModel.fromJson({'title': 'x'}).isEnable, isFalse);
    });

    test('a new plan takes the provider’s zone and section from their profile, never typed ones', () async {
      await db.collection('users').doc('p1').set({'id': 'p1', 'regionId': 'cm', 'section_id': 'sec1', 'wallet_amount': 500});
      final ProviderSubscriptionPlanModel draft = ProviderSubscriptionPlanModel(
        title: 'Home cleaning',
        description: 'Every week',
        price: '20000',
        expiryDay: ProviderSubscriptionPlanModel.monthly,
        planPoints: ['2 visits a month'],
        regionId: 'typed',
        sectionId: 'typed',
      );
      final ProviderSubscriptionPlanModel saved = await ProviderSubscriptionService.savePlan(draft, providerId: 'p1');

      final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs = (await db.collection('provider_subscription_plans').get()).docs;
      expect(docs, hasLength(1));
      final Map<String, dynamic> data = docs.single.data();
      expect(data.keys.toSet(), planFields);
      expect(data['id'], docs.single.id);
      expect(saved.id, docs.single.id);
      expect(data['providerId'], 'p1');
      expect(data['regionId'], 'cm');
      expect(data['sectionId'], 'sec1');
      expect(data['title'], 'Home cleaning');
      expect(data['description'], 'Every week');
      expect(data['photo'], '');
      expect(data['price'], '20000');
      expect(data['expiryDay'], '30');
      expect(data['plan_points'], ['2 visits a month']);
      expect(data['isEnable'], isTrue);
      expect(data['createdAt'], isA<Timestamp>());

      // The app writes the plan only: no subscription, payment, wallet line or balance.
      expect((await db.collection('provider_subscriptions').get()).docs, isEmpty);
      expect((await db.collection('provider_subscription_payments').get()).docs, isEmpty);
      expect((await db.collection('wallet').get()).docs, isEmpty);
      expect(await field('users/p1', 'wallet_amount'), 500);
    });

    test('an edited plan keeps its id and creation time, and takes the zone as it is now', () async {
      final Timestamp created = Timestamp.fromDate(DateTime(2026, 11, 1));
      await db.collection('users').doc('p1').set({'id': 'p1', 'regionId': 'cm', 'section_id': 'sec1'});
      final Map<String, dynamic> stored = ProviderSubscriptionPlanModel(
        id: 'pl1',
        providerId: 'p1',
        regionId: 'old',
        sectionId: 'sec0',
        title: 'Home cleaning',
        price: '20000',
        createdAt: created,
      ).toJson();
      await db.collection('provider_subscription_plans').doc('pl1').set(stored);

      final ProviderSubscriptionPlanModel plan = ProviderSubscriptionPlanModel.fromJson(stored, docId: 'pl1')
        ..title = 'Home cleaning, annual'
        ..price = '200000'
        ..expiryDay = ProviderSubscriptionPlanModel.annual
        ..isEnable = false;
      await ProviderSubscriptionService.savePlan(plan, providerId: 'p1');

      final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs = (await db.collection('provider_subscription_plans').get()).docs;
      expect(docs.map((d) => d.id), ['pl1']);
      final Map<String, dynamic> data = docs.single.data();
      expect(data['title'], 'Home cleaning, annual');
      expect(data['price'], '200000');
      expect(data['expiryDay'], '365');
      expect(data['isEnable'], isFalse);
      expect(data['createdAt'], created);
      expect(data['regionId'], 'cm');
      expect(data['sectionId'], 'sec1');
    });

    test('a provider without a published zone is asked for one, and nothing is saved', () async {
      await db.collection('users').doc('unpublished').set({'regionId': 'old', 'section_id': 'sec1'});
      await db.collection('users').doc('missing').set({'regionId': 'gone', 'section_id': 'sec1'});
      await db.collection('users').doc('none').set({'section_id': 'sec1'});
      for (final String provider in ['unpublished', 'missing', 'none']) {
        await expectLater(
          ProviderSubscriptionService.savePlan(ProviderSubscriptionPlanModel(title: 'Home cleaning', price: '20000'), providerId: provider),
          throwsA(isA<ProviderZoneMissing>()),
          reason: provider,
        );
      }
      expect((await db.collection('provider_subscription_plans').get()).docs, isEmpty);
      expect(RegionService.isPublished('cm'), isTrue);
      expect(RegionService.isPublished('old'), isFalse);
      expect(RegionService.isPublished('gone'), isFalse);
      expect(RegionService.isPublished(''), isFalse);
      expect(RegionService.isPublished(null), isFalse);
    });

    test('switching a plan off and deleting it touch that plan only', () async {
      await db.collection('provider_subscription_plans').doc('pl1').set(ProviderSubscriptionPlanModel(id: 'pl1', providerId: 'p1', title: 'A').toJson());
      await db.collection('provider_subscription_plans').doc('pl2').set(ProviderSubscriptionPlanModel(id: 'pl2', providerId: 'p1', title: 'B').toJson());
      await ProviderSubscriptionService.setPlanEnabled('pl1', false);
      expect(await field('provider_subscription_plans/pl1', 'isEnable'), isFalse);
      expect(await field('provider_subscription_plans/pl2', 'isEnable'), isTrue);
      await ProviderSubscriptionService.deletePlan('pl1');
      expect((await db.collection('provider_subscription_plans').get()).docs.map((d) => d.id), ['pl2']);
    });

    test('the list shows the provider’s own plans, newest first', () async {
      Future<void> plan(String id, String provider, DateTime created) =>
          db.collection('provider_subscription_plans').doc(id).set(ProviderSubscriptionPlanModel(id: id, providerId: provider, title: id, createdAt: Timestamp.fromDate(created)).toJson());
      await plan('older', 'p1', DateTime(2026, 11, 1));
      await plan('newer', 'p1', DateTime(2026, 11, 19));
      await plan('theirs', 'p2', DateTime(2026, 11, 20));
      expect((await ProviderSubscriptionService.plansOf('p1')).map((p) => p.id), ['newer', 'older']);
    });
  });

  group('subscribers (§3.2)', () {
    final DateTime now = DateTime(2026, 11, 20, 12);

    ProviderSubscriptionModel subscription({String plan = 'a', String status = 'active', DateTime? expiry, String customer = 'c1', Map<String, dynamic>? snapshot}) => ProviderSubscriptionModel.fromJson({
      if (plan.isNotEmpty) 'planId': plan,
      'customerId': customer,
      'status': status,
      if (expiry != null) 'expiryDate': Timestamp.fromDate(expiry),
      if (snapshot != null) 'plan': snapshot,
    });

    test('a passed expiry date reads Expired; a cancelled one stays Cancelled', () {
      expect(subscription(expiry: DateTime(2026, 12, 20)).statusAt(now), ProviderSubscriptionModel.active);
      expect(subscription(expiry: DateTime(2026, 11, 1)).statusAt(now), ProviderSubscriptionModel.expired);
      expect(subscription(status: 'cancelled', expiry: DateTime(2026, 12, 20)).statusAt(now), ProviderSubscriptionModel.cancelled);
      expect(subscription(status: 'cancelled', expiry: DateTime(2026, 11, 1)).statusAt(now), ProviderSubscriptionModel.cancelled);
      expect(subscription(status: '', expiry: DateTime(2026, 12, 20)).statusAt(now), ProviderSubscriptionModel.active);
      expect(subscription(status: 'expired', expiry: DateTime(2026, 12, 20)).statusAt(now), ProviderSubscriptionModel.expired);
      expect(ProviderSubscriptionsController.statusLabel(ProviderSubscriptionModel.expired), 'Expired');
      expect(ProviderSubscriptionsController.statusLabel(ProviderSubscriptionModel.active), 'Active');
      expect(ProviderSubscriptionsController.statusLabel(ProviderSubscriptionModel.cancelled), 'Cancelled');
    });

    test('each plan counts its subscriptions whose expiry is still to come and that were not cancelled', () {
      final List<ProviderSubscriptionModel> all = [
        subscription(plan: 'a', expiry: now.add(const Duration(days: 10))),
        subscription(plan: 'a', expiry: now.add(const Duration(days: 40)), customer: 'c2'),
        subscription(plan: 'a', expiry: now.subtract(const Duration(days: 1))),
        subscription(plan: 'a', status: 'cancelled', expiry: now.add(const Duration(days: 10))),
        subscription(plan: 'b', status: '', expiry: now.add(const Duration(days: 5))),
        // Only the snapshot names the plan.
        subscription(plan: '', expiry: now.add(const Duration(days: 5)), snapshot: {'id': 'b', 'title': 'B'}),
        subscription(plan: 'c'),
      ];
      expect(ProviderSubscriptionModel.activeCountByPlan(all, now), {'a': 2, 'b': 2});
      expect(ProviderSubscriptionsController.subscribersLabel(1), '1 active subscriber');
      expect(ProviderSubscriptionsController.subscribersLabel(2), '2 active subscribers');
    });

    test('the provider’s own subscriptions, as the server writes them, the latest start first', () async {
      Map<String, dynamic> sub(String id, String provider, DateTime start) => {
        'id': id,
        'planId': 'pl1',
        'providerId': provider,
        'customerId': 'c1',
        'plan': {'id': 'pl1', 'title': 'Home cleaning', 'price': '20000', 'expiryDay': '30'},
        'startDate': Timestamp.fromDate(start),
        'expiryDate': Timestamp.fromDate(start.add(const Duration(days: 30))),
        'status': 'active',
        'paymentId': 'psp_$id',
        'regionId': 'cm',
        'sectionId': 'sec1',
        'createdAt': Timestamp.fromDate(start),
      };
      await db.collection('provider_subscriptions').doc('ps_1').set(sub('ps_1', 'p1', DateTime(2026, 10, 1)));
      await db.collection('provider_subscriptions').doc('ps_2').set(sub('ps_2', 'p1', DateTime(2026, 11, 1)));
      await db.collection('provider_subscriptions').doc('ps_3').set(sub('ps_3', 'p2', DateTime(2026, 11, 2)));
      final List<ProviderSubscriptionModel> list = await ProviderSubscriptionService.subscriptionsOf('p1');
      expect(list.map((s) => s.id), ['ps_2', 'ps_1']);
      expect(list.first.plan!.title, 'Home cleaning');
      expect(list.first.statusAt(DateTime(2026, 11, 20)), ProviderSubscriptionModel.active);
      expect(list.last.statusAt(DateTime(2026, 11, 20)), ProviderSubscriptionModel.expired);
    });
  });

  group('payments (§3.3)', () {
    test('the stored figures, the provider’s own payments, newest first', () async {
      Map<String, dynamic> payment(String provider, DateTime at, {bool credited = true, bool withEarning = true}) => {
        'providerId': provider,
        'customerId': 'c1',
        'planTitle': 'Home cleaning',
        'amount': 20000,
        'adminCommission': 2000,
        'adminCommissionType': 'percentage',
        'adminCommissionRate': 10,
        if (withEarning) 'providerEarning': 17500,
        'walletCredited': credited,
        'payment_method': 'mycoolpay',
        'paymentReference': 'ref',
        'status': 'paid',
        'regionId': 'cm',
        'createdAt': Timestamp.fromDate(at),
      };
      await db.collection('provider_subscription_payments').doc('psp_1').set(payment('p1', DateTime(2026, 11, 1)));
      await db.collection('provider_subscription_payments').doc('psp_2').set(payment('p1', DateTime(2026, 11, 2), credited: false, withEarning: false));
      await db.collection('provider_subscription_payments').doc('psp_3').set(payment('p2', DateTime(2026, 11, 3)));
      final List<ProviderSubscriptionPaymentModel> list = await ProviderSubscriptionService.paymentsOf('p1');
      expect(list.map((p) => p.id), ['psp_2', 'psp_1']);
      // As stored, never recomputed; one without an earning: amount less commission.
      expect(list.last.earning, 17500);
      expect(list.last.walletCredited, isTrue);
      expect(list.first.earning, 18000);
      expect(list.first.walletCredited, isFalse);
      expect(list.first.amount, 20000);
      expect(list.first.adminCommission, 2000);
    });

    test('the payment method by its name', () {
      expect(ProviderSubscriptionsController.paymentMethodLabel('wallet'), 'Wallet');
      expect(ProviderSubscriptionsController.paymentMethodLabel('mycoolpay'), 'MyCoolPay');
      expect(ProviderSubscriptionsController.paymentMethodLabel('mypvit'), 'MyPVIT');
      expect(ProviderSubscriptionsController.paymentMethodLabel('sebpay_cm'), 'Sebpay');
      expect(ProviderSubscriptionsController.paymentMethodLabel('sebpay_gn'), 'Sebpay');
      expect(ProviderSubscriptionsController.paymentMethodLabel('pispi'), 'PI-SPI');
      expect(ProviderSubscriptionsController.paymentMethodLabel(''), '-');
    });

    test('a client’s name is read once', () async {
      await db.collection('users').doc('c1').set({'firstName': 'Awa', 'lastName': 'Diallo'});
      expect(await ProviderSubscriptionService.clientName('c1'), 'Awa Diallo');
      await db.collection('users').doc('c1').update({'firstName': 'Changed'});
      expect(await ProviderSubscriptionService.clientName('c1'), 'Awa Diallo');
      expect(ProviderSubscriptionService.knownClientName('c1'), 'Awa Diallo');
      expect(await ProviderSubscriptionService.clientName('nobody'), isNull);
      expect(await ProviderSubscriptionService.clientName(''), isNull);
    });
  });

  group('the management zone (§8)', () {
    test('a new zone goes to the provider, their services and their workers; other providers keep theirs', () async {
      await db.collection('users').doc('p1').set({'id': 'p1', 'regionId': 'old', 'wallet_amount': 500});
      await db.collection('users').doc('p2').set({'id': 'p2', 'regionId': 'old'});
      await db.collection('providers_services').doc('s1').set({'id': 's1', 'author': 'p1', 'regionId': 'old', 'title': 'Cleaning'});
      await db.collection('providers_services').doc('s2').set({'id': 's2', 'author': 'p1'});
      await db.collection('providers_services').doc('s3').set({'id': 's3', 'author': 'p2', 'regionId': 'old'});
      await db.collection('providers_workers').doc('w1').set({'id': 'w1', 'providerId': 'p1', 'regionId': 'old', 'firstName': 'Wale'});
      await db.collection('providers_workers').doc('w2').set({'id': 'w2', 'providerId': 'p2', 'regionId': 'old'});

      await ProviderRegion.change('p1', 'cm');

      expect(await field('users/p1', 'regionId'), 'cm');
      expect(await field('providers_services/s1', 'regionId'), 'cm');
      expect(await field('providers_services/s2', 'regionId'), 'cm');
      expect(await field('providers_workers/w1', 'regionId'), 'cm');
      // Only the zone is written.
      expect(await field('providers_services/s1', 'title'), 'Cleaning');
      expect(await field('providers_workers/w1', 'firstName'), 'Wale');
      expect(await field('users/p1', 'wallet_amount'), 500);
      // Another provider's records are not touched.
      expect(await field('users/p2', 'regionId'), 'old');
      expect(await field('providers_services/s3', 'regionId'), 'old');
      expect(await field('providers_workers/w2', 'regionId'), 'old');
    });

    test('in batches under Firestore’s 500 writes', () async {
      await db.collection('users').doc('p1').set({'id': 'p1', 'regionId': 'old'});
      for (int i = 0; i < 520; i++) {
        await db.collection('providers_services').doc('s$i').set({'id': 's$i', 'author': 'p1', 'regionId': 'old'});
      }
      await db.collection('providers_workers').doc('w1').set({'id': 'w1', 'providerId': 'p1'});

      // The fake refuses a batch of more than 500 writes, as Firestore does.
      await ProviderRegion.change('p1', 'cm');

      final List<QueryDocumentSnapshot<Map<String, dynamic>>> services = (await db.collection('providers_services').get()).docs;
      expect(services, hasLength(520));
      expect(services.where((s) => s.data()['regionId'] != 'cm'), isEmpty);
      expect(await field('providers_workers/w1', 'regionId'), 'cm');
      expect(await field('users/p1', 'regionId'), 'cm');
    });

    test('the profile saves a new zone everywhere and the live currency follows', () async {
      await db.collection('users').doc('p1').set({'id': 'p1', 'regionId': 'old'});
      await db.collection('providers_services').doc('s1').set({'id': 's1', 'author': 'p1', 'regionId': 'old'});
      await db.collection('providers_workers').doc('w1').set({'id': 'w1', 'providerId': 'p1', 'regionId': 'old'});
      MyAppState.currentUser = User(id: 'p1', regionId: 'old');
      final ProfileController profile = ProfileController();
      profile.user.value = MyAppState.currentUser!;
      profile.savedRegionId.value = 'old';
      expect(profile.regionNoLongerOffered, isTrue);
      profile.selectedRegionId.value = 'cm';

      expect(await profile.saveRegion(), isTrue);

      expect(await field('users/p1', 'regionId'), 'cm');
      expect(await field('providers_services/s1', 'regionId'), 'cm');
      expect(await field('providers_workers/w1', 'regionId'), 'cm');
      expect(MyAppState.currentUser!.regionId, 'cm');
      expect(RegionService.providerRegionId, 'cm');
      expect(profile.regionNoLongerOffered, isFalse);
    });

    test('an edited service or worker takes the provider’s zone', () async {
      MyAppState.currentUser = User(id: 'p1', regionId: 'cm');
      await db.collection('providers_services').doc('s9').set({'id': 's9', 'author': 'p1', 'regionId': 'old'});
      await FireStoreUtils.firebaseAddOrUpdateProvider(ProviderServiceModel(id: 's9', author: 'p1', title: 'Cleaning'));
      expect(await field('providers_services/s9', 'regionId'), 'cm');
      expect(await field('providers_services/s9', 'title'), 'Cleaning');

      await db.collection('providers_workers').doc('w9').set({'id': 'w9', 'providerId': 'p1', 'regionId': 'old'});
      await FireStoreUtils.firebaseUpdateWorker(User(id: 'w9', providerId: 'p1', firstName: 'Wale'));
      expect(await field('providers_workers/w9', 'regionId'), 'cm');
    });

    test('without users.regionId, an edit keeps the region the admin set; a new worker still takes the resolved zone', () async {
      // No regionId on the account: the zone resolved from it is a guess.
      MyAppState.currentUser = User(id: 'p1', regionId: '');
      RegionService.providerRegionId = 'cm';
      await db.collection('providers_services').doc('s9').set({'id': 's9', 'author': 'p1', 'regionId': 'admin'});
      await FireStoreUtils.firebaseAddOrUpdateProvider(ProviderServiceModel(id: 's9', author: 'p1', title: 'Cleaning'));
      // fake_cloud_firestore 4.4 ignores SetOptions(mergeFields) and replaces
      // the document, so a missing regionId here proves the edit did not SEND
      // one: real Firestore then keeps the admin's value.
      expect(await field('providers_services/s9', 'regionId'), isNull);
      expect(await field('providers_services/s9', 'title'), 'Cleaning');

      await db.collection('providers_workers').doc('w9').set({'id': 'w9', 'providerId': 'p1', 'regionId': 'admin'});
      await FireStoreUtils.firebaseUpdateWorker(User(id: 'w9', providerId: 'p1', firstName: 'Wale'));
      // An update (spec F30): the admin's region is kept, not replaced.
      expect(await field('providers_workers/w9', 'regionId'), 'admin', reason: 'not sent');
      expect(await field('providers_workers/w9', 'firstName'), 'Wale');

      // Null regionId on the account: the same.
      MyAppState.currentUser = User(id: 'p1');
      await db.collection('providers_workers').doc('w9').set({'id': 'w9', 'providerId': 'p1', 'regionId': 'admin'});
      await FireStoreUtils.firebaseUpdateWorker(User(id: 'w9', providerId: 'p1', firstName: 'Wale'));
      expect(await field('providers_workers/w9', 'regionId'), 'admin', reason: 'not sent');

      // Creation is unchanged: the resolved zone is stamped.
      expect(await FireStoreUtils.firebaseCreateNewWorker(User(id: 'w10', providerId: 'p1', firstName: 'Ada')), isNull);
      expect(await field('providers_workers/w10', 'regionId'), 'cm');
    });
  });

  group('the wallet (§3.4)', () {
    // The provider's line as the website's server writes it: no `id` field.
    final Map<String, dynamic> subscriptionLine = {
      'user_id': 'p1',
      'amount': 18000,
      'isTopUp': true,
      'note': 'Subscription payment',
      'payment_method': 'mycoolpay',
      'transactionUser': 'provider',
      'serviceType': 'ondemand-service',
      'order_id': 'ps_abc',
      'payment_status': 'success',
      'date': Timestamp.fromDate(DateTime(2026, 11, 19, 10)),
    };
    final Map<String, dynamic> bookingLine = {
      'id': 'u1',
      'user_id': 'p1',
      'amount': 110,
      'isTopUp': true,
      'note': 'Booking Amount',
      'payment_method': 'Wallet',
      'transactionUser': 'provider',
      'serviceType': 'ondemand-service',
      'order_id': 'b1',
      'payment_status': 'success',
      'date': Timestamp.fromDate(DateTime(2026, 11, 18)),
    };

    test('the server’s subscription line is in the history, by its own name', () async {
      await db.collection('wallet').doc('psc_x_p').set(subscriptionLine);
      await db.collection('wallet').doc('u1').set(bookingLine);
      final List<TopupTranHistoryModel> rows = await FireStoreUtils.getTopUpTransaction('p1');
      expect(rows.map((r) => r.id), ['psc_x_p', 'u1']);
      expect(rows.first.isSubscriptionPayment, isTrue);
      expect(rows.first.amount, 18000);
      expect(rows.last.isSubscriptionPayment, isFalse);
      expect(WalletScreen.rowTitle(rows.first), 'Subscription payment');
      expect(WalletScreen.rowTitle(rows.last), 'Booking Amount');
      // A subscription's id as order_id is enough to tell it apart.
      expect(TopupTranHistoryModel.fromJson({...subscriptionLine, 'note': 'Other'}, docId: 'x').isSubscriptionPayment, isTrue);
    });

    test('its label is translated', () {
      Get.addTranslations({'en': enUS, 'fr': frFR});
      Get.locale = const Locale('fr');
      addTearDown(() => Get.locale = const Locale('en', 'US'));
      final TopupTranHistoryModel row = TopupTranHistoryModel.fromJson(subscriptionLine, docId: 'psc_x_p');
      expect(frFR['Subscription payment'], isNot('Subscription payment'));
      expect(WalletScreen.rowTitle(row), frFR['Subscription payment']);
    });

    test('its amount is shown in its subscription’s currency', () {
      MyAppState.currentUser = User(id: 'p1');
      final WalletController wallet = WalletController();
      wallet.subscriptionRegionIds['ps_abc'] = 'cm';
      expect(wallet.currencyForRow(TopupTranHistoryModel.fromJson(subscriptionLine, docId: 'psc_x_p'))?.symbol, 'FCFA');
    });
  });

  group('on screen', () {
    Widget host(Widget home) => ChangeNotifierProvider(
      create: (_) => DarkThemeProvider(),
      child: GetMaterialApp(
        debugShowCheckedModeBanner: false,
        theme: DsTheme.light(),
        translationsKeys: const {'en_US': enUS},
        locale: const Locale('en', 'US'),
        builder: EasyLoading.init(),
        home: home,
      ),
    );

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

    Future<void> sheetFor(WidgetTester tester, TopupTranHistoryModel row) async {
      late BuildContext context;
      await tester.pumpWidget(host(Scaffold(body: Builder(builder: (c) {
        context = c;
        return const SizedBox();
      }))));
      const WalletScreen().showTransactionDetails(topupTranHistory: row, context: context);
      await settle(tester);
    }

    testWidgets('a subscription line never offers to open a booking', (tester) async {
      await phone(tester);
      await sheetFor(
        tester,
        TopupTranHistoryModel.fromJson({
          'user_id': 'p1',
          'amount': 18000,
          'isTopUp': true,
          'note': 'Subscription payment',
          'payment_method': 'mycoolpay',
          'transactionUser': 'provider',
          'serviceType': 'ondemand-service',
          'order_id': 'ps_abc',
          'payment_status': 'success',
          'date': Timestamp.fromDate(DateTime(2026, 11, 19)),
        }, docId: 'psc_x_p'),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Subscription payment'), findsOneWidget);
      expect(find.text('VIEW BOOKING'), findsNothing);
    });

    testWidgets('a booking line still opens its booking', (tester) async {
      await phone(tester);
      await sheetFor(
        tester,
        TopupTranHistoryModel.fromJson({
          'id': 'u1',
          'user_id': 'p1',
          'amount': 110,
          'isTopUp': true,
          'note': 'Booking Amount',
          'payment_method': 'Wallet',
          'transactionUser': 'provider',
          'order_id': 'b1',
          'payment_status': 'success',
          'date': Timestamp.fromDate(DateTime(2026, 11, 18)),
        }),
      );
      expect(find.text('VIEW BOOKING'), findsOneWidget);
    });

    Future<void> seedScreen({String region = 'cm'}) async {
      final DateTime now = DateTime.now();
      await db.collection('users').doc('p1').set({'id': 'p1', 'regionId': region, 'section_id': 'sec1'});
      await db.collection('users').doc('c1').set({'firstName': 'Awa', 'lastName': 'Diallo'});
      await db.collection('provider_subscription_plans').doc('pl1').set(
        ProviderSubscriptionPlanModel(
          id: 'pl1',
          providerId: 'p1',
          regionId: 'cm',
          sectionId: 'sec1',
          title: 'Home cleaning',
          price: '20000',
          planPoints: ['2 visits a month'],
          createdAt: Timestamp.fromDate(now),
        ).toJson(),
      );
      await db.collection('provider_subscriptions').doc('ps_1').set({
        'id': 'ps_1',
        'planId': 'pl1',
        'providerId': 'p1',
        'customerId': 'c1',
        'plan': {'id': 'pl1', 'title': 'Home cleaning (as bought)', 'price': '20000', 'expiryDay': '30'},
        'startDate': Timestamp.fromDate(now.subtract(const Duration(days: 10))),
        'expiryDate': Timestamp.fromDate(now.add(const Duration(days: 20))),
        'status': 'active',
        'regionId': 'cm',
      });
      await db.collection('provider_subscriptions').doc('ps_2').set({
        'id': 'ps_2',
        'planId': 'pl1',
        'providerId': 'p1',
        'customerId': 'c2',
        'plan': {'id': 'pl1', 'title': 'Home cleaning (last year)', 'price': '15000', 'expiryDay': '30'},
        'startDate': Timestamp.fromDate(now.subtract(const Duration(days: 60))),
        'expiryDate': Timestamp.fromDate(now.subtract(const Duration(days: 30))),
        'status': 'active',
        'regionId': 'cm',
      });
      await db.collection('provider_subscription_payments').doc('psp_1').set({
        'id': 'psp_1',
        'providerId': 'p1',
        'customerId': 'c1',
        'planTitle': 'Home cleaning',
        'amount': 20000,
        'adminCommission': 2000,
        'providerEarning': 18000,
        'walletCredited': true,
        'payment_method': 'mycoolpay',
        'status': 'paid',
        'regionId': 'cm',
        'createdAt': Timestamp.fromDate(now),
      });
      MyAppState.currentUser = User(id: 'p1', regionId: region);
    }

    testWidgets('the three tabs: plans with their active subscribers, subscribers, payments', (tester) async {
      await phone(tester);
      await seedScreen();
      await tester.pumpWidget(host(const ProviderSubscriptionsScreen()));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Home cleaning'), findsOneWidget);
      expect(find.text('20000FCFA / Monthly'), findsOneWidget);
      expect(find.text('1 active subscriber'), findsOneWidget);
      expect(find.text('2 visits a month'), findsOneWidget);
      expect(find.text('Enabled'), findsOneWidget);
      expect(find.text('Choose your management zone'), findsNothing);

      await tester.tap(find.text('Subscribers'));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Awa Diallo'), findsOneWidget);
      expect(find.text('Unknown client'), findsOneWidget);
      expect(find.text('Home cleaning (as bought)'), findsOneWidget);
      expect(find.text('Active'), findsOneWidget);
      expect(find.text('Expired'), findsOneWidget);

      await tester.tap(find.text('Payments'));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('In wallet'), findsOneWidget);
      expect(find.text('18000FCFA'), findsOneWidget);
      expect(find.text('MyCoolPay'), findsOneWidget);
    });

    testWidgets('a provider whose zone is not offered is asked to choose one before creating a plan', (tester) async {
      await phone(tester);
      await seedScreen(region: 'old');
      await tester.pumpWidget(host(const ProviderSubscriptionsScreen()));
      await settle(tester);
      expect(find.text('Choose your management zone'), findsOneWidget);

      await tester.tap(find.text('Add plan'));
      await settle(tester);
      // The dialog asks too; nothing opens until the zone is chosen.
      expect(find.text('Choose your management zone'), findsNWidgets(2));
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(find.text('Choose your management zone'), findsOneWidget);
      expect((await db.collection('provider_subscription_plans').get()).docs, hasLength(1));
    });

    // 23 Dec 2026 (AVD, PS-Z3): the read-only phone field was checked as an
    // e-mail, so "Save" refused every provider with a phone number and the
    // new zone was never saved.
    testWidgets('the profile saves a new zone for a provider with a phone number: the read-only contact fields are not checked', (tester) async {
      await phone(tester);
      await db.collection('users').doc('p1').set({
        'id': 'p1',
        'firstName': 'Lina',
        'lastName': 'Ekane',
        'phoneNumber': '650114001',
        'email': '',
        'role': 'provider',
        'regionId': 'old',
      });
      await db.collection('providers_services').doc('s1').set({'id': 's1', 'author': 'p1', 'regionId': 'old'});
      MyAppState.currentUser = User(id: 'p1', regionId: 'old');
      await tester.pumpWidget(host(EditProfileScreen()));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Your management zone is no longer offered. Choose the zone you operate in.'), findsOneWidget);

      await tester.ensureVisible(find.text('Select the zone you operate in'));
      await settle(tester);
      await tester.tap(find.text('Select the zone you operate in'));
      await settle(tester);
      await tester.tap(find.text('Cameroun').last);
      await settle(tester);
      await tester.tap(find.text('Save'));
      await settle(tester);

      // "Please use a valid mail" (English: "Please use a valid email").
      expect(find.textContaining('Please use a valid'), findsNothing);
      expect(await field('users/p1', 'regionId'), 'cm');
      expect(await field('providers_services/s1', 'regionId'), 'cm');
      expect(await field('users/p1', 'phoneNumber'), '650114001');
      await tester.pump(const Duration(seconds: 4));
    });
  });
}
