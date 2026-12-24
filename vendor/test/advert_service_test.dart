// Client point #113 (.qa/specs/APP-SPEC-113-ADVERT-PAYMENT.md): the
// Firestore side of the store's adverts (lib/service/advert_service.dart)
// on fake_cloud_firestore: the owner's stores in every region, every advert
// of them, the price of the store's zone and region, the store's own writes
// (never paymentStatus, payment or priority), and Pay: through the server's
// API (23 Dec 2026), switched off until it exists; the app never writes a
// payment request and never touches a wallet.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vendor/controller/add_advertisement_controller.dart';
import 'package:vendor/app/add_advertisement_screen/advert_pay_screen.dart';
import 'package:vendor/app/add_advertisement_screen/advert_store_picker.dart';
import 'package:vendor/models/advertisement_model.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/service/advert_service.dart';
import 'package:vendor/utils/advert_payment_rules.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/region_service.dart';
import 'package:vendor/utils/transaction_guard.dart';

void main() {
  late FakeFirebaseFirestore db;
  final DateTime now = DateTime(2026, 12, 23, 12);

  Timestamp at(DateTime d) => Timestamp.fromDate(d);

  Future<void> seed() async {
    await db.doc('regions/yaounde').set({'id': 'yaounde', 'name': 'Yaoundé', 'currencyId': 'xaf'});
    await db.doc('regions/conakry').set({'id': 'conakry', 'name': 'Conakry', 'currencyId': 'gnf'});
    await db.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'symbol': 'FCFA', 'decimal_degits': 0, 'symbolAtRight': true});
    await db.doc('currencies/gnf').set({'id': 'gnf', 'code': 'GNF', 'symbol': 'FG', 'decimal_degits': 0, 'symbolAtRight': true});
    await db.doc('zone/zone_yaounde').set({'id': 'zone_yaounde', 'regionId': 'yaounde'});
    await db.doc('advertisement_prices/zone_yaounde').set({
      'zoneId': 'zone_yaounde',
      'zoneName': 'Yaoundé',
      'prices': {'yaounde': 2000},
    });
    await db.doc('vendors/s_b').set({'id': 's_b', 'title': 'Bravo Shop', 'author': 'owner1', 'zoneId': 'zone_yaounde', 'regionId': 'yaounde', 'wallet_amount': 50000});
    // No regionId: the zone's region.
    await db.doc('vendors/s_a').set({'id': 's_a', 'title': 'alpha Shop', 'author': 'owner1', 'zoneId': 'zone_yaounde'});
    await db.doc('vendors/s_gn').set({'id': 's_gn', 'title': 'Conakry Shop', 'author': 'owner1', 'zoneId': 'zone_conakry', 'regionId': 'conakry'});
    await db.doc('vendors/s_gone').set({'id': 's_gone', 'title': 'Gone', 'author': 'owner1', 'ownerDeleted': true});
    await db.doc('vendors/s_other').set({'id': 's_other', 'title': 'Other', 'author': 'owner2'});
  }

  Map<String, dynamic> advert(String id, String store, {String status = 'approved', bool paid = false, DateTime? created}) => {
        'id': id,
        'vendorId': store,
        'title': id,
        'status': status,
        'priority': 'N/A',
        'paymentStatus': paid,
        'startDate': at(DateTime(2026, 12, 24)),
        'endDate': at(DateTime(2027, 1, 2, 23, 59, 59)),
        'createdAt': at(created ?? DateTime(2026, 12, 1)),
      };

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AttemptIds.reset();
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    AdvertService.db = () => db;
    AdvertService.uid = () => 'owner1';
    TransactionGuard.uid = () => 'owner1';
    TransactionGuard.now = () => now;
    await seed();
    await RegionService.ensureLoaded(force: true);
  });

  group('stores (spec 4 item 0)', () {
    test("an owner's stores in every region, by name, without a deleted owner's", () async {
      final List<VendorModel> list = await AdvertService.stores(UserModel(id: 'owner1', role: 'vendor', vendorID: 's_b'));
      expect(list.map((s) => s.id), ['s_a', 's_b', 's_gn']);
      expect(AdvertService.storeLabel(list[1]), 'Bravo Shop · Yaoundé');
      expect(AdvertService.storeLabel(list[2]), 'Conakry Shop · Conakry');
      expect(AdvertService.storeLabel(list[0]), 'alpha Shop');
    });

    test('an employee: only their store', () async {
      final List<VendorModel> list = await AdvertService.stores(UserModel(id: 'emp1', role: 'employee', vendorID: 's_b'));
      expect(list.map((s) => s.id), ['s_b']);
    });

    test('the search finds a store by name or region', () {
      final List<VendorModel> stores = [VendorModel(id: 'a', title: 'Alpha', regionId: 'yaounde'), VendorModel(id: 'b', title: 'Bravo', regionId: 'conakry')];
      expect(AdvertStorePickerSheet.matching(stores, 'conak').map((s) => s.id), ['b']);
      expect(AdvertStorePickerSheet.matching(stores, ' ALP').map((s) => s.id), ['a']);
      expect(AdvertStorePickerSheet.matching(stores, ''), stores);
    });

    test('Create: nothing chosen in advance (one store, a copy); an employee keeps theirs; Edit keeps the advert\'s', () {
      expect(AddAdvertisementController.initialStoreId(employee: false, ownStoreId: 's_b', edit: false, advertStoreId: 's_b'), '');
      expect(AddAdvertisementController.initialStoreId(employee: true, ownStoreId: 's_b', edit: false), 's_b');
      expect(AddAdvertisementController.initialStoreId(employee: false, ownStoreId: 's_b', edit: true, advertStoreId: 's_a'), 's_a');
    });

    test('saving without a store: "Please select the store." first', () {
      final AddAdvertisementController c = AddAdvertisementController();
      c.advertisementTitleController.value.text = 'Title';
      expect(c.formProblem(), 'Please select the store.');
      c.selectedStoreId.value = 's_b';
      expect(c.formProblem(), 'Please enter description');
    });
  });

  test('every advert of the stores, whatever its status, the newest first (spec 4 item 0b)', () async {
    await db.doc('advertisements/a1').set(advert('a1', 's_a', status: 'pending', created: DateTime(2026, 12, 2)));
    await db.doc('advertisements/a2').set(advert('a2', 's_b', status: 'canceled', created: DateTime(2026, 12, 5)));
    await db.doc('advertisements/a3').set(advert('a3', 's_b', status: 'updated', created: DateTime(2026, 12, 3)));
    await db.doc('advertisements/a4').set(advert('a4', 's_other', created: DateTime(2026, 12, 9)));
    final List<AdvertisementModel> list = await AdvertService.advertsOf(['s_a', 's_b']);
    expect(list.map((a) => a.id), ['a2', 'a3', 'a1']);
    expect((await AdvertService.advertsOf(['s_b'])).map((a) => a.id), ['a2', 'a3']);
    expect(await AdvertService.advertsOf(const []), isEmpty);
  });

  group("the store's writes", () {
    test('a new advert is pending, priority N/A, unpaid, for the chosen store', () {
      final Map<String, dynamic> d = AdvertService.newAdvert('ad9', 's_a', {'title': 'T', 'paymentStatus': true, 'priority': '1', 'status': 'approved'});
      expect(d['vendorId'], 's_a');
      expect(d['status'], 'pending');
      expect(d['priority'], 'N/A');
      expect(d['paymentStatus'], false);
      expect(d.containsKey('payment'), isFalse);
    });

    test('an edit never writes paymentStatus, payment or priority; a paid advert keeps its store', () {
      final AdvertisementModel paid = AdvertisementModel.fromJson(advert('a1', 's_b', paid: true));
      final Map<String, dynamic> e = AdvertService.editedAdvert(paid, 's_a', {'title': 'New', 'paymentStatus': false, 'payment': null, 'priority': '1'});
      expect(e['vendorId'], 's_b');
      expect(e['status'], 'updated');
      expect(e['title'], 'New');
      for (final String k in ['paymentStatus', 'payment', 'priority', 'createdAt']) {
        expect(e.containsKey(k), isFalse, reason: k);
      }
      final AdvertisementModel waiting = AdvertisementModel.fromJson(advert('a2', 's_b', status: 'pending'));
      final Map<String, dynamic> w = AdvertService.editedAdvert(waiting, 's_a', {'title': 'T'});
      expect((w['vendorId'], w['status']), ('s_a', 'pending'));
    });

    test('pause and resume write only isPaused, pauseNote and the time: the payment stays', () async {
      await db.doc('advertisements/a1').set({
        ...advert('a1', 's_b', paid: true),
        'payment': {'amount': 20000},
      });
      await AdvertService.setPaused('a1', paused: true, note: 'Holidays');
      Map<String, dynamic> d = (await db.doc('advertisements/a1').get()).data()!;
      expect((d['isPaused'], d['pauseNote'], d['paymentStatus']), (true, 'Holidays', true));
      expect(d['payment'], {'amount': 20000});
      await AdvertService.setPaused('a1', paused: false, note: 'x');
      d = (await db.doc('advertisements/a1').get()).data()!;
      expect((d['isPaused'], d['pauseNote']), (false, ''));
    });
  });

  group('price (spec 3.2)', () {
    test("the zone's price for the store's region, in its currency", () async {
      final AdvertisementModel ad = AdvertisementModel.fromJson(advert('a1', 's_b'));
      final VendorModel store = VendorModel.fromJson((await db.doc('vendors/s_b').get()).data()!);
      final AdvertQuote? q = await AdvertService.quote(ad, store);
      expect((q!.days, q.pricePerDay, q.total, q.currency, q.zoneId, q.regionId), (10, 2000, 20000, 'XAF', 'zone_yaounde', 'yaounde'));
    });

    test("a store without regionId: its zone's region", () async {
      final AdvertQuote? q = await AdvertService.quote(AdvertisementModel.fromJson(advert('a1', 's_a')), VendorModel.fromJson((await db.doc('vendors/s_a').get()).data()!));
      expect(q?.regionId, 'yaounde');
    });

    test('no price for the zone: none (cannot be paid online)', () async {
      final AdvertQuote? q = await AdvertService.quote(AdvertisementModel.fromJson(advert('a1', 's_gn')), VendorModel.fromJson((await db.doc('vendors/s_gn').get()).data()!));
      expect(q, isNull);
    });

    test('the methods read from settings; the store wallet', () async {
      await db.doc('settings/walletSettings').set({'isEnabled': true});
      await db.doc('settings/mycoolpay_settings').set({'isEnabled': true});
      final Map<String, Map<String, dynamic>?> s = await AdvertService.paySettings();
      expect(s['wallet'], {'isEnabled': true});
      expect(s['mycoolpay'], {'isEnabled': true});
      expect(s['stripe'], isNull);
      expect(await AdvertService.storeBalance('s_b'), 50000);
    });
  });

  group('Pay (23 Dec 2026: through the server API, off until it exists)', () {
    late AdvertisementModel ad;
    late VendorModel store;
    late AdvertQuote q;
    late List<(String?, String)> started;

    void reset() {
      AdvertPay.available = false;
      AdvertPay.methods = AdvertPay.appMethods;
      AdvertPay.start = AdvertPay.notWired;
    }

    setUp(() async {
      reset();
      started = [];
      await db.doc('settings/walletSettings').set({'isEnabled': true});
      await db.doc('settings/mycoolpay_settings').set({'isEnabled': true});
      await db.doc('advertisements/a1').set(advert('a1', 's_b'));
      ad = AdvertisementModel.fromJson(advert('a1', 's_b'));
      store = VendorModel.fromJson((await db.doc('vendors/s_b').get()).data()!);
      q = (await AdvertService.quote(ad, store))!;
      AdvertPay.start = ({required AdvertisementModel ad, required String method}) async {
        started.add((ad.id, method));
        // The server's answer (it wrote the request and the payment).
        return {'checkout': {'status': 'paying'}};
      };
    });
    tearDown(reset);

    Future<void> tapPay(WidgetTester tester) async {
      await tester.pumpWidget(GetMaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(onPressed: () => showAdvertPaySheet(context, ad: ad, store: store, quote: q), child: const Text('Pay')),
          ),
        ),
      ));
      await tester.tap(find.text('Pay'));
      await tester.pumpAndSettle();
    }

    Future<void> nothingWritten(WidgetTester tester) async {
      await tester.runAsync(() async {
        expect((await db.collection(AdvertCheckouts.collection).get()).docs, isEmpty, reason: 'no payment request');
        expect((await db.collection('wallet').get()).docs, isEmpty, reason: 'no wallet line');
        expect(await AdvertService.storeBalance('s_b'), 50000, reason: 'the store wallet is unchanged');
        final Map<String, dynamic> a1 = (await db.doc('advertisements/a1').get()).data()!;
        expect((a1['paymentStatus'], a1.containsKey('payment'), a1['status']), (false, false, 'approved'));
      });
    }

    test('off by default; its hooks not wired', () async {
      expect(AdvertPay.available, isFalse);
      reset();
      expect(await AdvertPay.methods(ad: ad), isNull);
      await expectLater(AdvertPay.start(ad: ad, method: 'wallet'), throwsUnsupportedError);
    });

    testWidgets('off: Pay shows the price and "coming soon"; nothing is written, the store wallet is unchanged', (tester) async {
      await tapPay(tester);
      expect(find.text(AdvertPay.comingSoon), findsOneWidget);
      expect(find.textContaining('10 days × '), findsOneWidget);
      expect(find.byKey(const ValueKey('advert-pay-go')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('advert-pay-done')));
      await tester.pumpAndSettle();
      expect(started, isEmpty);
      await nothingWritten(tester);
    });

    testWidgets('on: the hook gets the advert and the method; the app itself writes nothing', (tester) async {
      AdvertPay.available = true;
      await tapPay(tester);
      expect(find.text(AdvertPay.comingSoon), findsNothing);
      // The store panel's methods: the wallet (it covers 20 000) first.
      expect(find.byKey(const ValueKey('advert-pay-method-wallet')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('advert-pay-method-mycoolpay')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('advert-pay-go')));
      await tester.pumpAndSettle();
      expect(started, [('a1', 'mycoolpay')]);
      await nothingWritten(tester);
    });
  });
}
