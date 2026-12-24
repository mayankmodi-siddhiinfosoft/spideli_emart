import 'dart:io';
import 'dart:math' show min;

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/carpool/carpool_home_screen.dart';
import 'package:customer/screen_ui/carpool/carpool_request_form_screen.dart';
import 'package:customer/screen_ui/carpool/carpool_widgets.dart';
import 'package:customer/service/carpool_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/app_them_data.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/carpool_rules.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:get/get.dart';

/// The Carpool home (client point 70, 16 Dec 2026): passenger carpooling and
/// parcel carpooling told apart at a glance. Two service cards (icon, colour,
/// what it is; the chosen one filled and checked), How it works for the
/// chosen service, Trips | Shipping requests as light underline tabs, one
/// action per service in a bar at the bottom and nothing floating, empty
/// lists that do not repeat that action; parcels off, no region, a guest and
/// the first load; right to left and a 320 dp screen at 1.3x text.
void main() {
  late FakeFirebaseFirestore db;
  final DateTime now = DateTime(2026, 12, 10, 9, 0);
  const Map<String, dynamic> douala = {'name': 'Douala', 'address': 'Douala, Cameroon', 'latitude': 4.0511, 'longitude': 9.7679};
  const Map<String, dynamic> buea = {'name': 'Buéa', 'address': 'Buéa, Cameroon', 'latitude': 4.1527, 'longitude': 9.241};
  // The live Carpool section's pink.
  const Color livePink = Color(0xFFE91E63);
  final Color appColor = AppThemeData.primary300;
  UserModel? userBefore;

  Map<String, dynamic> rideDoc({bool parcels = true, int seats = 3}) => {
    'id': 'cpr_bob',
    'driverId': 'bob',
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
    'totalSeats': seats,
    'bookedSeats': 0,
    'vehicle': {'makeName': 'Toyota', 'modelName': 'Corolla', 'plateNumber': 'LT 245 AB', 'color': 'Grey', 'seats': 5},
    if (parcels)
      'parcelOffers': [
        {'categoryId': 'cpit_phone', 'price': 2000, 'quantity': 5},
      ],
    'status': 'published',
  };

  Map<String, dynamic> requestDoc() => {
    'id': 'cpr_req',
    'senderId': 'carol',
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
    'budget': 9000,
    'status': 'open',
    'source': 'app',
    'createdAt': Timestamp.fromDate(now.subtract(const Duration(days: 1))),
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
    AppThemeData.primary300 = livePink;
    userBefore = Constant.userModel;
    Constant.userModel = UserModel(id: 'alice', firstName: 'Alice');
    await db.doc('sections/sec_cp').set({
      'regionIds': ['qa_douala'],
      'carpoolSettings': {
        'parcel': {'enabled': true},
      },
    });
    await db.doc('regions/qa_douala').set({'name': 'Douala', 'countryCode': 'CM', 'currencyId': 'xaf', 'publish': true});
    await db.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'symbol': 'FCFA', 'decimal_degits': 0, 'isActive': true});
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
    await db.doc('users/alice').set({
      'firstName': 'Alice',
      'regionIds': ['qa_douala'],
    });
    await db.doc('users/bob').set({'firstName': 'Bob', 'carpoolDocumentVerify': true});
    await db.doc('users/carol').set({'firstName': 'Carol'});
    await db.doc('carpool_rides/cpr_bob').set(rideDoc());
    await db.doc('carpool_parcel_requests/cpr_req').set(requestDoc());
  });

  tearDown(() {
    Constant.userModel = userBefore;
    AppThemeData.primary300 = appColor;
  });

  Future<void> frames(WidgetTester tester, [int n = 10]) async {
    for (int i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(
    WidgetTester tester, {
    Locale locale = const Locale('en', 'US'),
    bool dark = false,
    Size size = const Size(390, 1600),
    double textScale = 1,
    bool settle = true,
  }) async {
    await tester.runAsync(() => RegionService.ensureLoaded(force: true));
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(Get.reset);
    await tester.pumpWidget(
      GetMaterialApp(
        theme: DsTheme.light(),
        darkTheme: DsTheme.dark(),
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        translationsKeys: const {'en_US': enUS, 'fr_FR': frFR, 'ar_AR': arAR},
        locale: locale,
        fallbackLocale: const Locale('en', 'US'),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: EasyLoading.init()(context, child),
        ),
        home: CarpoolHomeScreen(section: SectionModel(id: 'sec_cp', name: 'Spideli Covoiturage')),
      ),
    );
    if (settle) await frames(tester);
  }

  // By the words on screen, so the same steps run on today's switch and on
  // the cards: what fails there is the design, not a missing key.
  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await frames(tester, 2);
    await tester.tap(find.text(text));
    await frames(tester);
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key), skipOffstage: false));
    await frames(tester, 2);
    await tester.tap(find.byKey(Key(key)));
    await frames(tester);
  }

  Finder inBar(String key) => find.descendant(of: find.byType(DsStickyBar), matching: find.byKey(Key(key)));

  // What went wrong on screen since the last look: '' if nothing, else the
  // error and the Rows and Columns that overflow, with the widgets that made
  // them. [rideCardsAside]: an overflow inside today's ride cards only (their
  // driver's line beside the price, with the test font) is let through.
  String trouble(WidgetTester tester, {bool rideCardsAside = false}) {
    final Object? e = tester.takeException();
    if (e == null) return '';
    final List<Element> overflowing = [
      for (final Element el in find.byWidgetPredicate((w) => w is Flex, skipOffstage: false).evaluate())
        if (el.renderObject!.toStringShort().contains('OVERFLOWING')) el,
    ];
    bool inRideCard(Element el) {
      bool found = false;
      el.visitAncestorElements((a) {
        found = a.widget is CpRideCard;
        return !found;
      });
      return found;
    }

    if (rideCardsAside && '$e'.contains('overflowed') && overflowing.isNotEmpty && overflowing.every(inRideCard)) return '';
    return [e, for (final Element el in overflowing) el.debugGetCreatorChain(10)].join('\n');
  }

  // Down the page a part at a time, so every part is painted (a Row or a
  // Column reports an overflow when it paints), then back to the top.
  Future<void> paintAll(WidgetTester tester, {bool rideCardsAside = false}) async {
    final ScrollPosition p = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    for (int i = 0; i < 60 && p.pixels < p.maxScrollExtent; i++) {
      p.jumpTo(min(p.pixels + 300, p.maxScrollExtent));
      await tester.pump(const Duration(milliseconds: 100));
      expect(trouble(tester, rideCardsAside: rideCardsAside), isEmpty, reason: 'at ${p.pixels}');
    }
    p.jumpTo(0);
    await frames(tester, 2);
    expect(trouble(tester, rideCardsAside: rideCardsAside), isEmpty);
  }

  // The app's own font (EssentialSans) with its real letter widths, for the
  // rest of this file. It has no Arabic letters: those come from the
  // computer's fallback font, with real widths too (a line of Arabic at
  // 12 px: 235 px, against 396 in the test font).
  Future<void> loadAppFont(WidgetTester tester) async {
    await tester.runAsync(() async {
      final FontLoader font = FontLoader(AppThemeData.fontFamily);
      for (final String weight in ['regular', 'medium', 'semi_bold', 'bold']) {
        font.addFont(Future.value(ByteData.sublistView(File('assets/fonts/essential_sans_$weight.otf').readAsBytesSync())));
      }
      await font.load();
    });
  }

  testWidgets('the two services are two cards: the chosen one filled and checked, the other outlined; a tap swaps them', (tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await open(tester);
    expect(find.byType(DsSegmentedTabs), findsNothing, reason: 'no grey pill switch any more');
    final Finder ride = find.byKey(const Key('cp_mode_ride'));
    final Finder parcel = find.byKey(const Key('cp_mode_parcel'));
    expect(find.descendant(of: find.byKey(const Key('cp_search_mode')), matching: ride), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('cp_search_mode')), matching: parcel), findsOneWidget);
    expect(find.descendant(of: ride, matching: find.text('Find a ride')), findsOneWidget);
    expect(find.descendant(of: ride, matching: find.text('Book a seat or offer your empty seats')), findsOneWidget);
    expect(find.descendant(of: parcel, matching: find.text('Send a parcel')), findsOneWidget);
    expect(find.descendant(of: parcel, matching: find.text('A traveller going there carries your parcel')), findsOneWidget);
    expect(find.descendant(of: ride, matching: find.byIcon(Icons.people_alt_rounded)), findsOneWidget);
    expect(find.descendant(of: parcel, matching: find.byIcon(Icons.inventory_2_rounded)), findsOneWidget);
    // Side by side, the same height.
    expect(tester.getRect(ride).top, tester.getRect(parcel).top);
    expect(tester.getSize(ride).height, tester.getSize(parcel).height);
    expect(tester.getSize(ride).height, greaterThanOrEqualTo(112));

    expect(
      tester.getSemantics(ride),
      isSemantics(label: 'Find a ride\nBook a seat or offer your empty seats', isSelected: true, isButton: true, isInMutuallyExclusiveGroup: true, hasTapAction: true),
    );
    expect(tester.getSemantics(parcel), isSemantics(label: 'Send a parcel\nA traveller going there carries your parcel', isSelected: false, isButton: true, isInMutuallyExclusiveGroup: true));
    expect(find.descendant(of: ride, matching: find.byIcon(Icons.check_circle_rounded)), findsOneWidget);
    expect(find.descendant(of: parcel, matching: find.byIcon(Icons.radio_button_unchecked_rounded)), findsOneWidget);

    await tester.tap(parcel);
    await frames(tester);
    expect(tester.getSemantics(parcel), isSemantics(isSelected: true));
    expect(tester.getSemantics(ride), isSemantics(isSelected: false));
    expect(find.descendant(of: parcel, matching: find.byIcon(Icons.check_circle_rounded)), findsOneWidget);
    expect(find.descendant(of: ride, matching: find.byIcon(Icons.radio_button_unchecked_rounded)), findsOneWidget);
    expect(find.byKey(const Key('cp_search_qty'), skipOffstage: false), findsNothing, reason: 'the parcel search, no item type yet');
    expect(find.byKey(const Key('cp_search_type')), findsOneWidget);

    await tester.tap(ride);
    await frames(tester);
    expect(tester.getSemantics(ride), isSemantics(isSelected: true));
    expect(find.byKey(const Key('cp_search_seats_value')), findsOneWidget, reason: 'back to the seats search');
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('each service has its own colour: the chosen card, the search, the item types and the prices', (tester) async {
    await open(tester);
    final DsToneColors ride = CpModeColors.ride(DsColors.light);
    final DsToneColors parcel = CpModeColors.parcel(DsColors.light);
    expect(ride.main, livePink, reason: 'passengers: the admin\'s Carpool colour');
    expect(parcel.main, DsColors.light.info, reason: 'parcels: the info blue beside the pink');
    BoxDecoration cardOf(String key) => tester.widget<AnimatedContainer>(find.descendant(of: find.byKey(Key(key)), matching: find.byType(AnimatedContainer)).first).decoration! as BoxDecoration;
    Color? iconOf(String key) => tester.widget<Icon>(find.descendant(of: find.byKey(Key(key)), matching: find.byType(Icon)).first).color;
    Color? priceColour() => tester.widget<Text>(find.byKey(const Key('cp_ride_price_cpr_bob'))).style!.color;

    expect(cardOf('cp_mode_ride').color, CpModeColors.solid(ride).fill, reason: 'the chosen service filled with its colour');
    expect(cardOf('cp_mode_ride').boxShadow, DsShadows.glow(tester.element(find.byKey(const Key('cp_mode_ride'))), color: CpModeColors.solid(ride).fill));
    expect(cardOf('cp_mode_parcel').color, DsColors.light.surface, reason: 'the other one outlined');
    expect((cardOf('cp_mode_parcel').border! as Border).top.color, DsColors.light.border);
    expect(iconOf('cp_search_from'), ride.strong);
    expect(priceColour(), DsColors.light.brandStrong, reason: 'a price in the strong shade, never main');
    expect(tester.widget<DsButton>(find.byKey(const Key('cp_offer'))).color, CpModeColors.solid(ride).fill);

    await tester.tap(find.byKey(const Key('cp_mode_parcel')));
    await frames(tester);
    expect(cardOf('cp_mode_parcel').color, CpModeColors.solid(parcel).fill);
    expect(cardOf('cp_mode_ride').color, DsColors.light.surface);
    expect(CpModeColors.solid(parcel).fill, isNot(CpModeColors.solid(ride).fill));
    expect(iconOf('cp_search_from'), parcel.strong);
    expect(tester.widget<DsButton>(find.byKey(const Key('cp_post_request'))).color, CpModeColors.solid(parcel).fill);
    // The ride's item types in the parcel colour (the page's accent).
    final Finder itemIcon = find.descendant(of: find.byKey(const Key('cp_ride_cpr_bob')), matching: find.byType(FaIcon));
    expect(tester.widget<FaIcon>(itemIcon.first).color, parcel.main);

    // A parcel of the chosen item type: its price in the parcel colour.
    await tester.tap(find.byKey(const Key('cp_search_type')));
    await frames(tester, 5);
    await tester.tap(find.text('Phones').last);
    await frames(tester);
    expect(priceColour(), DsColors.resolve(false, brand: parcel.main).brandStrong);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the open item-type menu of "Send a parcel" is in the parcel colour too, not the section\'s', (tester) async {
    await open(tester);
    await tapKey(tester, 'cp_mode_parcel');
    final DsToneColors parcel = CpModeColors.parcel(DsColors.light);
    await tester.tap(find.byKey(const Key('cp_search_type')));
    await frames(tester, 5);
    // The menu is a route of its own above the page; its last 'Phones' is the
    // menu's row (the ride card and the closed field have theirs too).
    final Finder menuRow = find.ancestor(of: find.text('Phones').last, matching: find.byType(Row)).first;
    expect(tester.widget<FaIcon>(find.descendant(of: menuRow, matching: find.byType(FaIcon))).color, parcel.main, reason: 'not the section\'s pink');
    expect(tester.widget<FaIcon>(find.descendant(of: menuRow, matching: find.byType(FaIcon))).color, isNot(livePink));
    // Every item-type icon, on the page and in the menu alike.
    final Finder itemIcons = find.descendant(of: find.byType(CpItemIcon, skipOffstage: false), matching: find.byType(FaIcon, skipOffstage: false));
    expect(itemIcons, findsAtLeastNWidgets(3), reason: 'the ride card\'s, the closed field\'s and the menu\'s');
    for (final FaIcon icon in tester.widgetList<FaIcon>(itemIcons)) {
      expect(icon.color, parcel.main);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('one action per service in a bar at the bottom; nothing floats over the page', (tester) async {
    await open(tester);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(inBar('cp_offer'), findsOneWidget, reason: 'passengers: Publish a ride');
    expect(tester.widget<DsButton>(find.byKey(const Key('cp_offer'))).label, 'Publish a ride');
    expect(tester.widget<DsButton>(find.byKey(const Key('cp_offer'))).expand, isTrue);
    expect(find.byKey(const Key('cp_post_request')), findsNothing);

    await tapText(tester, 'Send a parcel');
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(inBar('cp_post_request'), findsOneWidget, reason: 'parcels: Post a shipping request');
    expect(find.byKey(const Key('cp_offer')), findsNothing, reason: 'the traveller\'s action is not on the parcel page');
    expect(tester.widget<DsButton>(find.byKey(const Key('cp_post_request'))).label, 'Post a shipping request');

    // The Shipping requests tab keeps the same, single action.
    await tapText(tester, 'Shipping requests');
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(inBar('cp_post_request'), findsOneWidget);
    expect(find.text('Post a shipping request'), findsOneWidget);
    await tester.tap(find.byKey(const Key('cp_post_request')));
    await frames(tester);
    expect(find.byType(CarpoolRequestFormScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an empty list does not repeat the bar\'s action; a search with no ride offers a light "Clear the search"', (tester) async {
    await db.doc('carpool_rides/cpr_bob').set(rideDoc(parcels: false, seats: 1));
    await db.doc('carpool_parcel_requests/cpr_req').delete();
    await open(tester);

    await tapText(tester, 'Send a parcel');
    final Finder noRide = find.byKey(const Key('cp_no_parcel_ride'));
    expect(noRide, findsOneWidget);
    expect(find.text('No ride takes this parcel yet'), findsOneWidget);
    expect(find.descendant(of: noRide, matching: find.byType(DsButton)), findsNothing);
    expect(find.text('Post a shipping request'), findsOneWidget, reason: 'once, in the bar');
    expect(inBar('cp_post_request'), findsOneWidget);
    // The bar never covers the empty state.
    expect(tester.getRect(noRide).bottom, lessThanOrEqualTo(tester.getRect(find.byType(DsStickyBar)).top));

    await tapText(tester, 'Shipping requests');
    final Finder noRequest = find.byKey(const Key('cp_no_requests'));
    expect(noRequest, findsOneWidget);
    expect(find.descendant(of: noRequest, matching: find.byType(DsButton)), findsNothing);
    expect(find.text('Post a shipping request'), findsOneWidget, reason: 'once, in the bar');

    // Passengers: 2 seats on a ride with 1 left.
    await tapText(tester, 'Find a ride');
    expect(find.byKey(const Key('cp_ride_cpr_bob')), findsOneWidget);
    await tapKey(tester, 'cp_search_seats_plus');
    expect(find.text('No ride matches your search'), findsOneWidget);
    expect(find.descendant(of: find.byType(DsEmptyState), matching: find.byType(DsButton)), findsNothing, reason: 'no second main button');
    final Finder clear = find.byKey(const Key('cp_search_clear'));
    expect(clear, findsOneWidget);
    expect(tester.widget<DsButton>(clear).variant, DsButtonVariant.ghost);
    expect(tester.widget<DsButton>(clear).label, 'Clear the search');
    expect(inBar('cp_offer'), findsOneWidget);
    await tapKey(tester, 'cp_search_clear');
    expect(find.byKey(const Key('cp_ride_cpr_bob')), findsOneWidget, reason: 'the search cleared');
    expect(tester.widget<Text>(find.byKey(const Key('cp_search_seats_value'))).data, '1');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Trips | Shipping requests is a lighter second level: underline tabs in the parcel colour', (tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await open(tester);
    expect(find.text('Trips'), findsNothing, reason: 'passengers: no tabs');
    await tapText(tester, 'Send a parcel');
    expect(find.byType(DsSegmentedTabs), findsNothing, reason: 'no second pill row');
    final Finder trips = find.byKey(const Key('cp_parcel_tab_trips'));
    final Finder requests = find.byKey(const Key('cp_parcel_tab_requests'));
    expect(find.descendant(of: find.byKey(const Key('cp_parcel_tabs')), matching: trips), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('cp_parcel_tabs')), matching: requests), findsOneWidget);
    expect(tester.getSemantics(trips), isSemantics(label: 'Trips', isSelected: true, isButton: true, isInMutuallyExclusiveGroup: true, hasTapAction: true));
    expect(tester.getSemantics(requests), isSemantics(label: 'Shipping requests', isSelected: false, isButton: true, isInMutuallyExclusiveGroup: true));
    expect(tester.getSize(trips).height, greaterThanOrEqualTo(48));
    expect(tester.getSize(requests).height, tester.getSize(trips).height);
    // The chosen tab's line and words in the parcel colour.
    final DsToneColors parcel = CpModeColors.parcel(DsColors.light);
    Color? lineOf(Finder tab) => (tester.widget<AnimatedContainer>(find.descendant(of: tab, matching: find.byType(AnimatedContainer))).decoration! as BoxDecoration).color;
    expect(lineOf(trips), parcel.strong);
    expect(lineOf(requests), Colors.transparent);
    expect(tester.widget<Text>(find.descendant(of: trips, matching: find.text('Trips'))).style!.color, parcel.strong);
    expect(find.byKey(const Key('cp_search_from')), findsOneWidget);

    await tester.tap(requests);
    await frames(tester);
    expect(tester.getSemantics(requests), isSemantics(isSelected: true));
    expect(tester.getSemantics(trips), isSemantics(isSelected: false));
    expect(lineOf(requests), parcel.strong);
    expect(find.text('Shipping requests in Douala'), findsOneWidget);
    expect(find.byKey(const Key('cp_request_cpr_req')), findsOneWidget);
    expect(find.byKey(const Key('cp_search_from')), findsNothing);
    // The request's budget in the parcel colour's strong shade.
    expect(tester.widget<Text>(find.byKey(const Key('cp_request_budget_cpr_req'))).style!.color, DsColors.resolve(false, brand: parcel.main).brandStrong);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('How it works: three steps of the chosen service, on its soft tint', (tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await open(tester);
    final Finder rideHow = find.byKey(const Key('cp_how_ride'));
    expect(rideHow, findsOneWidget);
    expect(find.descendant(of: rideHow, matching: find.text('How it works')), findsOneWidget);
    for (final String step in ['Search your route', 'Book and pay your seat', 'Travel together']) {
      expect(find.descendant(of: rideHow, matching: find.text(step)), findsOneWidget, reason: step);
    }
    for (final String n in ['1', '2', '3']) {
      expect(find.descendant(of: rideHow, matching: find.text(n)), findsOneWidget);
    }
    expect((tester.widget<Container>(rideHow).decoration! as BoxDecoration).color, CpModeColors.ride(DsColors.light).soft);
    expect(tester.getSemantics(find.text('How it works')), isSemantics(label: 'How it works', isHeader: true));
    expect(tester.getSemantics(find.text('Search your route')), isSemantics(label: '1\nSearch your route'));
    // Under the cards, above the search.
    expect(tester.getRect(rideHow).top, greaterThan(tester.getRect(find.byKey(const Key('cp_search_mode'))).bottom));
    expect(tester.getRect(rideHow).bottom, lessThan(tester.getRect(find.byKey(const Key('cp_search_from'))).top));

    await tapText(tester, 'Send a parcel');
    expect(find.byKey(const Key('cp_how_ride')), findsNothing);
    final Finder parcelHow = find.byKey(const Key('cp_how_parcel'));
    for (final String step in ['Choose a trip going there', 'Pay and hand over your parcel', 'The receiver gives the code']) {
      expect(find.descendant(of: parcelHow, matching: find.text(step)), findsOneWidget, reason: step);
    }
    expect((tester.widget<Container>(parcelHow).decoration! as BoxDecoration).color, CpModeColors.parcel(DsColors.light).soft);
    await tapText(tester, 'Shipping requests');
    expect(parcelHow, findsOneWidget, reason: 'on both tabs');
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('parcels off: no cards, the passengers\' steps and "Publish a ride" at the bottom', (tester) async {
    await db.doc('sections/sec_cp').set({
      'regionIds': ['qa_douala'],
      'carpoolSettings': {
        'parcel': {'enabled': false},
      },
    });
    await open(tester);
    expect(find.byKey(const Key('cp_search_mode')), findsNothing);
    expect(find.text('Send a parcel'), findsNothing);
    expect(find.byKey(const Key('cp_how_ride')), findsOneWidget);
    expect(inBar('cp_offer'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.byKey(const Key('cp_ride_cpr_bob')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no region of the customer in the section: no parcel action, nothing floating; the Shipping requests tab says why', (tester) async {
    await db.doc('users/alice').set({
      'firstName': 'Alice',
      'regionIds': ['qa_lagos'],
    });
    await open(tester);
    await tapText(tester, 'Send a parcel');
    expect(find.byKey(const Key('cp_post_request')), findsNothing);
    expect(find.byKey(const Key('cp_offer')), findsNothing, reason: 'no "Publish a ride" over the parcels');
    expect(find.byType(DsStickyBar), findsNothing);
    await tapText(tester, 'Shipping requests');
    expect(find.byKey(const Key('cp_requests_no_region')), findsOneWidget);
    expect(find.text(CpRules.noRegionKey), findsOneWidget);
    expect(find.byKey(const Key('cp_post_request')), findsNothing);
    // Passengers keep their action.
    await tapText(tester, 'Find a ride');
    expect(inBar('cp_offer'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the first load: the passengers\' steps at once, the cards once the settings are read', (tester) async {
    // The first frame, before the reads come back.
    await open(tester, settle: false);
    expect(find.byKey(const Key('cp_how_ride')), findsOneWidget);
    expect(find.byKey(const Key('cp_search_mode')), findsNothing, reason: 'parcels unknown until the section is read');
    expect(find.byType(DsSkeletonList), findsOneWidget, reason: 'the rides\' skeleton under the search');
    await frames(tester);
    expect(find.byKey(const Key('cp_search_mode')), findsOneWidget);
    expect(find.byType(DsSkeletonList), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a guest: the invitation to log in as before, no cards, no steps, no bar', (tester) async {
    Constant.userModel = null;
    await open(tester);
    expect(find.text('Log in to find a ride or offer one'), findsOneWidget);
    expect(find.byKey(const Key('cp_search_mode')), findsNothing);
    expect(find.byKey(const Key('cp_how_ride')), findsNothing);
    expect(find.byType(DsStickyBar), findsNothing);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Arabic reads right to left: passengers, step 1 and Trips on the right, the check at the top left', (tester) async {
    await open(tester, locale: const Locale('ar', 'AR'));
    final Finder ride = find.byKey(const Key('cp_mode_ride'));
    expect(find.descendant(of: ride, matching: find.text('ابحث عن رحلة')), findsOneWidget);
    expect(find.descendant(of: ride, matching: find.text('احجز مقعدًا أو اعرض مقاعدك الفارغة')), findsOneWidget);
    expect(tester.getCenter(ride).dx, greaterThan(tester.getCenter(find.byKey(const Key('cp_mode_parcel'))).dx));
    final Rect check = tester.getRect(find.descendant(of: ride, matching: find.byIcon(Icons.check_circle_rounded)));
    expect(check.center.dx, lessThan(tester.getCenter(ride).dx));
    expect(check.center.dy, lessThan(tester.getCenter(ride).dy));
    expect(find.text('كيف تعمل الخدمة'), findsOneWidget);
    expect(tester.getCenter(find.text('ابحث عن مسارك')).dx, greaterThan(tester.getCenter(find.text('سافروا معًا')).dx));
    expect(inBar('cp_offer'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('cp_offer')), matching: find.text('انشر رحلة')), findsOneWidget);

    await tester.tap(find.byKey(const Key('cp_mode_parcel')));
    await frames(tester);
    expect(tester.getCenter(find.byKey(const Key('cp_parcel_tab_trips'))).dx, greaterThan(tester.getCenter(find.byKey(const Key('cp_parcel_tab_requests'))).dx));
    expect(find.text('يعطي المستلم الرمز'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('cp_post_request')), matching: find.text('انشر طلب شحن')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // 320 dp at 1.3x text, the narrowest phone with large text. First with the
  // test font, whose letters are squares 1em wide, wider than any real
  // font's: the new parts fit even so. Only today's ride card does not (its
  // driver's line beside the price), and it does with the app's font below.
  for (final (String name, Locale locale) in [('French', const Locale('fr', 'FR')), ('Arabic', const Locale('ar', 'AR'))]) {
    testWidgets('320 dp at 1.3x text, $name, letters wider than any real font: the cards, the steps, the tabs and the bar fit', (tester) async {
      await open(tester, locale: locale, size: const Size(320, 640), textScale: 1.3);
      expect(trouble(tester, rideCardsAside: true), isEmpty);
      expect(tester.getRect(find.byKey(const Key('cp_mode_ride'))).width, tester.getRect(find.byKey(const Key('cp_mode_parcel'))).width);
      await paintAll(tester, rideCardsAside: true);
      await tapKey(tester, 'cp_mode_parcel');
      expect(trouble(tester, rideCardsAside: true), isEmpty);
      expect(inBar('cp_post_request'), findsOneWidget);
      await paintAll(tester, rideCardsAside: true);
      await tapKey(tester, 'cp_parcel_tab_requests');
      expect(trouble(tester, rideCardsAside: true), isEmpty);
      await paintAll(tester, rideCardsAside: true);
    });
  }

  // Then with the app's font and its real letter widths: nothing on the
  // page overflows. Last of the screens in this file: a font, once loaded,
  // stays for the tests after it.
  for (final (String name, Locale locale, bool dark) in [
    ('French', const Locale('fr', 'FR'), false),
    ('French, dark', const Locale('fr', 'FR'), true),
    ('Arabic', const Locale('ar', 'AR'), false),
    ('Arabic, dark', const Locale('ar', 'AR'), true),
  ]) {
    testWidgets('320 dp at 1.3x text, $name: both services and both tabs fit', (tester) async {
      await loadAppFont(tester);
      await open(tester, locale: locale, dark: dark, size: const Size(320, 640), textScale: 1.3);
      expect(trouble(tester), isEmpty);
      expect(find.byKey(const Key('cp_mode_ride')), findsOneWidget);
      expect(find.byKey(const Key('cp_how_ride'), skipOffstage: false), findsOneWidget);
      expect(inBar('cp_offer'), findsOneWidget);
      // Both cards keep their half of the screen.
      expect(tester.getRect(find.byKey(const Key('cp_mode_ride'))).width, greaterThan(100));
      expect(tester.getRect(find.byKey(const Key('cp_mode_parcel'))).width, tester.getRect(find.byKey(const Key('cp_mode_ride'))).width);
      expect(find.byKey(const Key('cp_ride_cpr_bob'), skipOffstage: false), findsOneWidget);
      await paintAll(tester);

      await tapKey(tester, 'cp_mode_parcel');
      expect(trouble(tester), isEmpty);
      expect(find.byKey(const Key('cp_how_parcel'), skipOffstage: false), findsOneWidget);
      expect(inBar('cp_post_request'), findsOneWidget);
      await paintAll(tester);
      await tapKey(tester, 'cp_parcel_tab_requests');
      expect(trouble(tester), isEmpty);
      expect(find.byKey(const Key('cp_request_cpr_req'), skipOffstage: false), findsOneWidget);
      await paintAll(tester);
    });
  }

  test('the colours of the two services never look alike, and filled elements read at 4.5:1 at least', () {
    final Color before = AppThemeData.primary300;
    addTearDown(() => AppThemeData.primary300 = before);
    const Color cyan = Color(0xFF0DBDFD), blue = Color(0xFF3974FF), teal = Color(0xFF2AB7A9);
    const Map<String, Color> sections = {
      'live pink': livePink,
      'QA green': Color(0xFF34C759),
      'on-demand cyan': cyan,
      'e-commerce blue': blue,
      'teal': teal,
      'cab amber': Color(0xFFFFB32C),
      'app orange': Color(0xFFFF6839),
    };
    for (final MapEntry<String, Color> section in sections.entries) {
      for (final bool dark in [false, true]) {
        AppThemeData.primary300 = section.value;
        final DsColors c = DsColors.resolve(dark);
        final String at = '${section.key}, ${dark ? 'dark' : 'light'}';
        final DsToneColors ride = CpModeColors.ride(c);
        final DsToneColors parcel = CpModeColors.parcel(c);
        expect(ride.main, section.value, reason: at);
        expect(CpModeColors.hueGap(ride.main, parcel.main), greaterThanOrEqualTo(CpModeColors.minHueGap), reason: '$at: the two services');
        for (final DsToneColors a in [ride, parcel]) {
          final ({Color fill, Color on}) solid = CpModeColors.solid(a);
          expect(DsColors.contrast(solid.fill, solid.on), greaterThanOrEqualTo(4.5), reason: '$at: a filled card, step or button');
          expect(DsColors.contrast(a.strong, c.surface), greaterThanOrEqualTo(4.5), reason: '$at: words in the colour on the page');
          expect(DsColors.contrast(DsColors.readableOn(a.strong, a.soft), a.soft), greaterThanOrEqualTo(4.5), reason: '$at: "How it works" on the tint');
          expect(DsColors.contrast(c.textPrimary, a.soft), greaterThanOrEqualTo(4.5), reason: '$at: a step on the tint');
        }
      }
    }

    // Beside a blue, cyan or teal section, parcels turn amber; elsewhere blue.
    for (final Color blueish in [cyan, blue, teal]) {
      AppThemeData.primary300 = blueish;
      expect(CpModeColors.parcel(DsColors.light).main, DsColors.light.warning);
      expect(CpModeColors.parcel(DsColors.dark).main, DsColors.dark.warning);
    }
    AppThemeData.primary300 = livePink;
    expect(CpModeColors.parcel(DsColors.light).main, DsColors.light.info);
    // The live pink (4.4:1 with white) and the light info blue (3.6:1) are
    // deepened under white words; the dark info blue keeps its dark ink.
    expect(DsColors.contrast(livePink, Colors.white), lessThan(4.5));
    expect(CpModeColors.solid(CpModeColors.ride(DsColors.light)).fill, isNot(livePink));
    expect(CpModeColors.solid(CpModeColors.ride(DsColors.light)).on, Colors.white);
    expect(CpModeColors.solid(CpModeColors.parcel(DsColors.light)).fill, isNot(DsColors.light.info));
    expect(CpModeColors.solid(CpModeColors.parcel(DsColors.dark)).fill, DsColors.dark.info);
    expect(CpModeColors.solid(CpModeColors.parcel(DsColors.dark)).on, AppThemeData.grey900);
    // A grey has no hue to be confused with; hues wrap around 360 degrees.
    expect(CpModeColors.hueGap(const Color(0xFF808080), DsColors.light.info), 180);
    expect(CpModeColors.hueGap(const Color(0xFFFF0000), const Color(0xFFFF00FF)), closeTo(60, 0.01));
  });

  test('the nine new texts of client point 70 in English, French and Arabic', () {
    const Map<String, (String, String)> texts = {
      'Book a seat or offer your empty seats': ('Réservez une place ou proposez vos places libres', 'احجز مقعدًا أو اعرض مقاعدك الفارغة'),
      'A traveller going there carries your parcel': ('Un voyageur qui y va emporte votre colis', 'مسافر متجه إلى هناك ينقل طردك'),
      'How it works': ('Comment ça marche', 'كيف تعمل الخدمة'),
      'Search your route': ('Cherchez votre trajet', 'ابحث عن مسارك'),
      'Book and pay your seat': ('Réservez et payez votre place', 'احجز مقعدك وادفع ثمنه'),
      'Travel together': ('Voyagez ensemble', 'سافروا معًا'),
      'Choose a trip going there': ('Choisissez un trajet qui y va', 'اختر رحلة متجهة إلى هناك'),
      'Pay and hand over your parcel': ('Payez et remettez votre colis', 'ادفع وسلّم طردك'),
      'The receiver gives the code': ('Le destinataire donne le code', 'يعطي المستلم الرمز'),
    };
    for (final MapEntry<String, (String, String)> text in texts.entries) {
      expect(enUS[text.key], text.key);
      expect(frFR[text.key], text.value.$1, reason: text.key);
      expect(arAR[text.key], text.value.$2, reason: text.key);
    }
    // The words the cards, tabs and bar reuse are unchanged.
    expect([frFR['Find a ride'], frFR['Send a parcel'], frFR['Trips'], frFR['Shipping requests'], frFR['Publish a ride'], frFR['Post a shipping request']], [
      'Trouver un trajet',
      'Envoyer un colis',
      'Trajets',
      "Demandes d'envoi",
      'Publier un trajet',
      "Publier une demande d'envoi",
    ]);
  });
}
