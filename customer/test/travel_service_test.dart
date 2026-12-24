import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/commodities_model.dart' show ComRegion;
import 'package:customer/models/section_model.dart';
import 'package:customer/models/travel_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/finance/finance_topup_screen.dart';
import 'package:customer/screen_ui/travel/travel_ticket_screen.dart';
import 'package:customer/screen_ui/travel/travel_widgets.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/travel_service.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:customer/utils/travel_rules.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Spideli Travel's reads (APP-SPEC-TR-TRAVEL; design
/// .qa/specs/TRAVEL-DESIGN.md T-D1-T-D11), on a fake Firestore: each query
/// carries the rules' own filters, equality only; only the customer's own
/// tickets are read and kept on the phone; a ticket the rules refuse (a
/// missing one answers permission-denied) reads as none; a website page's
/// status reads only what the server confirmed; the three website pages open
/// with the customer's token, close on what Firestore says, and refuse
/// before opening what the customer may not do.
void main() {
  late FakeFirebaseFirestore db;
  final DateTime now = DateTime(2026, 12, 22, 10);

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
    Constant.sectionConstantModel = null;
    Constant.userModel = null;
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
  });

  tearDown(() {
    TrService.db = null;
  });

  /// Lets the fake's snapshots arrive.
  Future<void> settle() async {
    for (int i = 0; i < 10; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Map<String, dynamic> departure({String section = 'sec', String date = '2026-12-22', String region = 'yde', DateTime? at, String status = 'scheduled', Map<String, dynamic>? booked}) => {
        'sectionId': section,
        'regionId': region,
        'currency': 'XAF',
        'date': date,
        'time': '12:00',
        'departAt': Timestamp.fromDate(at ?? now.add(const Duration(hours: 2))),
        'status': status,
        'durationMin': 270,
        'from': {'city': 'Yaounde', 'place': 'Mvan'},
        'to': {'city': 'Douala', 'place': 'Bonaberi'},
        'classes': [
          {'key': 'std', 'name': 'Standard', 'price': 6000, 'seats': 40},
        ],
        'booked': booked ?? {'std': 0},
      };

  Map<String, dynamic> ticket({String customer = 'alice', String status = 'booked', DateTime? at, DateTime? validUntil, String departureId = 'r1_20261223_0700', List<Map<String, dynamic>> history = const []}) => {
        'customerId': customer,
        'status': status,
        'departureId': departureId,
        'departureDate': '2026-12-23',
        'departureTime': '07:00',
        'departAt': Timestamp.fromDate(at ?? now.add(const Duration(days: 1))),
        'validUntil': Timestamp.fromDate(validUntil ?? now.add(const Duration(days: 30))),
        'companyName': 'QA Express',
        'from': {'city': 'Yaounde', 'place': 'Mvan'},
        'to': {'city': 'Douala', 'place': 'Bonaberi'},
        'classKey': 'std',
        'className': 'Standard',
        'currency': 'XAF',
        'regionId': 'yde',
        'paidTotal': 12000,
        'passengers': [
          {'number': 1, 'name': 'Alice', 'phone': '+237600000001', 'class': 'std'},
          {'number': 2, 'name': 'Ben', 'phone': '', 'class': 'std'},
        ],
        'history': history,
      };

  group('reads: each query carries the rules\' filter, equality only (T-D5, T-D7)', () {
    test('every query of the service, recorded', () async {
      final _FilterDb rec = _FilterDb();
      TrService.db = rec;
      await TrService.watchRoutes('sec').first;
      await TrService.watchDepartures('sec', '2026-12-23').first;
      await TrService.watchMyTickets().first;
      await TrService.watchMyTickets(confirmed: true).first;
      await TrService.myTicketCodes();
      await TrService.readNewTicket(const {});
      expect(rec.filters, [
        'tr_routes.sectionId==sec',
        'tr_departures.sectionId==sec',
        'tr_departures.date==2026-12-23',
        'tr_bookings.customerId==alice',
        'tr_bookings.customerId==alice',
        'tr_bookings.customerId==alice',
        'tr_bookings.customerId==alice',
      ]);
      expect(rec.collections, isNot(contains('tr_companies')), reason: 'never read (spec 4)');
      expect(rec.metadataAsked, [false, false, false, true], reason: 'only a website page\'s status asks the server\'s confirmation');
    });

    test('routes and a day\'s departures of the section; the search\'s results; nothing for a guest', () async {
      await db.doc('tr_routes/r1').set({'sectionId': 'sec', 'regionId': 'yde', 'from': {'city': 'Yaounde'}, 'to': {'city': 'Douala'}});
      await db.doc('tr_routes/r2').set({'sectionId': 'other', 'from': {'city': 'Kribi'}, 'to': {'city': 'Douala'}});
      await db.doc('tr_departures/b').set(departure(at: now.add(const Duration(hours: 3))));
      await db.doc('tr_departures/a').set(departure(at: now.add(const Duration(hours: 3))));
      await db.doc('tr_departures/c').set(departure(at: now.add(const Duration(hours: 1))));
      await db.doc('tr_departures/d').set(departure(date: '2026-12-23'));
      await db.doc('tr_departures/e').set(departure(section: 'other'));
      await db.doc('tr_departures/f').set(departure(status: 'cancelled'));
      await db.doc('tr_departures/g').set(departure(region: 'dla'));
      expect((await TrService.watchRoutes('sec').first).map((r) => r.id), ['r1']);
      expect((await TrService.watchDepartures('sec', '2026-12-22').first).map((d) => d.id), ['c', 'f', 'g', 'a', 'b'], reason: 'every one of that day, by departAt then id');
      expect((await TrService.watchResults('sec', '2026-12-22', regionId: 'yde', from: 'yaoundé', to: 'DOUALA').first).map((d) => d.id), ['c', 'a', 'b']);
      expect((await TrService.watchResults('sec', '2026-12-22', from: 'Yaounde', to: 'Douala').first).map((d) => d.id), ['c', 'g', 'a', 'b']);

      // On sale is checked again at each event (scheduled until the hourly job).
      final List<List<String>> events = [];
      final sub = TrService.watchResults('sec', '2026-12-22', regionId: 'yde').listen((l) => events.add([for (final d in l) d.id]));
      await settle();
      TrService.now = () => now.add(const Duration(hours: 2));
      await db.doc('tr_departures/a').update({'booked': {'std': 1}});
      await settle();
      await sub.cancel();
      expect([events.first, events.last], [
        ['c', 'a', 'b'],
        ['a', 'b'],
      ]);

      TrService.uidSource = () => '';
      expect(await TrService.watchRoutes('sec').first, isEmpty);
      expect(await TrService.watchDepartures('sec', '2026-12-22').first, isEmpty);
      expect(await TrService.watchDeparture('a').first, isNull);
      expect(await TrService.readDeparture('a'), isNull);
    });

    test('a departure, live and read once; missing, or an id Firestore refuses: none', () async {
      await db.doc('tr_departures/a').set(departure(booked: {'std': 39}));
      final TrDeparture? live = await TrService.watchDeparture('a').first;
      expect([live?.id, live?.seatsLeft('std'), live?.from.place], ['a', 1, 'Mvan']);
      expect((await TrService.readDeparture('a'))?.time, '12:00');
      expect(await TrService.readDeparture('missing'), isNull);
      for (final String bad in ['a/b', '..', '__x__', '']) {
        expect(await TrService.watchDeparture(bad).first, isNull, reason: bad);
        expect(await TrService.readDeparture(bad), isNull, reason: bad);
      }
    });

    test('my tickets: mine only, the latest departure first; the codes on the server; a new one', () async {
      await db.doc('tr_bookings/TRV-AAAAAA').set(ticket(at: now.add(const Duration(days: 1))));
      await db.doc('tr_bookings/TRV-BBBBBB').set(ticket(at: now.add(const Duration(days: 5))));
      await db.doc('tr_bookings/TRV-CCCCCC').set(ticket(customer: 'bob'));
      expect((await TrService.watchMyTickets().first).map((b) => b.code), ['TRV-BBBBBB', 'TRV-AAAAAA']);
      expect(await TrService.myTicketCodes(), {'TRV-AAAAAA', 'TRV-BBBBBB'});
      expect(await TrService.readNewTicket({'TRV-AAAAAA'}), {'code': 'TRV-BBBBBB', 'status': 'booked'});
      expect(await TrService.readNewTicket({'TRV-AAAAAA', 'TRV-BBBBBB'}), isNull);
      TrService.uidSource = () => '';
      expect(await TrService.watchMyTickets().first, isEmpty);
      expect(await TrService.myTicketCodes(), isEmpty);
    });

    test('a ticket: mine, live and read once; another customer\'s (a cache of another account) or missing: none', () async {
      await db.doc('tr_bookings/TRV-AAAAAA').set(ticket());
      await db.doc('tr_bookings/TRV-CCCCCC').set(ticket(customer: 'bob'));
      final TrBooking? mine = await TrService.watchTicket('TRV-AAAAAA').first;
      expect([mine?.code, mine?.seatNumbers, mine?.companyName], [
        'TRV-AAAAAA',
        [1, 2],
        'QA Express',
      ]);
      expect((await TrService.readTicket(' TRV-AAAAAA '))?.code, 'TRV-AAAAAA');
      expect(await TrService.watchTicket('TRV-CCCCCC').first, isNull);
      expect(await TrService.readTicket('TRV-CCCCCC'), isNull);
      expect(await TrService.readTicket('TRV-ZZZZZZ'), isNull);
      expect(await TrService.watchTicket('tr_bookings/TRV-AAAAAA').first, isNull);
      TrService.uidSource = () => '';
      expect(await TrService.watchTicket('TRV-AAAAAA').first, isNull);
    });

    test('the rules refuse a missing or another customer\'s ticket (permission-denied): none, not an error', () async {
      TrService.db = _DeniedDb();
      expect(await TrService.readTicket('TRV-ZZZZZZ'), isNull);
      expect(await TrService.watchTicket('TRV-ZZZZZZ').first, isNull);
      expect(await TrService.watchTicket('TRV-ZZZZZZ', confirmed: true).first, isNull);
      expect(await TrService.readDeparture('gone'), isNull);
    });
  });

  group('a website page\'s status reads what the server confirmed (T-D1)', () {
    test('neither the phone\'s cache nor a pending write closes the page', () async {
      final _CacheDb cache = _CacheDb();
      TrService.db = cache;
      cache.snaps['tr_bookings/TRV-AAAAAA'] = [
        (data: ticket(status: 'open'), fromCache: true, pending: false),
        (data: ticket(status: 'open'), fromCache: false, pending: true),
        (data: ticket(status: 'booked'), fromCache: false, pending: false),
      ];
      expect((await TrService.watchTicket('TRV-AAAAAA', confirmed: true).first)?.status, 'booked');
      expect((await TrService.watchTicket('TRV-AAAAAA').first)?.status, 'open', reason: 'the ticket\'s own page shows the cache at once');
      cache.snaps['tr_bookings'] = [
        (data: ticket(), fromCache: true, pending: false),
        (data: null, fromCache: false, pending: false),
      ];
      expect(await TrService.watchNewTicket(const {}).first, isNull, reason: 'a ticket only in the cache is not the new one');
    });
  });

  group('the section and the region (T-D2, T-D11)', () {
    test('the current section when it is the Travel one, else its document, else the first active one', () async {
      await db.doc('sections/tr2').set({'name': 'Spideli Travel', 'serviceTypeFlag': 'travel-service', 'isActive': true});
      await db.doc('sections/food').set({'name': 'Food', 'serviceTypeFlag': 'delivery-service', 'isActive': true});
      await db.doc('sections/tr_off').set({'name': 'Old', 'serviceTypeFlag': 'travel-service', 'isActive': false});
      final SectionModel current = SectionModel(id: 'sec', serviceTypeFlag: 'travel-service');
      Constant.sectionConstantModel = current;
      expect(await TrService.section(), same(current));
      expect(await TrService.section(sectionId: 'sec'), same(current));
      expect((await TrService.section(sectionId: 'tr_off'))!.id, 'tr_off');
      Constant.sectionConstantModel = SectionModel(id: 'food', serviceTypeFlag: 'delivery-service');
      expect((await TrService.section())!.id, 'tr2');
      expect((await TrService.section(sectionId: 'food'))!.id, 'tr2', reason: 'not a Travel section');
      expect(Constant.sectionConstantModel!.id, 'food', reason: 'never set from a push');
      await db.doc('sections/tr2').delete();
      expect(await TrService.section(), isNull);
      expect([isTravelFlag(' Travel-Service '), isTravelFlag('commodities-service'), isTravelFlag(null)], [true, false, false]);
    });

    test('the customer\'s region: Commodities\' ladder, the account read again, else the profile in memory', () async {
      await db.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'isActive': true});
      await db.doc('regions/yde').set({'id': 'yde', 'name': 'Yaounde', 'currencyId': 'xaf', 'countryCode': 'CM', 'publish': true});
      await db.doc('regions/dla').set({'id': 'dla', 'name': 'Douala', 'currencyId': 'xaf', 'countryCode': 'CM', 'publish': true});
      await RegionService.ensureLoaded(force: true);
      final SectionModel section = SectionModel(id: 'sec', serviceTypeFlag: travelFlag, regionIds: ['yde', 'dla']);
      await db.doc('users/alice').set({
        'regionIds': ['dla'],
      });
      expect(await TrService.customerRegion(section), const ComRegion(id: 'dla', name: 'Douala', currency: 'XAF'));
      await db.doc('users/alice').set({'countryISOCode': 'cm'});
      expect((await TrService.customerRegion(section))?.id, 'yde', reason: 'the first region of the account\'s country');
      await db.doc('users/alice').delete();
      Constant.userModel = UserModel(id: 'alice', regionIds: ['dla']);
      expect((await TrService.customerRegion(section))?.id, 'dla', reason: 'the profile in memory');
      TrService.uidSource = () => '';
      expect(await TrService.customerRegion(section), isNull, reason: 'none known: every region of the section');
      expect((await TrService.customerRegion(SectionModel(id: 'sec', regionIds: ['yde'])))?.id, 'yde');
    });
  });

  group('the copy kept on the phone (T-D8)', () {
    TrBooking own(String code, {String customer = 'alice'}) => TrBooking.fromJson(
        ticket(customer: customer, history: [
          {'kind': 'rebook', 'at': Timestamp.fromDate(DateTime(2026, 12, 21)), 'toLabel': 'Wed 23 Dec 07:00', 'fee': 500, 'diff': 0},
        ]),
        id: code);

    test('the card\'s fields of my own ticket, read back as they were; never the passengers\' phones', () async {
      await TrService.saveTicketCopy(own('TRV-AAAAAA'));
      final TrBooking? copy = TrService.cachedTicket('TRV-AAAAAA');
      expect(copy, isNotNull);
      final TrBooking b = copy!;
      expect([b.code, b.companyName, b.from.label, b.to.label, b.status, b.departureDate, b.departureTime, b.className, b.seatNumbers, b.paidTotal, b.currency, b.customerId], [
        'TRV-AAAAAA',
        'QA Express',
        'Yaounde, Mvan',
        'Douala, Bonaberi',
        'booked',
        '2026-12-23',
        '07:00',
        'Standard',
        [1, 2],
        12000,
        'XAF',
        'alice',
      ]);
      expect([b.departAt, b.validUntil, b.savedAt], [now.add(const Duration(days: 1)), now.add(const Duration(days: 30)), now]);
      expect([b.history.single.kind, b.history.single.toLabel, b.history.single.paid], ['rebook', 'Wed 23 Dec 07:00', 500]);
      expect(TrRules.displayState(b, now), TrState.booked);
      expect(Preferences.getString('tr_ticket_TRV-AAAAAA'), isNot(contains('+237600000001')));
      expect([for (final p in b.passengers) p.phone], ['', '']);
    });

    test('another customer\'s ticket is never kept; another account signed in reads none', () async {
      await TrService.saveTicketCopy(own('TRV-CCCCCC', customer: 'bob'));
      expect(Preferences.getString('tr_ticket_TRV-CCCCCC'), isEmpty);
      await TrService.saveTicketCopy(own('TRV-AAAAAA'));
      TrService.uidSource = () => 'bob';
      expect(TrService.cachedTicket('TRV-AAAAAA'), isNull);
      TrService.uidSource = () => '';
      expect(TrService.cachedTicket('TRV-AAAAAA'), isNull);
      await TrService.saveTicketCopy(own('TRV-AAAAAA'));
      expect(TrService.savedCodes(), ['TRV-AAAAAA'], reason: 'a guest keeps nothing');
    });

    test('another account signs in on this phone: its first copy removes the copies of the account before', () async {
      await TrService.saveTicketCopy(own('TRV-AAAAAA'));
      await TrService.saveTicketCopy(own('TRV-BBBBBB'));
      TrService.uidSource = () => 'bob';
      await TrService.saveTicketCopy(own('TRV-CCCCCC', customer: 'bob'));
      expect(TrService.savedCodes(), ['TRV-CCCCCC']);
      expect([Preferences.getString('tr_ticket_TRV-AAAAAA'), Preferences.getString('tr_ticket_TRV-BBBBBB')], ['', ''], reason: 'alice\'s passengers do not stay');
      expect(TrService.cachedTicket('TRV-CCCCCC')?.customerId, 'bob');
    });

    test('sign-out removes every copy; a stale copy is removed alone', () async {
      await TrService.saveTicketCopy(own('TRV-AAAAAA'));
      await TrService.saveTicketCopy(own('TRV-BBBBBB'));
      await TrService.dropTicketCopy('TRV-AAAAAA');
      expect(TrService.savedCodes(), ['TRV-BBBBBB']);
      expect(Preferences.getString('tr_ticket_TRV-AAAAAA'), isEmpty);
      expect(TrService.cachedTicket('TRV-BBBBBB')?.code, 'TRV-BBBBBB');
      await TrService.clearCopies();
      expect(TrService.savedCodes(), isEmpty);
      expect(Preferences.getString('tr_ticket_TRV-BBBBBB'), isEmpty);
      expect(Preferences.getString(TrService.copiesKey), isEmpty);
    });

    test('at most 20, the latest kept; opening one again moves it first; a broken copy is none', () async {
      for (int i = 0; i < 22; i++) {
        await TrService.saveTicketCopy(own('TRV-${i.toString().padLeft(6, '0')}'));
      }
      expect(TrService.savedCodes(), hasLength(20));
      expect(TrService.savedCodes().first, 'TRV-000021');
      expect([TrService.cachedTicket('TRV-000000'), TrService.cachedTicket('TRV-000001')], [null, null]);
      expect(Preferences.getString('tr_ticket_TRV-000000'), isEmpty, reason: 'the oldest copy is removed');
      await TrService.saveTicketCopy(own('TRV-000005'));
      expect(TrService.savedCodes().first, 'TRV-000005');
      expect(TrService.savedCodes(), hasLength(20));
      await Preferences.setString('tr_ticket_TRV-000007', '{not json');
      expect(TrService.cachedTicket('TRV-000007'), isNull);
      await Preferences.setString('tr_ticket_TRV-000008', jsonEncode({'code': 'TRV-OTHER', 'customerId': 'alice'}));
      expect(TrService.cachedTicket('TRV-000008'), isNull, reason: 'a copy of another code');
      await Preferences.setString(TrService.copiesKey, '{"a":1}');
      expect(TrService.savedCodes(), isEmpty);
    });
  });

  group('the website\'s pages (T-D1)', () {
    final List<FinanceTopupScreen> opened = [];
    Map<String, dynamic>? answer;

    setUp(() {
      opened.clear();
      answer = null;
      websiteIdToken = () async => 'tok';
      openWebsitePage = (browser) async {
        opened.add(browser);
        return answer;
      };
    });

    tearDown(() {
      websiteIdToken = () async => null;
      openWebsitePage = (browser) async => await Get.to<Map<String, dynamic>?>(() => browser);
    });

    Future<void> idle(WidgetTester tester) async {
      bool over = false;
      EasyLoading.dismiss(animation: false).whenComplete(() => over = true);
      for (int i = 0; i < 100 && !(over && !EasyLoading.isShow); i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      }
      expect(over && !EasyLoading.isShow, isTrue, reason: 'no loader or toast left');
    }

    Future<void> app(WidgetTester tester) async {
      EasyLoading.instance
        ..animationDuration = Duration.zero
        ..displayDuration = const Duration(milliseconds: 1);
      await tester.pumpWidget(GetMaterialApp(builder: EasyLoading.init(), home: const Scaffold()));
      await idle(tester);
    }

    Future<T?> run<T>(WidgetTester tester, Future<T?> Function() open) async {
      T? result;
      await tester.runAsync(() async {
        result = await open();
      });
      await idle(tester);
      return result;
    }

    const Map<String, String> bearer = {'Authorization': 'Bearer tok'};

    testWidgets('Book and pay: the departure\'s page with the token and the payment\'s words, closed by a new ticket; then the ticket', (tester) async {
      await app(tester);
      await tester.runAsync(() async {
        await db.doc('tr_departures/d1').set(departure());
        await db.doc('tr_departures/full').set(departure(booked: {'std': 40}));
        await db.doc('tr_departures/gone').set(departure(at: now.subtract(const Duration(minutes: 1))));
        await db.doc('tr_departures/off').set({...departure(), 'companyOnSale': false});
        await db.doc('tr_bookings/TRV-OLD234').set(ticket());
      });
      answer = {'code': 'TRV-NEW234', 'status': 'booked'};
      expect(await run(tester, () => openTrBook(TrDeparture.fromJson(departure(), id: 'd1'))), answer);
      final FinanceTopupScreen b = opened.single;
      expect([b.page.toString(), b.headers, b.topupId, b.barTitle, b.leaveTitle, b.failedText], ['https://spideli.com/travel/departure/d1', bearer, 'd1', 'Book and pay', null, null]);
      expect([b.isFinal!(null), b.isFinal!({'code': ''}), b.isFinal!({'code': 'TRV-NEW234'})], [false, false, true]);
      await tester.runAsync(() async {
        expect(await b.readNow!(), isNull, reason: 'the ticket there before never closes the page');
        await db.doc('tr_bookings/TRV-NEW234').set(ticket());
        expect(await b.readNow!(), {'code': 'TRV-NEW234', 'status': 'booked'});
      });
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(TravelTicketScreen), findsOneWidget, reason: 'the departure\'s page is replaced by the ticket');
      expect(tester.widget<TravelTicketScreen>(find.byType(TravelTicketScreen)).toast, 'Your ticket is booked. Show its QR code at boarding.');
      await idle(tester);

      // Refused before opening: not on sale (left, the company not on sale),
      // full, missing; no token. Left before paying: nothing.
      opened.clear();
      for (final String id in ['full', 'gone', 'off', 'none']) {
        expect(await run(tester, () => openTrBook(TrDeparture.fromJson(departure(), id: id))), isNull, reason: id);
      }
      websiteIdToken = () async => null;
      expect(await run(tester, () => openTrBook(TrDeparture.fromJson(departure(), id: 'd1'))), isNull);
      expect(opened, isEmpty);
      websiteIdToken = () async => 'tok';
      answer = null;
      expect(await run(tester, () => openTrBook(TrDeparture.fromJson(departure(), id: 'd1'))), isNull, reason: 'left before paying');
      expect(opened, hasLength(1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a guest is asked to log in, and nothing opens', (tester) async {
      await app(tester);
      TrService.uidSource = () => '';
      final Future<Map<String, dynamic>?> result = openTrBook(TrDeparture.fromJson(departure(), id: 'd1'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Please log in to book a bus ticket'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(await result, isNull);
      expect(opened, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Cancel: the ticket\'s page with the words of a page that is not a payment, closed once no longer booked', (tester) async {
      await app(tester);
      await tester.runAsync(() async {
        await db.doc('tr_bookings/TRV-AAAAAA').set(ticket());
        await db.doc('tr_bookings/TRV-MISSED').set(ticket(at: now.subtract(const Duration(hours: 1))));
        await db.doc('tr_bookings/TRV-BOBBOB').set(ticket(customer: 'bob'));
      });
      final TrBooking mine = TrBooking.fromJson(ticket(), id: 'TRV-AAAAAA');
      answer = {'status': 'open', 'validUntil': now.add(const Duration(days: 30)).millisecondsSinceEpoch};
      expect(await run(tester, () => openTrCancel(mine, ask: false)), answer);
      final FinanceTopupScreen b = opened.single;
      expect([b.page.toString(), b.headers, b.barTitle, b.leaveTitle, b.failedText, b.notFoundText, b.serverErrorText], [
        'https://spideli.com/travel/my-tickets/TRV-AAAAAA',
        bearer,
        'Cancel the ticket',
        'Leave this page?',
        'Could not open this page.',
        'This page is not available right now. Nothing was changed.',
        'The website did not answer. Please try again in a moment.',
      ]);
      expect([b.isFinal!(null), b.isFinal!({'status': 'booked'}), b.isFinal!({'status': 'open'})], [false, false, true]);
      await tester.runAsync(() async => expect((await b.status!.first)?['status'], 'booked'));

      opened.clear();
      answer = {'status': 'booked'};
      expect(await run(tester, () => openTrCancel(mine, ask: false)), isNull, reason: 'left before cancelling');
      // The company cancelled the departure meanwhile (refunded), or it was
      // boarded: the page closes, but it is no cancel ("you can rebook it").
      for (final String status in ['refunded', 'boarded']) {
        opened.clear();
        answer = {'status': status};
        expect(b.isFinal!(answer), isTrue, reason: status);
        expect(await run(tester, () => openTrCancel(mine, ask: false)), isNull, reason: status);
      }
      opened.clear();
      expect(await run(tester, () => openTrCancel(TrBooking.fromJson(ticket(), id: 'TRV-MISSED'), ask: false)), isNull, reason: 'the departure left');
      expect(await run(tester, () => openTrCancel(TrBooking.fromJson(ticket(), id: 'TRV-BOBBOB'), ask: false)), isNull, reason: 'another customer\'s');
      expect(opened, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Cancel asks first: "It is not refunded…"; Keep the ticket opens nothing', (tester) async {
      await app(tester);
      final Future<Map<String, dynamic>?> result = openTrCancel(TrBooking.fromJson(ticket(), id: 'TRV-AAAAAA'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Cancel this ticket?'), findsOneWidget);
      expect(find.text("It is not refunded: you can rebook it (with the company's fee) until the end of its validity."), findsOneWidget);
      await tester.tap(find.text('Keep the ticket'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(await result, isNull);
      expect(opened, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Change / Rebook: the change page with the payment\'s words, closed once changed; only while allowed', (tester) async {
      await app(tester);
      await tester.runAsync(() async {
        await db.doc('tr_bookings/TRV-AAAAAA').set(ticket());
        await db.doc('tr_bookings/TRV-OPENED').set(ticket(status: 'open'));
        await db.doc('tr_bookings/TRV-USED23').set(ticket(status: 'boarded'));
        await db.doc('tr_bookings/TRV-EXPIRE').set(ticket(status: 'open', validUntil: now.subtract(const Duration(days: 1))));
      });
      answer = {'status': 'booked', 'departureId': 'r1_20261223_1530', 'history': 1};
      expect(await run(tester, () => openTrChange(TrBooking.fromJson(ticket(), id: 'TRV-AAAAAA'))), answer);
      FinanceTopupScreen b = opened.single;
      expect([b.page.toString(), b.headers, b.barTitle, b.leaveTitle], ['https://spideli.com/travel/my-tickets/TRV-AAAAAA/change', bearer, 'Change the departure', null]);
      expect([b.isFinal!(null), b.isFinal!({'status': 'booked', 'departureId': 'r1_20261223_0700', 'history': 0}), b.isFinal!(answer)], [false, false, true]);
      await tester.runAsync(() async => expect(await b.status!.first, {'status': 'booked', 'departureId': 'r1_20261223_0700', 'history': 0}));

      opened.clear();
      answer = {'status': 'booked', 'departureId': 'r1_20261223_0700', 'history': 1};
      expect(await run(tester, () => openTrChange(TrBooking.fromJson(ticket(status: 'open'), id: 'TRV-OPENED'))), answer);
      b = opened.single;
      expect([b.barTitle, b.page.toString()], ['Rebook', 'https://spideli.com/travel/my-tickets/TRV-OPENED/change']);
      expect(b.isFinal!({'status': 'booked', 'departureId': 'r1_20261223_0700', 'history': 0}), isTrue, reason: 'open went booked');

      opened.clear();
      answer = {'status': 'booked', 'departureId': 'r1_20261223_0700', 'history': 0};
      expect(await run(tester, () => openTrChange(TrBooking.fromJson(ticket(), id: 'TRV-AAAAAA'))), isNull, reason: 'left before changing');
      opened.clear();
      expect(await run(tester, () => openTrChange(TrBooking.fromJson(ticket(), id: 'TRV-USED23'))), isNull);
      expect(await run(tester, () => openTrChange(TrBooking.fromJson(ticket(), id: 'TRV-EXPIRE'))), isNull);
      expect(await run(tester, () => openTrChange(TrBooking.fromJson(ticket(), id: 'TRV-NONE23'))), isNull);
      expect(opened, isEmpty);
      expect(tester.takeException(), isNull);
    });
  });
}

// -----------------------------------------------------------------------------
// A Firestore that records the filters of every query (only what the service
// calls: collection, where, snapshots, get).
// -----------------------------------------------------------------------------

class _FilterDb implements FirebaseFirestore {
  final List<String> filters = [];
  final List<String> collections = [];
  final List<bool> metadataAsked = [];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #collection) {
      final String path = invocation.positionalArguments.first as String;
      collections.add(path);
      return _FilterQuery(this, path);
    }
    return super.noSuchMethod(invocation);
  }
}

// ignore: subtype_of_sealed_class
class _FilterQuery implements CollectionReference<Map<String, dynamic>> {
  final _FilterDb db;
  @override
  final String path;

  _FilterQuery(this.db, this.path);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #where) {
      db.filters.add('$path.${invocation.positionalArguments.first}==${invocation.namedArguments[#isEqualTo]}');
      if (invocation.namedArguments.keys.any((k) => k != #isEqualTo && invocation.namedArguments[k] != null)) db.filters.add('$path: not an equality');
      return this;
    }
    if (invocation.memberName == #orderBy) {
      db.filters.add('$path: orderBy');
      return this;
    }
    if (invocation.memberName == #snapshots) {
      db.metadataAsked.add(invocation.namedArguments[#includeMetadataChanges] == true);
      return Stream<QuerySnapshot<Map<String, dynamic>>>.value(_QuerySnap(const [], false, false));
    }
    if (invocation.memberName == #get) return Future<QuerySnapshot<Map<String, dynamic>>>.value(_QuerySnap(const [], false, false));
    return super.noSuchMethod(invocation);
  }
}

// -----------------------------------------------------------------------------
// A Firestore whose rules refuse every document (a missing tr_bookings
// document answers permission-denied: the rule reads its customerId).
// -----------------------------------------------------------------------------

class _DeniedDb implements FirebaseFirestore {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #collection) return _DeniedCol(invocation.positionalArguments.first as String);
    return super.noSuchMethod(invocation);
  }
}

FirebaseException _deniedError() => FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied');

// ignore: subtype_of_sealed_class
class _DeniedCol implements CollectionReference<Map<String, dynamic>> {
  @override
  final String path;

  _DeniedCol(this.path);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #doc) return _DeniedDoc(invocation.positionalArguments.first as String);
    return super.noSuchMethod(invocation);
  }
}

// ignore: subtype_of_sealed_class
class _DeniedDoc implements DocumentReference<Map<String, dynamic>> {
  @override
  final String id;

  _DeniedDoc(this.id);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #snapshots) return Stream<DocumentSnapshot<Map<String, dynamic>>>.error(_deniedError());
    if (invocation.memberName == #get) return Future<DocumentSnapshot<Map<String, dynamic>>>.error(_deniedError());
    return super.noSuchMethod(invocation);
  }
}

// -----------------------------------------------------------------------------
// A Firestore whose listeners give, in order, the snapshots of [snaps] (the
// phone's cache, a pending write, the server).
// -----------------------------------------------------------------------------

typedef _Shot = ({Map<String, dynamic>? data, bool fromCache, bool pending});

class _CacheDb implements FirebaseFirestore {
  /// `collection/id` (a document) or `collection` (a query holding one
  /// document, TRV-CACHED) -> its snapshots.
  final Map<String, List<_Shot>> snaps = {};

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #collection) return _CacheCol(this, invocation.positionalArguments.first as String);
    return super.noSuchMethod(invocation);
  }
}

// ignore: subtype_of_sealed_class
class _CacheCol implements CollectionReference<Map<String, dynamic>> {
  final _CacheDb db;
  @override
  final String path;

  _CacheCol(this.db, this.path);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #where) return this;
    if (invocation.memberName == #doc) return _CacheDoc(db, path, invocation.positionalArguments.first as String);
    if (invocation.memberName == #snapshots) {
      return Stream<QuerySnapshot<Map<String, dynamic>>>.fromIterable([
        for (final _Shot s in db.snaps[path] ?? const <_Shot>[]) _QuerySnap([if (s.data != null) _Snap('TRV-CACHED', s.data, s.fromCache, s.pending)], s.fromCache, s.pending),
      ]);
    }
    return super.noSuchMethod(invocation);
  }
}

// ignore: subtype_of_sealed_class
class _CacheDoc implements DocumentReference<Map<String, dynamic>> {
  final _CacheDb db;
  final String col;
  @override
  final String id;

  _CacheDoc(this.db, this.col, this.id);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #snapshots) {
      return Stream<DocumentSnapshot<Map<String, dynamic>>>.fromIterable([
        for (final _Shot s in db.snaps['$col/$id'] ?? const <_Shot>[]) _Snap(id, s.data, s.fromCache, s.pending),
      ]);
    }
    return super.noSuchMethod(invocation);
  }
}

class _Meta implements SnapshotMetadata {
  @override
  final bool isFromCache;
  @override
  final bool hasPendingWrites;

  _Meta(this.isFromCache, this.hasPendingWrites);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _Snap implements QueryDocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic>? _data;
  final bool cache;
  final bool pending;

  _Snap(this.id, this._data, this.cache, this.pending);

  @override
  Map<String, dynamic> data() => _data!;

  @override
  bool get exists => _data != null;

  @override
  SnapshotMetadata get metadata => _Meta(cache, pending);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _QuerySnap implements QuerySnapshot<Map<String, dynamic>> {
  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;
  final bool cache;
  final bool pending;

  _QuerySnap(this.docs, this.cache, this.pending);

  @override
  SnapshotMetadata get metadata => _Meta(cache, pending);

  @override
  int get size => docs.length;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
