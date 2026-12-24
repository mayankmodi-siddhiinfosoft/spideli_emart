import 'dart:async';
import 'dart:io';
import 'dart:math' show min;

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/models/travel_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/travel/my_travel_tickets_screen.dart';
import 'package:customer/screen_ui/travel/travel_departure_screen.dart';
import 'package:customer/screen_ui/travel/travel_home_screen.dart';
import 'package:customer/screen_ui/travel/travel_widgets.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/travel_service.dart';
import 'package:customer/themes/app_them_data.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The Travel home (APP-SPEC-TR-TRAVEL 3.1; design .qa/specs/TRAVEL-DESIGN.md
/// T-D2, T-D3, T-D5, T-D11, T-D12): a guest; no Travel section; the section
/// found without one; the cities and the routes served of the customer's
/// region (every region when none is known), searchable, swapped; the day
/// (Today, Tomorrow, a day up to 60 days ahead); the day's departures on
/// sale, live, by time (a full class greyed, a company not on sale hidden,
/// arrival +1); an empty day; the error with Retry; a departure and My bus
/// tickets open their pages; English, French, Arabic right to left, dark,
/// 320 dp at 1.3x text.
void main() {
  late FakeFirebaseFirestore db;
  // Tuesday 22 December 2026, 10:00 (the phone's time).
  final DateTime now = DateTime(2026, 12, 22, 10);
  final SectionModel section = SectionModel(id: 'sec', name: 'Spideli Travel', serviceTypeFlag: travelFlag, regionIds: ['yde', 'dla']);
  UserModel? userBefore;

  Map<String, dynamic> route({String region = 'yde', String from = 'Yaounde', String to = 'Douala', bool active = true, String sectionId = 'sec'}) => {
        'sectionId': sectionId,
        'regionId': region,
        'companyId': 'qa_express',
        'currency': 'XAF',
        'from': {'city': from, 'place': 'Mvan'},
        'to': {'city': to, 'place': 'Bonaberi'},
        'durationMin': 270,
        'classes': [
          {'key': 'std', 'name': 'Standard', 'price': 6000, 'seats': 40},
        ],
        'active': active,
      };

  Map<String, dynamic> departure({
    String date = '2026-12-23',
    String time = '07:00',
    DateTime? at,
    String region = 'yde',
    String from = 'Yaounde',
    String to = 'Douala',
    int duration = 270,
    String status = 'scheduled',
    Map<String, int> booked = const {'std': 0, 'vip': 20},
    String company = 'QA Express',
    bool? onSale,
    String sectionId = 'sec',
  }) {
    final DateTime day = DateTime.parse(date);
    final List<String> hm = time.split(':');
    return {
      'sectionId': sectionId,
      'regionId': region,
      'routeId': 'r1',
      'companyId': 'qa_express',
      'currency': 'XAF',
      'date': date,
      'time': time,
      'departAt': Timestamp.fromDate(at ?? DateTime(day.year, day.month, day.day, int.parse(hm[0]), int.parse(hm[1]))),
      'status': status,
      'durationMin': duration,
      'from': {'city': from, 'place': 'Mvan'},
      'to': {'city': to, 'place': 'Bonaberi'},
      'classes': [
        {'key': 'std', 'name': 'Standard', 'price': 6000, 'seats': 40},
        {'key': 'vip', 'name': 'VIP', 'price': 10000, 'seats': 20},
      ],
      'booked': booked,
      'companyName': company,
      'companyOnSale': ?onSale,
    };
  }

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    TrService.db = null;
    TrService.uidSource = () => 'alice';
    TrService.now = () => now;
    TrService.pickedRegionSource = () => null;
    NetworkMonitor.probe = () async => true;
    NetworkMonitor.offline.value = false;
    TransactionGuard.reset();
    EasyLoading.instance
      ..animationDuration = Duration.zero
      ..displayDuration = const Duration(milliseconds: 1);
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    userBefore = Constant.userModel;
    Constant.userModel = UserModel(id: 'alice', firstName: 'Alice');
    Constant.sectionConstantModel = null;
    await db.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'symbol': 'FCFA', 'decimal_degits': 0, 'isActive': true});
    await db.doc('regions/yde').set({'id': 'yde', 'name': 'Yaounde', 'countryCode': 'CM', 'currencyId': 'xaf', 'publish': true});
    await db.doc('regions/dla').set({'id': 'dla', 'name': 'Douala', 'countryCode': 'CM', 'currencyId': 'xaf', 'publish': true});
    await db.doc('sections/sec').set({'name': 'Spideli Travel', 'serviceTypeFlag': travelFlag, 'isActive': true, 'regionIds': ['yde', 'dla']});
    await db.doc('users/alice').set({'firstName': 'Alice', 'regionIds': ['yde']});
    // Routes: two of Yaounde (one spelt with its accent), one of Douala, one
    // switched off, one of another section.
    await db.doc('tr_routes/r1').set(route());
    await db.doc('tr_routes/r2').set(route(to: 'Bafoussam'));
    await db.doc('tr_routes/r3').set(route(from: 'Yaoundé', to: 'douala'));
    await db.doc('tr_routes/r4').set(route(region: 'dla', from: 'Douala', to: 'Kribi'));
    await db.doc('tr_routes/r5').set(route(to: 'Ngaoundere', active: false));
    await db.doc('tr_routes/r6').set(route(to: 'Garoua', sectionId: 'other'));
    // Tomorrow (23 Dec): 15:30 and 07:00 on sale (VIP full), the company not
    // on sale, cancelled, another region, Yaounde → Bafoussam 22:30 (+1).
    await db.doc('tr_departures/d_1530').set(departure(time: '15:30', booked: const {'std': 2}));
    await db.doc('tr_departures/d_0700').set(departure());
    await db.doc('tr_departures/d_voy').set(departure(time: '10:00', company: 'QA Voyages', onSale: false));
    await db.doc('tr_departures/d_cncl').set(departure(time: '12:00', status: 'cancelled'));
    await db.doc('tr_departures/d_dla').set(departure(time: '09:00', region: 'dla'));
    await db.doc('tr_departures/d_baf').set(departure(time: '22:30', to: 'Bafoussam', duration: 180));
    await db.doc('tr_departures/d_other').set(departure(time: '08:00', sectionId: 'other'));
    // Today: 08:00 has left (the hourly job has not marked it yet), 15:30 to come.
    await db.doc('tr_departures/t_0800').set(departure(date: '2026-12-22', time: '08:00'));
    await db.doc('tr_departures/t_1530').set(departure(date: '2026-12-22', time: '15:30'));
  });

  tearDown(() {
    Constant.userModel = userBefore;
    TrService.db = null;
  });

  Future<void> frames(WidgetTester tester, [int n = 10]) async {
    for (int i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(
    WidgetTester tester, {
    SectionModel? withSection,
    bool noSection = false,
    Locale locale = const Locale('en', 'US'),
    bool dark = false,
    Size size = const Size(390, 2000),
    double textScale = 1,
    bool settle = true,
  }) async {
    await tester.runAsync(() => RegionService.ensureLoaded(force: true));
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(Get.reset);
    await tester.pumpWidget(const SizedBox());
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
        home: TravelHomeScreen(section: noSection ? null : (withSection ?? section)),
      ),
    );
    if (settle) await frames(tester);
  }

  Finder key(String k) => find.byKey(Key(k), skipOffstage: false);

  Finder card(String id) => key('tr_departure:$id');

  Finder textWith(String part) => find.textContaining(part, skipOffstage: false);

  ({String? from, String? to, DateTime day, String? regionId}) searchOf(WidgetTester tester) => tester.state<TravelHomeScreenState>(find.byType(TravelHomeScreen)).search;

  Future<void> tapKey(WidgetTester tester, String k) async {
    await tester.ensureVisible(key(k));
    await frames(tester, 2);
    await tester.tap(find.byKey(Key(k)));
    await frames(tester);
  }

  /// The cities the open sheet offers, in its order.
  List<String> sheetCities(WidgetTester tester) => [
        for (final Element e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('tr_city:')).evaluate())
          (e.widget.key! as ValueKey<String>).value.substring('tr_city:'.length),
      ];

  /// The shortcuts shown, in their order ("yaounde>douala").
  List<String> shortcuts(WidgetTester tester) => [
        for (final Element e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('tr_shortcut:'), skipOffstage: false).evaluate())
          (e.widget.key! as ValueKey<String>).value.substring('tr_shortcut:'.length),
      ];

  /// The departures listed, top to bottom.
  List<String> listed(WidgetTester tester) {
    final List<Element> cards = find.byType(TrDepartureCard, skipOffstage: false).evaluate().toList()
      ..sort((a, b) => tester.getTopLeft(find.byWidget(a.widget)).dy.compareTo(tester.getTopLeft(find.byWidget(b.widget)).dy));
    return [for (final Element e in cards) (e.widget as TrDepartureCard).departure.id];
  }

  String trouble(WidgetTester tester) {
    final Object? e = tester.takeException();
    if (e == null) return '';
    final List<Element> overflowing = [
      for (final Element el in find.byWidgetPredicate((w) => w is Flex, skipOffstage: false).evaluate())
        if (el.renderObject!.toStringShort().contains('OVERFLOWING')) el,
    ];
    return [e, for (final Element el in overflowing) el.debugGetCreatorChain(10)].join('\n');
  }

  Future<void> paintAll(WidgetTester tester) async {
    final ScrollPosition p = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    for (int i = 0; i < 60 && p.pixels < p.maxScrollExtent; i++) {
      p.jumpTo(min(p.pixels + 300, p.maxScrollExtent));
      await tester.pump(const Duration(milliseconds: 100));
      expect(trouble(tester), isEmpty, reason: 'at ${p.pixels}');
    }
    p.jumpTo(0);
    await frames(tester, 2);
    expect(trouble(tester), isEmpty);
  }

  testWidgets('a guest: the invitation to log in; no search, no My bus tickets', (tester) async {
    TrService.uidSource = () => '';
    Constant.userModel = null;
    await open(tester);
    expect(key('tr_guest'), findsOneWidget);
    expect(find.text('Log in to book a bus ticket.'), findsOneWidget);
    expect(find.text('Log In'), findsOneWidget);
    expect(key('tr_search'), findsNothing);
    expect(key('tr_my_tickets'), findsNothing);
    expect(find.byType(TrDepartureCard), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no section given: the Travel section is found and named; none at all: Spideli Travel is not open yet', (tester) async {
    await open(tester, noSection: true);
    expect(find.text('Spideli Travel'), findsWidgets);
    expect(key('tr_search'), findsOneWidget);
    expect(shortcuts(tester), ['yaounde>bafoussam', 'yaounde>douala']);

    await db.doc('sections/sec').delete();
    await open(tester, noSection: true);
    expect(key('tr_no_section'), findsOneWidget);
    expect(find.text('Spideli Travel is not open yet.'), findsOneWidget);
    expect(key('tr_search'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the cities and routes served of the customer\'s region: one spelling each, sorted, searchable (case and accents ignored); swap; clear', (tester) async {
    await open(tester, settle: false);
    expect(key('tr_loading'), findsOneWidget, reason: 'the first frame: the skeleton');
    await frames(tester);
    expect(key('tr_loading'), findsNothing);
    expect(searchOf(tester).regionId, 'yde');
    expect(find.text('Book a bus ticket'), findsOneWidget);
    expect(find.text('Routes served'), findsOneWidget);
    expect(shortcuts(tester), ['yaounde>bafoussam', 'yaounde>douala'], reason: 'Douala → Kribi is in Douala, Ngaoundere is off, Garoua another section');
    expect(find.descendant(of: key('tr_choose_cities'), matching: find.text('Choose where you leave from and where you go.')), findsOneWidget);
    expect(find.byType(TrDepartureCard), findsNothing);
    expect(tester.widget<DsIconButton>(key('tr_swap')).onPressed, isNull, reason: 'nothing to swap');

    // Leaving from: Yaounde only (its accented spelling is the same city).
    await tapKey(tester, 'tr_from');
    expect(find.text('Leaving from'), findsWidgets);
    expect(sheetCities(tester), ['Yaounde']);
    await tester.tap(key('tr_city:Yaounde'));
    await frames(tester);
    expect(searchOf(tester).from, 'Yaounde');

    // Going to: Bafoussam, Douala (sorted); the search ignores case and accents.
    await tapKey(tester, 'tr_to');
    expect(sheetCities(tester), ['Bafoussam', 'Douala']);
    final Finder search = find.descendant(of: key('tr_city_search'), matching: find.byType(TextField));
    await tester.enterText(search, 'DOUÂ');
    await frames(tester, 3);
    expect(sheetCities(tester), ['Douala']);
    await tester.enterText(search, 'Kribi');
    await frames(tester, 3);
    expect(sheetCities(tester), isEmpty);
    expect(find.text('No city found.'), findsOneWidget);
    await tester.enterText(search, 'baf');
    await frames(tester, 3);
    await tester.tap(key('tr_city:Bafoussam'));
    await frames(tester);
    expect([searchOf(tester).from, searchOf(tester).to], ['Yaounde', 'Bafoussam']);
    expect(tester.widget<ChoiceChip>(key('tr_shortcut:yaounde>bafoussam')).selected, isTrue);

    await tapKey(tester, 'tr_swap');
    expect([searchOf(tester).from, searchOf(tester).to], ['Bafoussam', 'Yaounde']);
    expect(tester.widget<ChoiceChip>(key('tr_shortcut:yaounde>bafoussam')).selected, isFalse);
    await tapKey(tester, 'tr_from_clear');
    expect([searchOf(tester).from, searchOf(tester).to], [null, 'Yaounde']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no region known: every region\'s cities, routes and departures, under "All regions"', (tester) async {
    await db.doc('users/alice').set({'firstName': 'Alice'});
    await open(tester);
    expect(searchOf(tester).regionId, isNull);
    expect(shortcuts(tester), ['douala>kribi', 'yaounde>bafoussam', 'yaounde>douala']);
    await tapKey(tester, 'tr_from');
    expect(sheetCities(tester), ['Douala', 'Yaounde']);
    await tester.tap(key('tr_city:Yaounde'));
    await frames(tester);
    await tapKey(tester, 'tr_to');
    expect(sheetCities(tester), ['Bafoussam', 'Douala', 'Kribi']);
    await tester.tap(key('tr_city:Douala'));
    await frames(tester);
    await tapKey(tester, 'tr_day_tomorrow');
    expect(find.text('All regions'), findsOneWidget);
    expect(listed(tester), ['d_0700', 'd_dla', 'd_1530'], reason: 'Douala\'s 09:00 too');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a search: the day\'s departures on sale by time, the classes with seats left (a full one greyed), the arrival (+1 the next day); the count', (tester) async {
    await open(tester);
    // A route served fills the cities; today first.
    await tapKey(tester, 'tr_shortcut:yaounde>douala');
    expect([searchOf(tester).from, searchOf(tester).to, searchOf(tester).day], ['Yaounde', 'Douala', DateTime(2026, 12, 22)]);
    expect(tester.widget<ChoiceChip>(key('tr_day_today')).selected, isTrue);
    expect(listed(tester), ['t_1530'], reason: 'today\'s 08:00 has left');
    expect(find.text('1 departure'), findsOneWidget);
    expect(textWith('Departures in'), findsOneWidget);

    await tapKey(tester, 'tr_day_tomorrow');
    expect(searchOf(tester).day, DateTime(2026, 12, 23));
    expect(listed(tester), ['d_0700', 'd_1530'], reason: 'not on sale (QA Voyages), cancelled, Douala\'s, another route or section: not listed');
    expect(find.text('2 departures'), findsOneWidget);
    expect(textWith('Departures on'), findsOneWidget);
    expect(textWith('Wed 23 Dec 2026'), findsOneWidget);
    final Finder c0700 = card('d_0700');
    expect(find.descendant(of: c0700, matching: textWith('07:00')), findsOneWidget);
    expect(find.descendant(of: c0700, matching: textWith('arrives')), findsOneWidget);
    expect(find.descendant(of: c0700, matching: textWith('11:30')), findsOneWidget);
    expect(find.descendant(of: c0700, matching: textWith('(+1)')), findsNothing);
    expect(find.descendant(of: c0700, matching: find.text('4 h 30')), findsOneWidget);
    expect(find.descendant(of: c0700, matching: textWith('QA Express')), findsOneWidget);
    expect(find.descendant(of: c0700, matching: textWith('Mvan')), findsOneWidget);
    expect(find.descendant(of: c0700, matching: textWith('Bonaberi')), findsOneWidget);
    // Standard: 40 left; VIP: full, greyed.
    final Finder std = key('tr_class:d_0700:std');
    final Finder vip = key('tr_class:d_0700:vip');
    expect(find.descendant(of: std, matching: find.text('40 left')), findsOneWidget);
    expect(find.descendant(of: std, matching: textWith('6')), findsWidgets);
    expect(find.descendant(of: vip, matching: find.text('Full')), findsOneWidget);
    final BuildContext ctx = tester.element(vip);
    expect(tester.widget<Text>(find.descendant(of: vip, matching: find.text('Full'))).style?.color, ctx.dsColors.textDisabled);
    expect(tester.widget<Text>(find.descendant(of: std, matching: find.text('40 left'))).style?.color, isNot(ctx.dsColors.textDisabled));
    expect(find.descendant(of: card('d_1530'), matching: find.text('38 left')), findsOneWidget);
    expect(textWith('QA Voyages'), findsNothing);

    // Yaounde → Bafoussam: 22:30, arrives 01:30 the next day.
    await tapKey(tester, 'tr_shortcut:yaounde>bafoussam');
    expect(listed(tester), ['d_baf']);
    expect(find.descendant(of: card('d_baf'), matching: textWith('01:30')), findsOneWidget);
    expect(find.descendant(of: card('d_baf'), matching: textWith('(+1)')), findsOneWidget);
    expect(find.descendant(of: card('d_baf'), matching: find.text('3 h')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the results are live: a new departure comes, a cancelled one goes, a sold seat counts', (tester) async {
    await open(tester);
    await tapKey(tester, 'tr_shortcut:yaounde>douala');
    await tapKey(tester, 'tr_day_tomorrow');
    expect(listed(tester), ['d_0700', 'd_1530']);
    await tester.runAsync(() async {
      await db.doc('tr_departures/d_1200').set(departure(time: '12:30'));
      await db.doc('tr_departures/d_0700').update({'status': 'cancelled'});
      await db.doc('tr_departures/d_1530').update({'booked': {'std': 3}});
    });
    await frames(tester);
    expect(listed(tester), ['d_1200', 'd_1530']);
    expect(find.descendant(of: card('d_1530'), matching: find.text('37 left')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('another day: the picker goes from today to 60 days ahead; an empty day says so', (tester) async {
    await open(tester);
    await tapKey(tester, 'tr_shortcut:yaounde>douala');
    expect(find.text('Choose a day'), findsOneWidget);
    await tapKey(tester, 'tr_day_pick');
    final DatePickerDialog picker = tester.widget<DatePickerDialog>(find.byType(DatePickerDialog));
    expect([picker.firstDate, picker.lastDate, picker.initialDate], [DateTime(2026, 12, 22), DateTime(2027, 2, 20), DateTime(2026, 12, 22)]);
    await tester.tap(find.text('30'));
    await frames(tester, 3);
    await tester.tap(find.text('OK'));
    await frames(tester);
    expect(searchOf(tester).day, DateTime(2026, 12, 30));
    expect(tester.widget<ChoiceChip>(key('tr_day_pick')).selected, isTrue);
    expect(find.descendant(of: key('tr_day_pick'), matching: textWith('Wed 30 Dec 2026')), findsOneWidget);
    expect(key('tr_empty'), findsOneWidget);
    expect(find.text('No departure for this day. Try another date.'), findsOneWidget);
    expect(find.text('0 departures'), findsOneWidget);
    expect(find.byType(TrDepartureCard), findsNothing);
    await tapKey(tester, 'tr_day_tomorrow');
    expect(listed(tester), ['d_0700', 'd_1530']);
    expect(find.text('Choose a day'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the departures not read: the error with Retry, which reads them again', (tester) async {
    final _FailingDb failing = _FailingDb(db);
    TrService.db = failing;
    await open(tester);
    await tapKey(tester, 'tr_shortcut:yaounde>douala');
    expect(key('tr_error'), findsOneWidget);
    expect(find.text('Could not load the departures. Check your connection and try again.'), findsOneWidget);
    failing.failDepartures = false;
    await tester.tap(find.descendant(of: key('tr_error'), matching: find.text('Try again')));
    await frames(tester);
    expect(key('tr_error'), findsNothing);
    expect(listed(tester), ['t_1530']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no route in the customer\'s region: it says so, no search', (tester) async {
    await db.doc('users/alice').set({'firstName': 'Alice', 'regionIds': ['dla']});
    await db.doc('tr_routes/r4').update({'active': false});
    await open(tester);
    expect(key('tr_no_routes'), findsOneWidget);
    expect(find.text('No bus route is open in your region yet.'), findsOneWidget);
    expect(key('tr_search'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Choose opens the departure\'s page; See the departures asks the city first; My bus tickets opens the list', (tester) async {
    await open(tester);
    await tapKey(tester, 'tr_see');
    expect(sheetCities(tester), ['Yaounde'], reason: 'no city chosen: Leaving from opens');
    await tester.tap(key('tr_city:Yaounde'));
    await frames(tester);
    await tapKey(tester, 'tr_day_tomorrow');
    await tapKey(tester, 'tr_see');
    expect(listed(tester), ['d_0700', 'd_1530', 'd_baf'], reason: 'from Yaounde to anywhere');
    await tapKey(tester, 'tr_choose:d_0700');
    final TravelDepartureScreen page = tester.widget<TravelDepartureScreen>(find.byType(TravelDepartureScreen));
    expect([page.departureId, page.section?.id], ['d_0700', 'sec']);
    Get.back();
    await frames(tester);

    expect(find.byTooltip('My bus tickets'), findsOneWidget);
    await tapKey(tester, 'tr_my_tickets');
    expect(find.byType(MyTravelTicketsScreen), findsOneWidget);
    expect(tester.widget<MyTravelTicketsScreen>(find.byType(MyTravelTicketsScreen)).section?.id, 'sec');
    Get.back();
    await frames(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('French: the words of the search, the days, the results', (tester) async {
    await open(tester, locale: const Locale('fr', 'FR'));
    expect(find.text('Réserver un billet de bus'), findsOneWidget);
    expect(find.text('Départ de'), findsOneWidget);
    expect(find.text('Destination'), findsOneWidget);
    expect(find.text('Trajets desservis'), findsOneWidget);
    expect(find.text('Voir les départs'), findsOneWidget);
    expect(find.text("Aujourd'hui"), findsOneWidget);
    expect(find.text('Demain'), findsOneWidget);
    expect(find.text(frFR['Choose a day']!), findsOneWidget);
    expect(find.byTooltip('Mes billets de bus'), findsOneWidget);
    await tapKey(tester, 'tr_shortcut:yaounde>douala');
    await tapKey(tester, 'tr_day_tomorrow');
    expect(find.text('2 départs'), findsOneWidget);
    // Seats free, not "Plus que 40" ("only 40 more": the shared events word).
    expect(find.descendant(of: card('d_0700'), matching: find.text('40 places libres')), findsOneWidget);
    expect(find.descendant(of: card('d_0700'), matching: textWith('Plus que')), findsNothing);
    expect(find.descendant(of: card('d_0700'), matching: find.text('Complet')), findsOneWidget);
    expect(find.descendant(of: card('d_0700'), matching: textWith('arrivée')), findsOneWidget);
    expect(find.descendant(of: card('d_0700'), matching: find.text(frFR['Choose']!)), findsOneWidget);
    await tapKey(tester, 'tr_day_today');
    await tapKey(tester, 'tr_shortcut:yaounde>bafoussam');
    expect(find.text('Aucun départ ce jour-là. Essayez une autre date.'), findsOneWidget);
    // "0 départ": French counts nothing in the singular.
    expect(find.text('0 départ'), findsOneWidget);
    expect(find.text('0 départs'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Arabic, dark: right to left: Leaving from on the right of the swap, the cards in Arabic', (tester) async {
    await open(tester, locale: const Locale('ar', 'AR'), dark: true);
    expect(find.text(arAR['Book a bus ticket']!), findsWidgets);
    expect(tester.getCenter(key('tr_from')).dx, greaterThan(tester.getCenter(key('tr_swap')).dx));
    expect(tester.getCenter(key('tr_day_today')).dx, greaterThan(tester.getCenter(key('tr_day_tomorrow')).dx));
    await tapKey(tester, 'tr_shortcut:yaounde>douala');
    await tapKey(tester, 'tr_day_tomorrow');
    final Finder c0700 = card('d_0700');
    expect(find.descendant(of: c0700, matching: find.text(arAR['tr_class_full']!)), findsOneWidget);
    expect(find.descendant(of: c0700, matching: find.text(arAR['Choose']!)), findsOneWidget);
    // From → to reads right to left: Yaounde on the right.
    final Finder from = find.descendant(of: c0700, matching: textWith('Yaounde'));
    final Finder to = find.descendant(of: c0700, matching: textWith('Douala'));
    expect(tester.getCenter(from).dx, greaterThan(tester.getCenter(to).dx));
    expect(tester.takeException(), isNull);
  });

  // 320 dp at 1.3x text with the test font (letters 1em wide).
  for (final (String name, Locale locale, bool dark) in [
    ('English', const Locale('en', 'US'), false),
    ('French, dark', const Locale('fr', 'FR'), true),
    ('Arabic, dark', const Locale('ar', 'AR'), true),
  ]) {
    testWidgets('320 dp at 1.3x text, $name: the search, the routes and the cards fit', (tester) async {
      await open(tester, locale: locale, dark: dark, size: const Size(320, 640), textScale: 1.3);
      expect(trouble(tester), isEmpty);
      await tapKey(tester, 'tr_shortcut:yaounde>douala');
      await tapKey(tester, 'tr_day_tomorrow');
      expect([card('d_0700'), card('d_1530')], everyElement(findsOneWidget));
      await paintAll(tester);
      await tapKey(tester, 'tr_to');
      expect(trouble(tester), isEmpty);
    });
  }

  // Then with the app's font and its real letter widths: no word of the
  // app's is cut. Last in the file: a font, once loaded, stays.
  for (final (String name, Locale locale, bool dark) in [
    ('French, dark', const Locale('fr', 'FR'), true),
    ('Arabic', const Locale('ar', 'AR'), false),
    ('English', const Locale('en', 'US'), false),
  ]) {
    testWidgets('320 dp at 1.3x text with the app\'s font, $name: nothing overflows, no word is cut', (tester) async {
      await tester.runAsync(() async {
        final FontLoader font = FontLoader(AppThemeData.fontFamily);
        for (final String weight in ['regular', 'medium', 'semi_bold', 'bold']) {
          font.addFont(Future.value(ByteData.sublistView(File('assets/fonts/essential_sans_$weight.otf').readAsBytesSync())));
        }
        await font.load();
      });
      await open(tester, locale: locale, dark: dark, size: const Size(320, 640), textScale: 1.3);
      await tapKey(tester, 'tr_shortcut:yaounde>bafoussam');
      await tapKey(tester, 'tr_day_tomorrow');
      expect(trouble(tester), isEmpty);
      expect(card('d_baf'), findsOneWidget);
      final List<String> cut = [
        for (final Element e in find.byType(RichText, skipOffstage: false).evaluate())
          if ((e.renderObject! as RenderParagraph).didExceedMaxLines) (e.widget as RichText).text.toPlainText(),
      ];
      expect(cut, isEmpty, reason: '$name: cut: $cut');
      await paintAll(tester);
    });
  }
}

/// The app's fake Firestore, but a day's departures cannot be read while
/// [failDepartures].
class _FailingDb implements FirebaseFirestore {
  final FirebaseFirestore inner;
  bool failDepartures = true;

  _FailingDb(this.inner);

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => path == TrCollections.departures && failDepartures ? _FailingCol(path) : inner.collection(path);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _FailingCol implements CollectionReference<Map<String, dynamic>> {
  @override
  final String path;

  _FailingCol(this.path);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #where) return this;
    if (invocation.memberName == #snapshots) {
      return Stream<QuerySnapshot<Map<String, dynamic>>>.error(FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'));
    }
    return super.noSuchMethod(invocation);
  }
}
