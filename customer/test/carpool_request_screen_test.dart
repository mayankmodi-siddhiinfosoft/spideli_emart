import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/carpool_model.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/region_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/screen_ui/carpool/carpool_request_form_screen.dart';
import 'package:customer/screen_ui/carpool/carpool_request_screen.dart';
import 'package:customer/screen_ui/carpool/carpool_widgets.dart';
import 'package:customer/service/carpool_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/carpool_rules.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Shipping requests and offers (APP-SPEC-CARPOOL-PARCELS-QUISHIBA-5 3.4.2 -
/// 3.4.6): the request's page for its sender (the offers, "Accept and pay",
/// the receiver, closing it) and for a traveller (no receiver; an offer with
/// one of their rides, its price checked against the item type's limits ×
/// the quantity; withdrawing it; no ride; documents not approved); the
/// request form (the region locked with its dial code; no region; parcels
/// off; a problem shown on posting).
void main() {
  late FakeFirebaseFirestore db;
  final DateTime now = DateTime(2026, 12, 10, 9, 0);
  const Map<String, dynamic> douala = {'name': 'Douala', 'address': 'Douala, Cameroon', 'latitude': 4.0511, 'longitude': 9.7679};
  const Map<String, dynamic> buea = {'name': 'Buéa', 'address': 'Buéa, Cameroon', 'latitude': 4.1527, 'longitude': 9.241};

  Map<String, dynamic> requestDoc({String status = 'open'}) => {
    'id': 'cpr_req',
    'senderId': 'alice',
    'sectionId': 'sec_cp',
    'regionId': 'qa_douala',
    'currency': 'XAF',
    'from': douala,
    'to': buea,
    'dateFrom': Timestamp.fromDate(DateTime(2026, 12, 10)),
    'dateTo': Timestamp.fromDate(DateTime(2026, 12, 15, 23, 59, 59)),
    'categoryId': 'cpit_phone',
    'categoryTitle': 'Phones',
    'categoryIcon': 'fa-mobile',
    'unit': 'item',
    'quantity': 3,
    'contents': 'Three phones in their boxes',
    'receiver': {'name': 'Joseph', 'phone': '+237 690000000'},
    'budget': 9000,
    'status': status,
    'source': 'app',
    'createdAt': Timestamp.fromDate(now.subtract(const Duration(days: 1))),
  };

  Map<String, dynamic> rideDoc(String id, {String driver = 'bob'}) => {
    'id': id,
    'driverId': driver,
    'sectionId': 'sec_cp',
    'regionId': 'qa_douala',
    'currency': 'XAF',
    'from': douala,
    'stopOvers': [],
    'to': buea,
    'legs': [
      {'from': douala, 'to': buea, 'distanceKm': 72, 'price': 2000},
    ],
    'pricePerSeat': 2000,
    'departureAt': Timestamp.fromDate(now.add(const Duration(days: 2))),
    'totalSeats': 3,
    'bookedSeats': 0,
    'vehicle': {'makeName': 'Toyota', 'modelName': 'Corolla', 'plateNumber': 'LT 245 AB', 'color': 'Grey', 'seats': 5},
    'status': 'published',
  };

  Map<String, dynamic> offerDoc(String id, {String traveller = 'bob', num price = 9000, String status = 'pending', String note = ''}) => {
    'id': id,
    'requestId': 'cpr_req',
    'travellerId': traveller,
    'rideId': 'cpr_$traveller',
    'price': price,
    'currency': 'XAF',
    'note': note,
    'status': status,
    'source': 'app',
    'createdAt': Timestamp.fromDate(now.subtract(const Duration(hours: 2))),
  };

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    CarpoolService.uidSource = () => 'alice';
    CarpoolService.now = () => now;
    CarpoolService.regionsSource = () => const ['qa_douala'];
    CarpoolService.routeSource = (_) async => null;
    CarpoolService.clearCaches();
    CpRouteMap.enabled = false;
    NetworkMonitor.probe = () async => true;
    TransactionGuard.reset();
    EasyLoading.instance.animationDuration = Duration.zero;
    await db.doc('sections/sec_cp').set({
      'regionIds': ['qa_douala'],
      'carpoolSettings': {
        'parcel': {'enabled': true},
      },
    });
    await db.doc('carpool_item_types/cpit_phone').set({
      'title': 'Phones',
      'icon': 'fa-mobile',
      'unit': 'item',
      'publish': true,
      'order': 1,
      'priceLimits': {
        'qa_douala': {'min': 1000, 'max': 5000},
      },
    });
    await db.doc('carpool_parcel_requests/cpr_req').set(requestDoc());
    await db.doc('users/alice').set({
      'firstName': 'Alice',
      'regionIds': ['qa_douala'],
    });
    await db.doc('users/bob').set({'firstName': 'Bob', 'carpoolDocumentVerify': true});
    await db.doc('users/carol').set({'firstName': 'Carol', 'carpoolDocumentVerify': true});
    await db.doc('carpool_rides/cpr_bob').set(rideDoc('cpr_bob'));
    await db.doc('carpool_rides/cpr_carol').set(rideDoc('cpr_carol', driver: 'carol'));
  });

  Future<void> frames(WidgetTester tester, [int n = 10]) async {
    for (int i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(Get.reset);
    await tester.pumpWidget(GetMaterialApp(theme: DsTheme.light(), translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), builder: EasyLoading.init(), home: home));
    await frames(tester);
  }

  Future<void> toastEnds(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2500)));
    await frames(tester, 5);
  }

  // Scrolls a widget laid out below the screen into view, then taps it.
  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key), skipOffstage: false));
    await frames(tester, 2);
    await tester.tap(find.byKey(Key(key)));
  }

  testWidgets('the sender: the receiver, the offers with "Accept and pay", a withdrawn one hidden; closing the request', (tester) async {
    await db.doc('carpool_parcel_offers/cpo_bob').set(offerDoc('cpo_bob', note: 'At the bus station'));
    await db.doc('carpool_parcel_offers/cpo_carol').set(offerDoc('cpo_carol', traveller: 'carol', price: 8000));
    await db.doc('carpool_parcel_offers/cpo_gone').set(offerDoc('cpo_gone', traveller: 'carol', price: 7000, status: 'withdrawn'));
    await open(tester, const CarpoolRequestScreen(requestId: 'cpr_req'));

    expect(find.descendant(of: find.byKey(const Key('cp_request_state')), matching: find.text('Open')), findsOneWidget);
    expect(find.text('Douala → Buéa'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('cp_request_item')), matching: find.text('Phones · 3 item(s)', findRichText: true)), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('cp_request_receiver')), matching: find.text('Joseph · +237 690000000')), findsOneWidget);
    expect(find.text('Posted 1 day ago'), findsOneWidget);
    expect(find.byKey(const Key('cp_offer_form'), skipOffstage: false), findsNothing, reason: 'no offer on one\'s own request');

    // The cheaper first; the withdrawn one is not shown.
    final List<Key> cards = [
      for (final Element e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('cp_offer_cpo_'), skipOffstage: false).evaluate()) e.widget.key!,
    ];
    expect(cards, [const Key('cp_offer_cpo_carol'), const Key('cp_offer_cpo_bob')]);
    expect(find.byKey(const Key('cp_offer_accept_cpo_bob'), skipOffstage: false), findsOneWidget);
    expect(find.byKey(const Key('cp_offer_accept_cpo_carol'), skipOffstage: false), findsOneWidget);
    expect(find.text('At the bus station', skipOffstage: false), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('cp_offer_state_cpo_bob'), skipOffstage: false), matching: find.text('New offer', skipOffstage: false)), findsOneWidget);

    await tapKey(tester, 'cp_request_close');
    await frames(tester, 5);
    expect(find.text('Close this request?'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(DsDialog), matching: find.text('Close my request')));
    await frames(tester, 8);
    final Map<String, dynamic> r = (await db.doc('carpool_parcel_requests/cpr_req').get()).data()!;
    expect([r['status'], r['cancelledBy']], ['cancelled', 'sender']);
    expect(find.text('Your request is closed.'), findsOneWidget);
    await toastEnds(tester);
    expect(find.descendant(of: find.byKey(const Key('cp_request_state')), matching: find.text('Closed')), findsOneWidget);
    expect(find.byKey(const Key('cp_request_close')), findsNothing);
    expect(find.byKey(const Key('cp_offer_accept_cpo_bob'), skipOffstage: false), findsNothing, reason: 'a closed request takes no payment');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the sender: once the server accepted an offer, the others are not chosen and the parcel is in My trips', (tester) async {
    await db.doc('carpool_parcel_requests/cpr_req').update({'status': 'accepted', 'acceptedOfferId': 'cpo_bob', 'bookingId': 'cpb_9'});
    await db.doc('carpool_parcel_offers/cpo_bob').set(offerDoc('cpo_bob', status: 'accepted'));
    await db.doc('carpool_parcel_offers/cpo_carol').set(offerDoc('cpo_carol', traveller: 'carol', price: 8000, status: 'declined'));
    await open(tester, const CarpoolRequestScreen(requestId: 'cpr_req'));
    expect(find.descendant(of: find.byKey(const Key('cp_request_state')), matching: find.text('Offer accepted')), findsOneWidget);
    expect(find.byKey(const Key('cp_request_accepted'), skipOffstage: false), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('cp_offer_state_cpo_bob'), skipOffstage: false), matching: find.text('Accepted', skipOffstage: false)), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('cp_offer_state_cpo_carol'), skipOffstage: false), matching: find.text('Not chosen', skipOffstage: false)), findsOneWidget);
    expect(find.byKey(const Key('cp_offer_accept_cpo_bob'), skipOffstage: false), findsNothing);
    expect(find.byKey(const Key('cp_request_close')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a traveller: no receiver; an offer with their ride, refused outside 3,000 - 15,000, sent at 9,000; withdrawing it', (tester) async {
    CarpoolService.uidSource = () => 'bob';
    await open(tester, const CarpoolRequestScreen(requestId: 'cpr_req'));
    expect(find.byKey(const Key('cp_request_receiver')), findsNothing, reason: 'the receiver is the sender\'s to know');
    expect(find.byKey(const Key('cp_request_close')), findsNothing);
    expect(find.byKey(const Key('cp_offer_form'), skipOffstage: false), findsOneWidget);
    expect(find.text('Your price for 3 item(s)', skipOffstage: false), findsOneWidget);
    expect(find.textContaining('for this parcel', skipOffstage: false), findsOneWidget, reason: 'the allowed range shown');
    final Finder price = find.descendant(of: find.byKey(const Key('cp_offer_price'), skipOffstage: false), matching: find.byType(EditableText, skipOffstage: false));

    await tester.enterText(price, '22000');
    await tapKey(tester, 'cp_offer_send');
    await frames(tester, 5);
    expect(find.descendant(of: find.byKey(const Key('cp_request_problem'), skipOffstage: false), matching: find.textContaining('your price must be between', skipOffstage: false)), findsOneWidget);
    expect((await db.collection('carpool_parcel_offers').get()).docs, isEmpty);
    await toastEnds(tester);

    await tester.enterText(price, '9000');
    await tester.enterText(find.descendant(of: find.byKey(const Key('cp_offer_note'), skipOffstage: false), matching: find.byType(EditableText, skipOffstage: false)), 'At the bus station');
    await tapKey(tester, 'cp_offer_send');
    await frames(tester, 8);
    final offers = (await db.collection('carpool_parcel_offers').get()).docs;
    expect(offers, hasLength(1));
    expect([offers.single['rideId'], offers.single['price'], offers.single['note'], offers.single['status']], ['cpr_bob', 9000, 'At the bus station', 'pending']);
    expect(find.text('Your offer is sent. The sender accepts it by paying it.'), findsOneWidget);
    await toastEnds(tester);
    expect(find.byKey(const Key('cp_request_problem'), skipOffstage: false), findsNothing);
    final String id = offers.single.id;
    expect(find.byKey(Key('cp_offer_$id'), skipOffstage: false), findsOneWidget);
    expect(find.descendant(of: find.byKey(Key('cp_offer_state_$id'), skipOffstage: false), matching: find.text('Waiting for the sender', skipOffstage: false)), findsOneWidget);

    await tapKey(tester, 'cp_offer_withdraw_$id');
    await frames(tester, 5);
    await tester.tap(find.descendant(of: find.byType(DsDialog), matching: find.text('Withdraw')));
    await frames(tester, 8);
    expect((await db.doc('carpool_parcel_offers/$id').get()).data()!['status'], 'withdrawn');
    await toastEnds(tester);
    expect(find.byKey(Key('cp_offer_withdraw_$id'), skipOffstage: false), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a traveller without a ride is asked to publish one; with documents not approved, to open their profile', (tester) async {
    CarpoolService.uidSource = () => 'dan';
    await db.doc('users/dan').set({'firstName': 'Dan', 'carpoolDocumentVerify': true});
    await open(tester, const CarpoolRequestScreen(requestId: 'cpr_req'));
    expect(find.byKey(const Key('cp_offer_no_ride'), skipOffstage: false), findsOneWidget);
    expect(find.byKey(const Key('cp_offer_publish'), skipOffstage: false), findsOneWidget);
    expect(find.byKey(const Key('cp_offer_send'), skipOffstage: false), findsNothing);
    await db.doc('users/dan').update({'carpoolDocumentVerify': false});
    await frames(tester, 3);
    expect(find.byKey(const Key('cp_offer_profile'), skipOffstage: false), findsOneWidget);
    expect(find.byKey(const Key('cp_offer_no_ride'), skipOffstage: false), findsNothing);

    // A closed request takes no offer.
    await db.doc('carpool_parcel_requests/cpr_req').update({'status': 'cancelled', 'cancelledBy': 'admin', 'cancelReason': 'Forbidden contents'});
    await frames(tester, 3);
    expect(find.byKey(const Key('cp_request_closed'), skipOffstage: false), findsOneWidget);
    expect(find.byKey(const Key('cp_offer_form'), skipOffstage: false), findsNothing);
    expect(find.descendant(of: find.byKey(const Key('cp_request_state')), matching: find.text('Closed by Spideli')), findsOneWidget);
    expect(find.text('Forbidden contents', skipOffstage: false), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('the request form', () {
    setUp(() async {
      await db.doc('regions/qa_douala').set({'name': 'Douala', 'countryCode': 'CM', 'currencyId': 'xaf', 'publish': true});
      await db.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'symbol': 'FCFA', 'decimal_degits': 0, 'isActive': true});
    });

    testWidgets('the region locked with its dial code; a problem shown on posting; nothing written', (tester) async {
      await tester.runAsync(() => RegionService.ensureLoaded(force: true));
      await open(tester, CarpoolRequestFormScreen(section: SectionModel(id: 'sec_cp')));
      expect(find.descendant(of: find.byKey(const Key('cp_request_region')), matching: find.text('Douala')), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const Key('cp_request_dial_code'), skipOffstage: false)).data, '+237', reason: 'the region\'s country, fixed');
      expect(find.byKey(const Key('cp_request_quantity'), skipOffstage: false), findsNothing, reason: 'the item type first');
      await tapKey(tester, 'cp_request_post');
      await frames(tester, 5);
      expect(find.descendant(of: find.byKey(const Key('cp_request_problem'), skipOffstage: false), matching: find.text('Choose where the parcel leaves from.', skipOffstage: false)), findsOneWidget);
      expect((await db.collection('carpool_parcel_requests').get()).docs, hasLength(1), reason: 'only the one seeded');
      await toastEnds(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the receiver phone reads left to right with the dial code on its left, in Arabic too (found on the AVD, 10 Dec 2026)', (tester) async {
      // On the Arabic page the field showed "690112233  237+": the code on
      // the right, its "+" moved behind the digits.
      await tester.runAsync(() => RegionService.ensureLoaded(force: true));
      for (final TextDirection page in [TextDirection.ltr, TextDirection.rtl]) {
        await open(tester, Directionality(textDirection: page, child: CarpoolRequestFormScreen(section: SectionModel(id: 'sec_cp'))));
        final Finder field = find.byKey(const Key('cp_request_receiver_phone'), skipOffstage: false);
        await tester.ensureVisible(field);
        await frames(tester, 2);
        final Finder input = find.descendant(of: field, matching: find.byType(EditableText));
        expect(tester.widget<EditableText>(input).textDirection, TextDirection.ltr, reason: '$page: the digits typed left to right');
        final Finder dial = find.byKey(const Key('cp_request_dial_code'));
        expect(tester.widget<Text>(dial).textDirection, TextDirection.ltr, reason: '$page: "+237", not "237+"');
        expect(tester.getRect(dial).right, lessThanOrEqualTo(tester.getRect(input).left), reason: '$page: the code on the left of the digits');
        expect(tester.getRect(dial).left, lessThan(tester.getRect(field).center.dx), reason: '$page: at the field\'s left edge');
        // What the sender writes in French reads left to right on either page.
        final Finder contents = find.descendant(of: find.byKey(const Key('cp_request_contents'), skipOffstage: false), matching: find.byType(EditableText));
        await tester.ensureVisible(contents);
        await tester.enterText(contents, 'Une tablette dans sa boîte.');
        await tester.pump();
        expect(tester.widget<EditableText>(contents).textDirection, TextDirection.ltr, reason: '$page: French contents left to right');
        await toastEnds(tester);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('no region of the customer in the section: not offered there; parcels off: not offered in the section', (tester) async {
      await tester.runAsync(() => RegionService.ensureLoaded(force: true));
      await db.doc('users/alice').set({
        'firstName': 'Alice',
        'regionIds': ['qa_lagos'],
      });
      await open(tester, CarpoolRequestFormScreen(section: SectionModel(id: 'sec_cp')));
      expect(find.byKey(const Key('cp_request_no_region')), findsOneWidget);
      expect(find.text(CpRules.noRegionKey), findsOneWidget);
      expect(find.byKey(const Key('cp_request_post')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await frames(tester, 2);

      await db.doc('sections/sec_cp').set({
        'regionIds': ['qa_douala'],
        'carpoolSettings': {
          'parcel': {'enabled': false},
        },
      });
      await open(tester, CarpoolRequestFormScreen(section: SectionModel(id: 'sec_cp')));
      expect(find.byKey(const Key('cp_request_no_parcels')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  test('a problem\'s text: an item type\'s name and its limits filled in', () {
    Get.addTranslations(const {'en_US': enUS});
    Get.locale = const Locale('en', 'US');
    expect(cpProblemText(const CpProblem("@name: the price must be between @min and @max.", name: 'Phones', min: 1000, max: 5000)), 'Phones: the price must be between 1000 and 5000.');
    expect(cpProblemText(const CpProblem("@name: enter the room you offer.", name: 'Rice')), 'Rice: enter the room you offer.');
    Get.reset();
  });

  test('a price refusal shows the prices with the currency, as the hint does (23 Dec 2026: "entre 400 et 2000")', () {
    Get.addTranslations(const {'en_US': enUS, 'fr_FR': frFR});
    Get.locale = const Locale('fr', 'FR');
    RegionService.seedForTest(
      regions: [RegionModel(id: 'qa_douala', name: 'Douala', countryCode: 'CM', currencyId: 'xaf')],
      currencies: {'xaf': CurrencyModel(id: 'xaf', code: 'XAF', symbol: 'FCFA', decimal: 0, symbolatright: true)},
    );
    addTearDown(() {
      RegionService.seedForTest();
      Get.reset();
    });
    const CpItemType documents = CpItemType(id: 'cpit_doc', title: 'Documents', publish: true, priceLimits: {'qa_douala': (min: 400, max: 2000)});
    final CpProblem? p = CpRules.parcelOffersProblem(
      [const CpParcelLine(categoryId: 'cpit_doc', price: 2500, quantity: 1)],
      types: {'cpit_doc': documents},
      settings: const CpParcelSettings(enabled: true),
      regionId: 'qa_douala',
      currency: 'XAF',
    );
    expect(p, const CpProblem("@name: the price must be between @min and @max.", name: 'Documents', min: 400, max: 2000));
    final String hint = 'Allowed: from @min to @max'.trParams({'min': cpMoney(400, regionId: 'qa_douala', currency: 'XAF'), 'max': cpMoney(2000, regionId: 'qa_douala', currency: 'XAF')});
    final String text = cpProblemText(p!);
    expect(text, 'Documents : le prix doit être entre ${cpMoney(400, regionId: 'qa_douala', currency: 'XAF')} et ${cpMoney(2000, regionId: 'qa_douala', currency: 'XAF')}.');
    expect(text, contains('FCFA'));
    expect(hint, contains(cpMoney(2000, regionId: 'qa_douala', currency: 'XAF')));
  });
}
