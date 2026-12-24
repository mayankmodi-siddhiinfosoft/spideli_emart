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
import 'package:customer/screen_ui/finance/finance_topup_screen.dart';
import 'package:customer/screen_ui/travel/travel_departure_screen.dart';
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

/// A departure's page (APP-SPEC-TR-TRAVEL 3.2; design
/// .qa/specs/TRAVEL-DESIGN.md T-D1, T-D4, T-D6): the route, the day, leaving
/// and arriving with the places (+1 the next day), the duration, the
/// company, the classes with their price and seats left (a full one
/// greyed), the spec's text, and Book and pay, which opens the website's
/// departure page with the customer's token only when the departure is on
/// sale; off, with the reason, when cancelled (and the company's reason),
/// left, not on sale, full or missing; live; a guest; English, French,
/// Arabic right to left, dark, 320 dp at 1.3x text.
void main() {
  late FakeFirebaseFirestore db;
  final DateTime now = DateTime(2026, 12, 22, 10);
  final SectionModel section = SectionModel(id: 'sec', name: 'Spideli Travel', serviceTypeFlag: travelFlag, regionIds: ['yde']);
  UserModel? userBefore;
  final List<FinanceTopupScreen> opened = [];
  const Map<String, String> bearer = {'Authorization': 'Bearer tok'};

  Map<String, dynamic> departure({
    String time = '07:00',
    DateTime? at,
    String to = 'Douala',
    int duration = 270,
    String status = 'scheduled',
    Map<String, int> booked = const {'std': 0, 'vip': 20},
    String company = 'QA Express',
    bool? onSale,
    String cancelReason = '',
  }) {
    final List<String> hm = time.split(':');
    return {
      'sectionId': 'sec',
      'regionId': 'yde',
      'routeId': 'r1',
      'companyId': 'qa_express',
      'currency': 'XAF',
      'date': '2026-12-23',
      'time': time,
      'departAt': Timestamp.fromDate(at ?? DateTime(2026, 12, 23, int.parse(hm[0]), int.parse(hm[1]))),
      'status': status,
      if (cancelReason.isNotEmpty) 'cancelReason': cancelReason,
      'durationMin': duration,
      'from': {'city': 'Yaounde', 'place': 'Mvan'},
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
    opened.clear();
    websiteIdToken = () async => 'tok';
    openWebsitePage = (browser) async {
      opened.add(browser);
      return null;
    };
    await db.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'symbol': 'FCFA', 'decimal_degits': 0, 'isActive': true});
    await db.doc('regions/yde').set({'id': 'yde', 'name': 'Yaounde', 'countryCode': 'CM', 'currencyId': 'xaf', 'publish': true});
    await db.doc('sections/sec').set({'name': 'Spideli Travel', 'serviceTypeFlag': travelFlag, 'isActive': true, 'regionIds': ['yde']});
    await db.doc('users/alice').set({'firstName': 'Alice', 'regionIds': ['yde']});
    await db.doc('tr_departures/d_0700').set(departure());
    await db.doc('tr_departures/d_baf').set(departure(time: '22:30', to: 'Bafoussam', duration: 180));
    await db.doc('tr_departures/d_cncl').set(departure(status: 'cancelled', cancelReason: 'Road closed'));
    await db.doc('tr_departures/d_left').set(departure(time: '08:00', at: DateTime(2026, 12, 22, 8)));
    await db.doc('tr_departures/d_departed').set(departure(status: 'departed'));
    await db.doc('tr_departures/d_voy').set(departure(company: 'QA Voyages', onSale: false));
    await db.doc('tr_departures/d_full').set(departure(booked: const {'std': 40, 'vip': 25}));
  });

  tearDown(() {
    Constant.userModel = userBefore;
    TrService.db = null;
    websiteIdToken = () async => null;
    openWebsitePage = (browser) async => await Get.to<Map<String, dynamic>?>(() => browser);
  });

  Future<void> frames(WidgetTester tester, [int n = 10]) async {
    for (int i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// EasyLoading is one for the whole file: its loader and toasts run out
  /// before the next step.
  Future<void> idle(WidgetTester tester) async {
    bool over = false;
    EasyLoading.dismiss(animation: false).whenComplete(() => over = true);
    for (int i = 0; i < 100 && !(over && !EasyLoading.isShow); i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    expect(over && !EasyLoading.isShow, isTrue, reason: 'no loader or toast left');
  }

  Future<void> open(
    WidgetTester tester, {
    String id = 'd_0700',
    Locale locale = const Locale('en', 'US'),
    bool dark = false,
    Size size = const Size(390, 1800),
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
        home: TravelDepartureScreen(departureId: id, section: section),
      ),
    );
    if (settle) await frames(tester);
  }

  Finder key(String k) => find.byKey(Key(k), skipOffstage: false);

  Finder textWith(String part) => find.textContaining(part, skipOffstage: false);

  DsButton book(WidgetTester tester) => tester.widget<DsButton>(key('tr_book'));

  Future<void> tapBook(WidgetTester tester) async {
    await tester.tap(key('tr_book'), warnIfMissed: false);
    await frames(tester);
    await idle(tester);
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

  testWidgets('on sale: the route, the day, leaving and arriving, the company, the classes (a full one greyed), the text; Book and pay opens the website\'s page with the token', (tester) async {
    await open(tester, settle: false);
    expect(key('tr_dep_loading'), findsOneWidget, reason: 'the first frame: the skeleton');
    await frames(tester);
    final Finder summary = key('tr_dep_summary');
    expect(find.descendant(of: key('tr_dep_route'), matching: textWith('Yaounde')), findsOneWidget);
    expect(find.descendant(of: key('tr_dep_route'), matching: textWith('Douala')), findsOneWidget);
    expect(find.descendant(of: summary, matching: textWith('Wed 23 Dec 2026')), findsOneWidget);
    final Finder leave = key('tr_dep_leave');
    expect(find.descendant(of: leave, matching: find.text('Departure')), findsOneWidget);
    expect(find.descendant(of: leave, matching: textWith('07:00')), findsOneWidget);
    expect(find.descendant(of: leave, matching: textWith('Yaounde, Mvan')), findsOneWidget);
    final Finder arrive = key('tr_dep_arrive');
    expect(find.descendant(of: arrive, matching: find.text('Arrival')), findsOneWidget);
    expect(find.descendant(of: arrive, matching: textWith('11:30')), findsOneWidget);
    expect(find.descendant(of: arrive, matching: textWith('+1')), findsNothing);
    expect(find.descendant(of: arrive, matching: textWith('Douala, Bonaberi')), findsOneWidget);
    expect(find.descendant(of: summary, matching: find.text('4 h 30')), findsOneWidget);
    expect(find.descendant(of: key('tr_dep_company'), matching: textWith('QA Express')), findsOneWidget);
    final Finder std = key('tr_class:d_0700:std');
    final Finder vip = key('tr_class:d_0700:vip');
    expect(find.descendant(of: std, matching: find.text('40 left')), findsOneWidget);
    expect(find.descendant(of: std, matching: textWith('Standard')), findsOneWidget);
    expect(find.descendant(of: vip, matching: find.text('Full')), findsOneWidget);
    expect(tester.widget<Text>(find.descendant(of: vip, matching: find.text('Full'))).style?.color, tester.element(vip).dsColors.textDisabled);
    expect(find.descendant(of: key('tr_dep_notice'), matching: textWith('One ticket for all the passengers, each with their seat number.')), findsOneWidget);
    // Book and pay in the bottom bar, with what comes next; no reason.
    expect(find.descendant(of: find.byType(DsStickyBar), matching: key('tr_book')), findsOneWidget);
    expect(find.descendant(of: find.byType(DsStickyBar), matching: find.text('Book and pay')), findsOneWidget);
    expect(find.text('You choose the class and the passengers on the next page, then pay.'), findsOneWidget);
    expect(key('tr_book_reason'), findsNothing);
    expect(book(tester).onPressed, isNotNull);

    await tapBook(tester);
    final FinanceTopupScreen b = opened.single;
    expect([b.page, b.headers, b.barTitle], [Uri.parse('https://spideli.com/travel/departure/d_0700'), bearer, 'Book and pay']);
    expect(find.byType(TravelDepartureScreen), findsOneWidget, reason: 'left before paying: the page stays');
    expect(tester.takeException(), isNull);
  });

  testWidgets('arriving the next day: 01:30 with +1, 3 h', (tester) async {
    await open(tester, id: 'd_baf');
    expect(find.descendant(of: key('tr_dep_arrive'), matching: textWith('01:30')), findsOneWidget);
    expect(find.descendant(of: key('tr_dep_arrive'), matching: textWith('+1')), findsOneWidget);
    expect(find.descendant(of: key('tr_dep_summary'), matching: find.text('3 h')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('arriving two days later: +2, not +1 (23 Dec 2026)', (tester) async {
    // 22:30 + 27 h 30 = 02:00 two days after the departure's day.
    await tester.runAsync(() => db.doc('tr_departures/d_long').set(departure(time: '22:30', to: 'Bafoussam', duration: 27 * 60 + 30)));
    await open(tester, id: 'd_long');
    expect(find.descendant(of: key('tr_dep_arrive'), matching: textWith('02:00')), findsOneWidget);
    expect(find.descendant(of: key('tr_dep_arrive'), matching: textWith('+2')), findsOneWidget);
    expect(find.descendant(of: key('tr_dep_arrive'), matching: textWith('+1')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final (String id, String reason) in [
    ('d_cncl', 'This departure was cancelled by the company.'),
    ('d_left', 'This departure has left.'),
    ('d_departed', 'This departure has left.'),
    ('d_voy', 'This departure is not on sale any more.'),
    ('d_full', 'This departure is full.'),
  ]) {
    testWidgets('$id: Book is off with "$reason"; nothing opens', (tester) async {
      await open(tester, id: id);
      expect(key('tr_dep_summary'), findsOneWidget, reason: 'the departure shows all the same');
      expect(tester.widget<Text>(key('tr_book_reason')).data, reason);
      expect(book(tester).onPressed, isNull);
      expect(key('tr_book_hint'), findsNothing);
      if (id == 'd_cncl') {
        expect(tester.widget<Text>(key('tr_cancel_reason')).data, contains('Road closed'));
      } else {
        expect(key('tr_cancel_reason'), findsNothing);
      }
      if (id == 'd_full') expect(find.text('Full'), findsNWidgets(2));
      await tapBook(tester);
      expect(opened, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('missing: "This departure is not available." and Book off', (tester) async {
    await open(tester, id: 'nope');
    expect(key('tr_dep_missing'), findsOneWidget);
    expect(find.text('This departure is not available.'), findsOneWidget);
    expect(book(tester).onPressed, isNull);
    await tapBook(tester);
    expect(opened, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('live: the company cancels while the page is open: the reason, Book off; sold seats count', (tester) async {
    await open(tester);
    expect(book(tester).onPressed, isNotNull);
    await tester.runAsync(() => db.doc('tr_departures/d_0700').update({'booked': {'std': 3, 'vip': 20}}));
    await frames(tester);
    expect(find.descendant(of: key('tr_class:d_0700:std'), matching: find.text('37 left')), findsOneWidget);
    await tester.runAsync(() => db.doc('tr_departures/d_0700').update({'status': 'cancelled', 'cancelReason': 'Bus broken'}));
    await frames(tester);
    expect(tester.widget<Text>(key('tr_book_reason')).data, 'This departure was cancelled by the company.');
    expect(tester.widget<Text>(key('tr_cancel_reason')).data, contains('Bus broken'));
    expect(book(tester).onPressed, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('on sale on the phone but not on the server any more: Book refuses before opening', (tester) async {
    await open(tester);
    // The stream has not caught up (the change is on the server only).
    TrService.db = _ServerSays(db, {'status': 'cancelled'});
    await tapBook(tester);
    expect(opened, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a guest: the invitation to log in, no Book, nothing read', (tester) async {
    TrService.uidSource = () => '';
    Constant.userModel = null;
    await open(tester);
    expect(key('tr_guest'), findsOneWidget);
    expect(find.text('Log in to book a bus ticket.'), findsOneWidget);
    expect(key('tr_book'), findsNothing);
    expect(key('tr_dep_summary'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('French: the labels, the classes, the text and Réserver et payer', (tester) async {
    await open(tester, locale: const Locale('fr', 'FR'));
    expect(find.text('Départ'), findsWidgets);
    expect(find.text('Arrivée'), findsOneWidget);
    expect(find.text('Jour'), findsOneWidget);
    expect(find.text('Compagnie'), findsOneWidget);
    expect(find.text('Classes'), findsOneWidget);
    expect(find.text('40 places libres'), findsOneWidget);
    expect(textWith('Plus que'), findsNothing, reason: '"only 40 more" for a departure with every seat free');
    expect(find.text('Complet'), findsOneWidget);
    expect(find.text('Réserver et payer'), findsOneWidget);
    expect(find.text(frFR['You choose the class and the passengers on the next page, then pay.']!), findsOneWidget);
    expect(textWith('Un seul billet pour tous les passagers, chacun avec son numéro de place.'), findsOneWidget);
    await open(tester, id: 'd_left', locale: const Locale('fr', 'FR'));
    expect(find.text('Ce départ a déjà eu lieu.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Arabic, dark: right to left: the labels start on the right, from → to reads right to left', (tester) async {
    await open(tester, locale: const Locale('ar', 'AR'), dark: true);
    expect(find.text(arAR['Book and pay']!), findsOneWidget);
    expect(find.text(arAR['tr_arrival_label']!), findsOneWidget);
    final Finder route = key('tr_dep_route');
    expect(tester.getCenter(find.descendant(of: route, matching: textWith('Yaounde'))).dx, greaterThan(tester.getCenter(find.descendant(of: route, matching: textWith('Douala'))).dx));
    final Finder label = find.descendant(of: key('tr_dep_leave'), matching: find.text(arAR['tr_departure_label']!));
    expect(tester.getTopRight(label).dx, greaterThan(tester.getCenter(key('tr_dep_leave')).dx), reason: 'the label on the right');
    expect(find.descendant(of: key('tr_class:d_0700:vip'), matching: find.text(arAR['tr_class_full']!)), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // 320 dp at 1.3x text with the test font (letters 1em wide).
  for (final (String name, Locale locale, bool dark) in [
    ('English', const Locale('en', 'US'), false),
    ('French, dark', const Locale('fr', 'FR'), true),
    ('Arabic, dark', const Locale('ar', 'AR'), true),
  ]) {
    testWidgets('320 dp at 1.3x text, $name: the page and the bar fit, on sale and cancelled', (tester) async {
      for (final String id in ['d_0700', 'd_cncl']) {
        await open(tester, id: id, locale: locale, dark: dark, size: const Size(320, 640), textScale: 1.3);
        expect(trouble(tester), isEmpty, reason: id);
        await paintAll(tester);
      }
    });
  }

  // Then with the app's font and its real letter widths. Last in the file:
  // a font, once loaded, stays.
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
      for (final String id in ['d_0700', 'd_baf', 'd_cncl']) {
        await open(tester, id: id, locale: locale, dark: dark, size: const Size(320, 640), textScale: 1.3);
        expect(trouble(tester), isEmpty, reason: id);
        final List<String> cut = [
          for (final Element e in find.byType(RichText, skipOffstage: false).evaluate())
            if ((e.renderObject! as RenderParagraph).didExceedMaxLines) (e.widget as RichText).text.toPlainText(),
        ];
        expect(cut, isEmpty, reason: '$name, $id: cut: $cut');
        await paintAll(tester);
      }
    });
  }
}

/// The app's fake Firestore, but the server's read of a departure gives
/// [change] on top of what the phone has (the stream not caught up yet).
class _ServerSays implements FirebaseFirestore {
  final FirebaseFirestore inner;
  final Map<String, dynamic> change;

  _ServerSays(this.inner, this.change);

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => path == TrCollections.departures ? _ServerCol(inner.collection(path), change) : inner.collection(path);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _ServerCol implements CollectionReference<Map<String, dynamic>> {
  final CollectionReference<Map<String, dynamic>> inner;
  final Map<String, dynamic> change;

  _ServerCol(this.inner, this.change);

  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) => _ServerDoc(inner.doc(path), change);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _ServerDoc implements DocumentReference<Map<String, dynamic>> {
  final DocumentReference<Map<String, dynamic>> inner;
  final Map<String, dynamic> change;

  _ServerDoc(this.inner, this.change);

  @override
  String get id => inner.id;

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    final Map<String, dynamic> data = (await inner.get()).data()!;
    return _ServerSnap(inner.id, {...data, ...change});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _ServerSnap implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic> _data;

  _ServerSnap(this.id, this._data);

  @override
  Map<String, dynamic>? data() => _data;

  @override
  bool get exists => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
