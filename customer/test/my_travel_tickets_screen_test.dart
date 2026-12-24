import 'dart:async';
import 'dart:convert';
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
import 'package:customer/screen_ui/travel/travel_ticket_screen.dart';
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

/// My bus tickets (APP-SPEC-TR-TRAVEL 3.3; design .qa/specs/TRAVEL-DESIGN.md
/// T-D7): the customer's own tickets, live, the latest departure first, each
/// with from → to, the day and time, the company, the code, the state, the
/// passengers and what was paid; a tap opens the ticket. A guest, the
/// skeleton, the empty list, the error with Retry, the copies kept on the
/// phone offline (never another customer's). English, French, Arabic right
/// to left in dark, 320 dp at 1.3x text.
void main() {
  late FakeFirebaseFirestore db;
  final DateTime now = DateTime(2026, 12, 22, 10);
  UserModel? userBefore;

  Map<String, dynamic> ticket(
    String code, {
    String customer = 'alice',
    String status = 'booked',
    required DateTime at,
    DateTime? validUntil,
    int passengers = 1,
    num paid = 6000,
    String date = '2026-12-23',
    String time = '07:00',
  }) =>
      {
        'code': code,
        'customerId': customer,
        'status': status,
        'departureId': 'r1_${code.toLowerCase()}',
        'departureDate': date,
        'departureTime': time,
        'departAt': Timestamp.fromDate(at),
        'validUntil': Timestamp.fromDate(validUntil ?? now.add(const Duration(days: 20))),
        'companyName': 'QA Express',
        'from': {'city': 'Yaounde', 'place': 'Mvan'},
        'to': {'city': 'Douala', 'place': 'Akwa'},
        'classKey': 'std',
        'className': 'Standard',
        'currency': 'XAF',
        'regionId': 'yde',
        'paidTotal': paid,
        'passengers': [
          for (int i = 1; i <= passengers; i++) {'number': i, 'name': 'Passenger $i', 'phone': '+23760000000$i', 'class': 'std'},
        ],
      };

  /// Alice's tickets in every state (PLAN_TR TR-D7), Bob's, and a counter
  /// ticket (no customer).
  Future<void> seed() async {
    final Map<String, Map<String, dynamic>> all = {
      'TRV-QARBKD': ticket('TRV-QARBKD', at: now.add(const Duration(days: 5)), date: '2026-12-27', time: '15:30', paid: 11000),
      'TRV-QARFND': ticket('TRV-QARFND', status: 'refunded', at: now.add(const Duration(days: 4)), passengers: 2, paid: 12000),
      'TRV-QABKED': ticket('TRV-QABKED', at: now.add(const Duration(days: 3)), passengers: 2, paid: 12500),
      'TRV-QACNCL': ticket('TRV-QACNCL', status: 'open', at: now.add(const Duration(days: 2))),
      'TRV-QAMSSD': ticket('TRV-QAMSSD', at: now.subtract(const Duration(days: 2))),
      'TRV-QAUSED': ticket('TRV-QAUSED', status: 'boarded', at: now.subtract(const Duration(days: 5))),
      'TRV-QAXPBK': ticket('TRV-QAXPBK', at: now.subtract(const Duration(days: 33)), validUntil: now.subtract(const Duration(days: 3))),
      'TRV-QAXPRD': ticket('TRV-QAXPRD', status: 'open', at: now.subtract(const Duration(days: 35)), validUntil: now.subtract(const Duration(days: 5))),
      'TRV-QABENK': ticket('TRV-QABENK', customer: 'ben', at: now.add(const Duration(days: 1))),
      'TRV-QACNTR': {...ticket('TRV-QACNTR', at: now.add(const Duration(days: 3))), 'customerId': null, 'channel': 'counter'},
    };
    for (final MapEntry<String, Map<String, dynamic>> e in all.entries) {
      await db.doc('tr_bookings/${e.key}').set(e.value);
    }
  }

  const List<String> aliceOrder = ['TRV-QARBKD', 'TRV-QARFND', 'TRV-QABKED', 'TRV-QACNCL', 'TRV-QAMSSD', 'TRV-QAUSED', 'TRV-QAXPBK', 'TRV-QAXPRD'];

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    TrService.db = null;
    TrService.uidSource = () => 'alice';
    TrService.now = () => now;
    TrService.pickedRegionSource = () => null;
    MyTravelTicketsScreen.ticketsSource = TrService.watchMyTickets;
    NetworkMonitor.probe = () async => true;
    NetworkMonitor.offline.value = false;
    TransactionGuard.reset();
    EasyLoading.instance
      ..animationDuration = Duration.zero
      ..displayDuration = const Duration(milliseconds: 1);
    userBefore = Constant.userModel;
    Constant.userModel = UserModel(id: 'alice', firstName: 'Alice');
    Constant.sectionConstantModel = null;
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    await db.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'symbol': 'FCFA', 'decimal_degits': 0, 'isActive': true});
    await db.doc('regions/yde').set({'id': 'yde', 'name': 'Yaounde', 'countryCode': 'CM', 'currencyId': 'xaf', 'publish': true});
  });

  tearDown(() {
    Constant.userModel = userBefore;
    MyTravelTicketsScreen.ticketsSource = TrService.watchMyTickets;
  });

  Future<void> frames(WidgetTester tester, [int n = 10]) async {
    for (int i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(
    WidgetTester tester, {
    SectionModel? section,
    Locale locale = const Locale('en', 'US'),
    bool dark = false,
    Size size = const Size(390, 3000),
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
        home: MyTravelTicketsScreen(section: section),
      ),
    );
    if (settle) await frames(tester);
  }

  Finder key(String k) => find.byKey(Key(k), skipOffstage: false);

  Finder textWith(String part) => find.textContaining(part, skipOffstage: false);

  Finder inCard(String code, Finder f) => find.descendant(of: key('tr_ticket:$code'), matching: f);

  /// The codes listed, top to bottom.
  List<String> listed(WidgetTester tester) {
    final List<(double, String)> cards = [
      for (final Element e in find.byType(TrTicketCard, skipOffstage: false).evaluate())
        (tester.getTopLeft(find.byWidget(e.widget, skipOffstage: false)).dy, (e.widget as TrTicketCard).ticket.code),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final c in cards) c.$2];
  }

  String chipOf(WidgetTester tester, String code) => tester.widget<DsStatusChip>(inCard(code, find.byType(DsStatusChip))).label;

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

  testWidgets('the customer\'s tickets, latest departure first, each with its state; never another customer\'s nor a counter ticket', (tester) async {
    await seed();
    await open(tester);
    expect(listed(tester), aliceOrder);
    expect([for (final String c in aliceOrder) chipOf(tester, c)], [
      'Booked',
      'Refunded',
      'Booked',
      'Cancelled, to rebook',
      'Missed, to rebook',
      'Used',
      'Expired',
      'Expired',
    ]);
    expect(key('tr_ticket:TRV-QABENK'), findsNothing);
    expect(key('tr_ticket:TRV-QACNTR'), findsNothing);
    expect(textWith('+2376'), findsNothing, reason: 'no phone on a card');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a card: from → to, the day and time, the company, the code, the passengers and what was paid', (tester) async {
    await seed();
    await open(tester);
    const String c = 'TRV-QABKED';
    expect(inCard(c, textWith('QABKED')), findsOneWidget, reason: 'the code (word joiners after its hyphen)');
    expect(inCard(c, find.text('Yaounde')), findsOneWidget);
    expect(inCard(c, find.text('Douala')), findsOneWidget);
    expect(inCard(c, textWith('23 Dec 2026')), findsOneWidget);
    expect(inCard(c, textWith('07:00')), findsOneWidget);
    expect(inCard(c, textWith('QA Express')), findsOneWidget);
    expect(inCard(c, find.text('2 passengers')), findsOneWidget);
    final TrBooking b = TrBooking.fromJson(ticket(c, at: now), id: c);
    expect(inCard(c, find.text(trTicketMoney(12500, b))), findsOneWidget);
    expect(trTicketMoney(12500, b), allOf(contains('12'), contains('500'), contains('FCFA')));
    expect(inCard('TRV-QARBKD', find.text('1 passenger')), findsOneWidget);
    expect(inCard('TRV-QARBKD', textWith('15:30')), findsOneWidget);
    // In the spec's order (3.3): from → to, the day and time, the company,
    // the code and the state, the passengers and the amount.
    double top(Finder f) => tester.getTopLeft(f.first).dy;
    final List<double> tops = [
      top(inCard(c, find.text('Yaounde'))),
      top(inCard(c, textWith('07:00'))),
      top(inCard(c, textWith('QA Express'))),
      top(inCard(c, textWith('QABKED'))),
      top(inCard(c, find.text('2 passengers'))),
    ];
    expect(tops, orderedEquals([...tops]..sort()), reason: 'top to bottom: $tops');
    expect(top(inCard(c, find.byType(DsStatusChip))), greaterThan(top(inCard(c, textWith('QA Express')))));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tap opens the ticket', (tester) async {
    await seed();
    await open(tester);
    await tester.tap(key('tr_ticket:TRV-QABKED'));
    await frames(tester);
    expect(find.byType(TravelTicketScreen), findsOneWidget);
    expect(tester.widget<TravelTicketScreen>(find.byType(TravelTicketScreen)).code, 'TRV-QABKED');
    expect(tester.widget<TravelTicketScreen>(find.byType(TravelTicketScreen)).toast, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('live: a ticket booked on the website shows at once in its place; a state change follows', (tester) async {
    await seed();
    await open(tester);
    await tester.runAsync(() => db.doc('tr_bookings/TRV-NEWNEW').set(ticket('TRV-NEWNEW', at: now.add(const Duration(days: 10)))));
    await frames(tester);
    expect(listed(tester).first, 'TRV-NEWNEW');
    await tester.runAsync(() => db.doc('tr_bookings/TRV-QABKED').update({'status': 'boarded'}));
    await frames(tester);
    expect(chipOf(tester, 'TRV-QABKED'), 'Used');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the skeleton while the list loads; the empty list says what shows there', (tester) async {
    final StreamController<List<TrBooking>> silent = StreamController<List<TrBooking>>.broadcast();
    addTearDown(silent.close);
    MyTravelTicketsScreen.ticketsSource = () => silent.stream;
    await open(tester);
    expect(key('tr_tickets_loading'), findsOneWidget);
    silent.add(const []);
    await frames(tester);
    expect(key('tr_tickets_loading'), findsNothing);
    expect(key('tr_tickets_empty'), findsOneWidget);
    expect(find.text('No bus tickets yet'), findsOneWidget);
    expect(find.text('The tickets you book show here.'), findsOneWidget);
    // On the fake Firestore: another customer's ticket only, still empty.
    MyTravelTicketsScreen.ticketsSource = TrService.watchMyTickets;
    await db.doc('tr_bookings/TRV-QABENK').set(ticket('TRV-QABENK', customer: 'ben', at: now.add(const Duration(days: 1))));
    await open(tester);
    expect(key('tr_tickets_empty'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the list cannot be read: the error with Retry, which reads again', (tester) async {
    await seed();
    MyTravelTicketsScreen.ticketsSource = () => Stream<List<TrBooking>>.error(FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'));
    await open(tester);
    expect(key('tr_tickets_error'), findsOneWidget);
    expect(find.text('Could not load your tickets. Check your connection and try again.'), findsOneWidget);
    expect(find.byType(TrTicketCard), findsNothing);
    MyTravelTicketsScreen.ticketsSource = TrService.watchMyTickets;
    await tester.tap(find.descendant(of: key('tr_tickets_error'), matching: find.byType(DsButton)));
    await frames(tester);
    expect(key('tr_tickets_error'), findsNothing);
    expect(listed(tester), aliceOrder);
    expect(tester.takeException(), isNull);
  });

  testWidgets('offline: the copies kept of the customer\'s tickets show under "Saved copy — you are offline"; never another customer\'s', (tester) async {
    await TrService.saveTicketCopy(TrBooking.fromJson(ticket('TRV-QABKED', at: now.add(const Duration(days: 3)), passengers: 2), id: 'TRV-QABKED'));
    await TrService.saveTicketCopy(TrBooking.fromJson(ticket('TRV-QAUSED', status: 'boarded', at: now.subtract(const Duration(days: 5))), id: 'TRV-QAUSED'));
    // A copy left by another account signed in before on this phone.
    await Preferences.setString(TrService.copyKey('TRV-QABENK'), jsonEncode(TrBooking.fromJson(ticket('TRV-QABENK', customer: 'ben', at: now), id: 'TRV-QABENK').toCache(savedAt: now)));
    await Preferences.setString(TrService.copiesKey, jsonEncode(['TRV-QABENK', ...TrService.savedCodes()]));
    MyTravelTicketsScreen.ticketsSource = () => Stream<List<TrBooking>>.error(FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'));
    await open(tester);
    expect(find.descendant(of: key('tr_tickets_offline'), matching: find.text('Saved copy — you are offline')), findsOneWidget);
    expect(listed(tester), ['TRV-QABKED', 'TRV-QAUSED']);
    expect(key('tr_ticket:TRV-QABENK'), findsNothing);
    // A copy opens its ticket (which shows the copy too).
    await tester.tap(key('tr_ticket:TRV-QABKED'));
    await frames(tester);
    expect(tester.widget<TravelTicketScreen>(find.byType(TravelTicketScreen)).code, 'TRV-QABKED');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a guest: the Log in state, nothing read', (tester) async {
    TrService.uidSource = () => '';
    Constant.userModel = null;
    bool read = false;
    MyTravelTicketsScreen.ticketsSource = () {
      read = true;
      return const Stream.empty();
    };
    await open(tester);
    expect(key('tr_guest'), findsOneWidget);
    expect(find.text('Log in to book a bus ticket.'), findsOneWidget);
    expect(find.text('Log In'), findsOneWidget);
    expect(find.byType(TrTicketCard), findsNothing);
    expect(read, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the section, when given, is named under the title; from a push there is none and the list shows', (tester) async {
    await seed();
    await open(tester, section: SectionModel(id: 'sec', name: 'Spideli Travel', serviceTypeFlag: travelFlag));
    expect(find.text('Spideli Travel'), findsOneWidget);
    await open(tester);
    expect(find.text('Spideli Travel'), findsNothing);
    expect(listed(tester), aliceOrder);
    expect(Constant.sectionConstantModel, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('French: the title, the states and the passengers in French', (tester) async {
    await seed();
    await open(tester, locale: const Locale('fr', 'FR'));
    expect(find.text('Mes billets de bus'), findsOneWidget);
    expect(chipOf(tester, 'TRV-QABKED'), frFR['tr_state_booked']);
    expect(chipOf(tester, 'TRV-QACNCL'), frFR['tr_state_cancelled']);
    expect(chipOf(tester, 'TRV-QAMSSD'), frFR['tr_state_missed']);
    expect(chipOf(tester, 'TRV-QAUSED'), frFR['tr_state_used']);
    expect(chipOf(tester, 'TRV-QAXPRD'), frFR['tr_state_expired']);
    expect(chipOf(tester, 'TRV-QARFND'), frFR['tr_state_refunded']);
    expect(find.descendant(of: key('tr_ticket:TRV-QABKED'), matching: find.text(frFR['@n passengers']!.replaceAll('@n', '2'))), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Arabic in dark: right to left, the states in Arabic', (tester) async {
    await seed();
    await open(tester, locale: const Locale('ar', 'AR'), dark: true);
    final BuildContext card = tester.element(key('tr_ticket:TRV-QABKED'));
    expect(Directionality.of(card), TextDirection.rtl);
    expect(Theme.of(card).brightness, Brightness.dark);
    expect(find.text(arAR['My bus tickets']!), findsOneWidget);
    expect(chipOf(tester, 'TRV-QABKED'), arAR['tr_state_booked']);
    expect(chipOf(tester, 'TRV-QARFND'), arAR['tr_state_refunded']);
    final Finder passengers = find.descendant(of: key('tr_ticket:TRV-QABKED'), matching: find.text(arAR['@n passengers']!.replaceAll('@n', '2')));
    expect(passengers, findsOneWidget);
    expect(tester.getRect(passengers).right, greaterThan(300), reason: 'starts on the right');
    expect(tester.takeException(), isNull);
  });

  // 320 dp at 1.3x text with the test font (letters 1em wide).
  for (final (String name, Locale locale, bool dark) in [
    ('English', const Locale('en', 'US'), false),
    ('French', const Locale('fr', 'FR'), false),
    ('Arabic, dark', const Locale('ar', 'AR'), true),
  ]) {
    testWidgets('320 dp at 1.3x text, $name: every card fits', (tester) async {
      await seed();
      await open(tester, locale: locale, dark: dark, size: const Size(320, 640), textScale: 1.3);
      expect(trouble(tester), isEmpty);
      expect(find.byType(TrTicketCard, skipOffstage: false), findsWidgets);
      await paintAll(tester);
    });
  }

  // Then with the app's font and its real letter widths. Last in the file.
  for (final (String name, Locale locale, bool dark) in [
    ('French, dark', const Locale('fr', 'FR'), true),
    ('Arabic', const Locale('ar', 'AR'), false),
  ]) {
    testWidgets('320 dp at 1.3x text with the app\'s font, $name: nothing overflows, no word cut', (tester) async {
      await tester.runAsync(() async {
        final FontLoader font = FontLoader(AppThemeData.fontFamily);
        for (final String weight in ['regular', 'medium', 'semi_bold', 'bold']) {
          font.addFont(Future.value(ByteData.sublistView(File('assets/fonts/essential_sans_$weight.otf').readAsBytesSync())));
        }
        await font.load();
      });
      await seed();
      await open(tester, locale: locale, dark: dark, size: const Size(320, 640), textScale: 1.3);
      expect(trouble(tester), isEmpty);
      final List<String> cut = [
        for (final Element e in find.byType(RichText).evaluate())
          if ((e.renderObject! as RenderParagraph).didExceedMaxLines) (e.widget as RichText).text.toPlainText(),
      ];
      expect(cut, isEmpty, reason: name);
      await paintAll(tester);
    });
  }
}
