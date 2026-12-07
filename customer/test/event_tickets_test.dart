// Spideli F5 (APP-SPEC-F5-EVENT-TICKETS section 3.4): My tickets - the
// customer's event tickets grouped by event, each with its QR code and code,
// or its status instead; dates in the event's own time zone; and the main
// wallet's event lines (sections 2.5 and 3.3).
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/event_ticket_model.dart';
import 'package:customer/models/region_model.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/screen_ui/events/my_event_tickets_screen.dart';
import 'package:customer/service/event_ticket_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/event_ticket_time.dart';
import 'package:customer/utils/region_service.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// 24 Dec 2026, 20:00 in Douala (UTC+1).
final DateTime jazzStart = DateTime.utc(2026, 12, 24, 19, 0);
final DateTime jazzEnd = DateTime.utc(2026, 12, 24, 22, 30);

/// `events/{id}` as the admin writes it (section 2.3).
Map<String, dynamic> eventDoc(
  String id, {
  String title = 'Jazz Night',
  DateTime? start,
  DateTime? end,
  String status = 'active',
  String note = '',
  String timezone = 'Africa/Douala',
  String currency = 'XAF',
  String region = 'yde',
}) => {
  'id': id,
  'title': title,
  'sectionId': 'events',
  'regionId': region,
  'currency': currency,
  'timezone': timezone,
  'startAt': Timestamp.fromDate(start ?? jazzStart),
  'endAt': end == null ? null : Timestamp.fromDate(end),
  'venueName': 'Palais des Congres',
  'venueAddress': 'Yaounde',
  'status': status,
  'statusNote': note,
  'isPublished': true,
};

/// `event_tickets/{id}` as the website's purchase writes it (section 2.5).
Map<String, dynamic> ticketDoc(
  String id, {
  String event = 'ev_jazz',
  String order = 'evo_abc',
  String user = 'amina',
  String type = 'VIP',
  Object price = 20000,
  String code = 'K7Q2M9X4PA',
  String status = 'valid',
  DateTime? usedAt,
  DateTime? createdAt,
  String holder = 'Amina Bello',
}) => {
  'id': id,
  'orderId': order,
  'eventId': event,
  'ticketTypeId': type.toLowerCase(),
  'ticketTypeName': type,
  'price': price,
  'userId': user,
  'holderName': holder,
  'code': code,
  'qrValue': 'SPDEVT:$id:$code',
  'status': status,
  'usedAt': usedAt == null ? null : Timestamp.fromDate(usedAt),
  'usedBy': usedAt == null ? null : 'admin1',
  'createdAt': Timestamp.fromDate(createdAt ?? DateTime.utc(2026, 11, 20, 10)),
};

EventTicket ticket(String id, {String status = 'valid', DateTime? usedAt, String event = 'ev_jazz', String order = 'evo_abc', DateTime? createdAt}) =>
    EventTicket.fromJson(ticketDoc(id, status: status, usedAt: usedAt, event: event, order: order, createdAt: createdAt));

TicketEventInfo event({String id = 'ev_jazz', String status = 'active', String note = '', DateTime? start, DateTime? end, String timezone = 'Africa/Douala', String currency = 'XAF', String title = 'Jazz Night'}) =>
    TicketEventInfo.fromJson(eventDoc(id, status: status, note: note, start: start, end: end, timezone: timezone, currency: currency, title: title));

WalletTransactionModel line(Map<String, dynamic> json) => WalletTransactionModel.fromJson(json);

void main() {
  final CurrencyModel xaf = CurrencyModel(id: 'xaf', code: 'XAF', name: 'CFA franc', symbol: 'FCFA', decimal: 0, symbolatright: true, isactive: true);

  setUp(() {
    Constant.currencyModel = xaf;
    RegionService.seedForTest();
    EventTicketService.resetForTest();
  });

  group('a ticket, read tolerantly (section 2.5)', () {
    test('every field', () {
      final EventTicket t = ticket('evt_abc_1', status: 'used', usedAt: DateTime.utc(2026, 12, 24, 19, 40));
      expect((t.id, t.orderId, t.eventId, t.ticketTypeId, t.ticketTypeName), ('evt_abc_1', 'evo_abc', 'ev_jazz', 'vip', 'VIP'));
      expect((t.price, t.userId, t.holderName, t.code), (20000.0, 'amina', 'Amina Bello', 'K7Q2M9X4PA'));
      expect((t.qrValue, t.scanValue, t.status, t.usedBy), ('SPDEVT:evt_abc_1:K7Q2M9X4PA', 'SPDEVT:evt_abc_1:K7Q2M9X4PA', 'used', 'admin1'));
      expect(t.usedAt?.toUtc(), DateTime.utc(2026, 12, 24, 19, 40));
    });

    test('odd or missing fields never throw', () {
      final EventTicket t = EventTicket.fromJson({'price': '20 000', 'status': ' USED ', 'usedAt': '2026-12-24T19:40:00Z', 'createdAt': {'_seconds': 1795000000}}, id: 'doc1');
      expect((t.id, t.price, t.status), ('doc1', 20000.0, 'used'));
      expect(t.usedAt?.toUtc(), DateTime.utc(2026, 12, 24, 19, 40));
      expect(t.createdAt, isNotNull);
      final EventTicket empty = EventTicket.fromJson(const {}, id: 'x');
      expect((empty.status, empty.price, empty.code, empty.scanValue, empty.holderName), ('valid', 0.0, '', '', ''), reason: 'no status reads as valid');
      expect(EventTicket.fromJson({'id': 'evt_1', 'code': 'AB12'}).scanValue, 'SPDEVT:evt_1:AB12', reason: 'no qrValue: built as section 2.5 does');
    });

    test('an event: status, note, zone and currency', () {
      final TicketEventInfo e = TicketEventInfo.fromJson({...eventDoc('ev1', status: 'Postponed', note: 'New date to be announced'), 'currency': 'xaf'});
      expect((e.id, e.title, e.isPostponed, e.isCanceled, e.statusNote, e.timezone, e.currency), ('ev1', 'Jazz Night', true, false, 'New date to be announced', 'Africa/Douala', 'XAF'));
      expect(e.venue, 'Palais des Congres, Yaounde');
      expect(TicketEventInfo.fromJson(const {}, id: 'e').status, 'active');
      expect(TicketEventInfo.fromJson({'status': 'cancelled'}).isCanceled, isTrue);
    });
  });

  group('what a ticket shows (section 3.4)', () {
    test('valid: the QR code and the code', () {
      final EventTicketView v = EventTicketView.of(ticket('t1'), event());
      expect((v.state, v.showQr, v.statusKey, v.postponed), (EventTicketState.valid, true, 'Valid', false));
    });

    test('used: "Used", no QR', () {
      final EventTicketView v = EventTicketView.of(ticket('t1', status: 'used', usedAt: DateTime.utc(2026, 12, 24, 19, 40)), event());
      expect((v.state, v.showQr, v.statusKey), (EventTicketState.used, false, 'Used'));
    });

    test('refunded and canceled tickets show their status, no QR', () {
      expect([for (final s in ['refunded', 'canceled', 'cancelled']) EventTicketView.of(ticket('t1', status: s), event()).statusKey], ['Refunded', 'Canceled', 'Canceled']);
      expect([for (final s in ['refunded', 'canceled']) EventTicketView.of(ticket('t1', status: s), event()).showQr], [false, false]);
      final EventTicketView odd = EventTicketView.of(ticket('t1', status: 'blocked'), event());
      expect((odd.state, odd.showQr, odd.statusKey), (EventTicketState.other, false, 'Blocked'), reason: 'an unknown status: never a QR');
    });

    test('a canceled event: "Canceled - refunded to your wallet" on every ticket, valid or refunded', () {
      for (final s in ['valid', 'refunded']) {
        final EventTicketView v = EventTicketView.of(ticket('t1', status: s), event(status: 'canceled'));
        expect((v.state, v.showQr, v.statusKey), (EventTicketState.eventCanceled, false, 'Canceled - refunded to your wallet'));
      }
    });

    test('a postponed event keeps its tickets valid, with the event\'s note', () {
      final EventTicketView v = EventTicketView.of(ticket('t1'), event(status: 'postponed', note: 'New date to be announced'));
      expect((v.state, v.showQr, v.postponed, v.note), (EventTicketState.valid, true, true, 'New date to be announced'));
    });

    test('an event that could not be read: the ticket\'s own status', () {
      expect(EventTicketView.of(ticket('t1'), null).showQr, isTrue);
      expect(EventTicketView.of(ticket('t1', status: 'used'), null).statusKey, 'Used');
    });
  });

  group('grouped by event, the newest event first', () {
    test('by the event\'s start, an unread event last; within an event the newest purchase first, its tickets in order', () {
      final List<EventTicket> tickets = [
        ticket('evt_old_1', order: 'evo_old', createdAt: DateTime.utc(2026, 11, 1)),
        ticket('evt_new_10', order: 'evo_new'),
        ticket('evt_new_2', order: 'evo_new'),
        ticket('evt_new_1', order: 'evo_new'),
        ticket('evt_cup_1', event: 'ev_cup', order: 'evo_cup'),
        ticket('evt_gone_1', event: 'ev_gone', order: 'evo_gone', createdAt: DateTime.utc(2026, 11, 25)),
      ];
      final Map<String, TicketEventInfo?> events = {
        'ev_jazz': event(),
        'ev_cup': event(id: 'ev_cup', title: 'Cup final', start: DateTime.utc(2027, 1, 10, 15)),
        'ev_gone': null,
      };
      final List<EventTicketGroup> groups = EventTicketGroup.group(tickets, events);
      expect([for (final g in groups) g.eventId], ['ev_cup', 'ev_jazz', 'ev_gone']);
      expect([for (final t in groups[1].tickets) t.id], ['evt_new_1', 'evt_new_2', 'evt_new_10', 'evt_old_1']);
      expect((groups[0].title, groups[2].title, groups[2].event), ('Cup final', '', null));
    });

    test('none: no groups', () {
      expect(EventTicketGroup.group(const [], const {}), isEmpty);
    });
  });

  group('dates in the event\'s time zone', () {
    test('Africa/Douala (UTC+1), whatever the phone\'s zone', () {
      expect(EventTicketTime.format(jazzStart, 'Africa/Douala'), 'Thu 24 Dec 2026, 20:00');
      expect(EventTicketTime.inZone(jazzStart, 'Africa/Douala').hour, 20);
      expect(EventTicketTime.range(jazzStart, jazzEnd, 'Africa/Douala'), 'Thu 24 Dec 2026, 20:00 - 23:30');
      expect(EventTicketTime.range(jazzStart, DateTime.utc(2026, 12, 25, 1), 'Africa/Douala'), 'Thu 24 Dec 2026, 20:00 - Fri 25 Dec 2026, 02:00');
      expect(EventTicketTime.range(jazzStart, null, 'Africa/Douala'), 'Thu 24 Dec 2026, 20:00');
      expect(EventTicketTime.format(DateTime.utc(2026, 12, 24, 18, 30), 'Asia/Kolkata'), 'Fri 25 Dec 2026, 00:00');
    });

    test('an unknown or missing zone: the phone\'s own time', () {
      final String phone = DateFormat('EEE d MMM yyyy, HH:mm').format(jazzStart.toLocal());
      expect(EventTicketTime.format(jazzStart, 'Mars/Olympus_Mons'), phone);
      expect(EventTicketTime.format(jazzStart, ''), phone);
      expect(EventTicketTime.format(jazzStart, null), phone);
      expect(EventTicketTime.locationOf('Mars/Olympus_Mons'), isNull);
      expect(EventTicketTime.format(null, 'Africa/Douala'), '');
    });
  });

  group('the wallet\'s event lines (sections 2.5 and 3.3)', () {
    test('a purchase by wallet: "Event tickets"', () {
      final WalletTransactionModel purchase = line({'user_id': 'amina', 'amount': 40000, 'isTopUp': false, 'note': 'Event tickets', 'payment_method': 'Wallet', 'transactionUser': 'user', 'payment_status': 'success', 'order_id': 'evo_abc', 'date': Timestamp.now()});
      expect((EventWalletLine.isEvent(purchase), EventWalletLine.labelKey(purchase), EventWalletLine.titleKey(purchase)), (true, 'Event tickets', 'Event tickets'));
    });

    test('a refund: "Event tickets refunded", for a canceled event or a sold-out checkout', () {
      final WalletTransactionModel refund = line({'id': 'refund_event_evo_abc', 'user_id': 'amina', 'amount': 40000, 'isTopUp': true, 'note': 'Event tickets refunded', 'payment_method': 'Wallet', 'payment_status': 'success', 'transactionUser': 'customer', 'order_id': 'evo_abc', 'serviceType': 'event-service', 'date': Timestamp.now()});
      expect((EventWalletLine.isEvent(refund), EventWalletLine.labelKey(refund)), (true, 'Event tickets refunded'));
      final WalletTransactionModel soldOut = line({'isTopUp': true, 'serviceType': 'event-service', 'order_id': 'evc_123'});
      expect(soldOut.note, 'Wallet Top-up', reason: 'the model\'s default for a line without a note');
      expect(EventWalletLine.titleKey(soldOut), 'Event tickets refunded', reason: 'never "Wallet Top-up" for an event refund');
      expect(EventWalletLine.titleKey(line({'id': 'refund_event_evc_9', 'isTopUp': true})), 'Event tickets refunded');
    });

    test('every other line keeps its own note, exactly', () {
      final List<WalletTransactionModel> others = [
        line({'isTopUp': true, 'note': 'Wallet Top-up', 'payment_method': 'Stripe'}),
        line({'isTopUp': false, 'note': 'Order Amount debited', 'order_id': '2b3c4d5e-uuid', 'serviceType': 'ecommerce-service'}),
        line({'isTopUp': false, 'note': 'To Spideli Finance', 'order_id': ''}),
        line({'isTopUp': true, 'note': 'Refund for order', 'order_id': 'ride_77', 'serviceType': 'cab-service'}),
        line({'isTopUp': true}),
      ];
      expect([for (final l in others) EventWalletLine.isEvent(l)], everyElement(isFalse));
      expect([for (final l in others) EventWalletLine.labelKey(l)], everyElement(isNull));
      expect([for (final l in others) EventWalletLine.titleKey(l)], ['Wallet Top-up', 'Order Amount debited', 'To Spideli Finance', 'Refund for order', 'Wallet Top-up']);
    });

    test('an event line\'s currency: its event order\'s region; checkouts and other lines are not read', () async {
      final FakeFirebaseFirestore db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      await db.collection('event_orders').doc('evo_abc').set({'id': 'evo_abc', 'regionId': 'yde', 'userId': 'amina'});
      final Map<String, String> regions = await EventTicketService.walletOrderRegions([
        line({'isTopUp': false, 'note': 'Event tickets', 'order_id': 'evo_abc'}),
        line({'isTopUp': true, 'serviceType': 'event-service', 'order_id': 'evc_123'}),
        line({'isTopUp': false, 'note': 'Event tickets', 'order_id': 'evo_missing'}),
        line({'isTopUp': false, 'note': 'Order Amount debited', 'order_id': 'evo_abc_not_event_note', 'regionId': 'dla'}),
        line({'isTopUp': false, 'note': 'Order Amount debited', 'order_id': 'food_1'}),
      ]);
      expect(regions, {'evo_abc': 'yde'});
    });
  });

  group('the tickets and events from Firestore', () {
    late FakeFirebaseFirestore db;

    setUp(() async {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      EventTicketService.uidSource = () => 'amina';
      await db.collection('events').doc('ev_jazz').set(eventDoc('ev_jazz'));
      await db.collection('event_tickets').doc('evt_abc_1').set(ticketDoc('evt_abc_1'));
      await db.collection('event_tickets').doc('evt_abc_2').set(ticketDoc('evt_abc_2', type: 'Classic', price: 5000));
      await db.collection('event_tickets').doc('evt_zzz_1').set(ticketDoc('evt_zzz_1', user: 'someone_else'));
    });

    test('only the customer\'s tickets, grouped with their event', () async {
      final List<EventTicketGroup> groups = await EventTicketService.myTicketGroups().first;
      expect(groups.length, 1);
      expect((groups.single.eventId, groups.single.title), ('ev_jazz', 'Jazz Night'));
      expect({for (final t in groups.single.tickets) t.id}, {'evt_abc_1', 'evt_abc_2'});
    });

    test('a guest: no tickets, nothing read', () async {
      EventTicketService.uidSource = () => '';
      expect(await EventTicketService.myTickets().first, isEmpty);
    });

    test('each event is read once and kept until the cache is cleared; a missing one is null', () async {
      expect((await EventTicketService.eventOf('ev_jazz'))?.title, 'Jazz Night');
      await db.collection('events').doc('ev_jazz').update({'title': 'Jazz Night (new date)', 'status': 'postponed'});
      expect((await EventTicketService.eventOf('ev_jazz'))?.title, 'Jazz Night', reason: 'cached');
      EventTicketService.clearCache();
      final TicketEventInfo? fresh = await EventTicketService.eventOf('ev_jazz');
      expect((fresh?.title, fresh?.isPostponed), ('Jazz Night (new date)', true));
      expect(await EventTicketService.eventOf('ev_missing'), isNull);
      expect(await EventTicketService.eventOf(''), isNull);
    });

    test('prices in the event\'s currency: its region\'s, else the global one, else its code', () {
      RegionService.seedForTest(regions: [RegionModel(id: 'yde', name: 'Yaounde', currencyId: 'xaf')], currencies: {'xaf': xaf});
      expect(EventTicketService.currencyOf(event())?.symbol, 'FCFA');
      RegionService.seedForTest();
      expect(EventTicketService.currencyOf(event())?.symbol, 'FCFA', reason: 'the global currency is XAF');
      final CurrencyModel? eur = EventTicketService.currencyOf(event(currency: 'EUR'));
      expect((eur?.code, eur?.symbol, eur?.decimal), ('EUR', 'EUR', 2));
      expect(EventTicketCard.priceOf(ticket('t1'), event()), '20000 FCFA');
    });
  });

  group('an event the customer may no longer read (unpublished: the rules refuse it)', () {
    /// The rules of section 4 as far as this matters: `events/{id}` read
    /// only while published (refused here: this one was unpublished), the
    /// buyer's tickets and orders readable.
    const String rules = """
rules_version = '2';
service cloud.firestore {
  match /databases/{database}/documents {
    match /events/{id} {
      allow read: if false;
      allow write: if true;
    }
    match /event_tickets/{id} {
      allow read, write: if true;
    }
    match /event_orders/{id} {
      allow read, write: if true;
    }
    match /regions/{id} {
      allow read, write: if true;
    }
    match /currencies/{id} {
      allow read, write: if true;
    }
    match /zone/{id} {
      allow read, write: if true;
    }
    match /settings/{id} {
      allow read, write: if true;
    }
  }
}
""";
    late FakeFirebaseFirestore db;

    Future<void> seed({bool order = true}) async {
      await db.collection('events').doc('ev_jazz').set(eventDoc('ev_jazz'));
      await db.collection('event_tickets').doc('evt_abc_1').set(ticketDoc('evt_abc_1'));
      if (order) {
        await db.collection('event_orders').doc('evo_abc').set({'id': 'evo_abc', 'eventId': 'ev_jazz', 'eventTitle': 'Jazz Night', 'userId': 'amina', 'currency': 'XAF', 'regionId': 'yde', 'status': 'paid'});
      }
    }

    setUp(() {
      db = FakeFirebaseFirestore(securityRules: rules);
      FireStoreUtils.fireStore = db;
      EventTicketService.uidSource = () => 'amina';
    });

    test('the read is refused: an unknown event, never an error', () async {
      await seed();
      await expectLater(db.collection('events').doc('ev_jazz').get(), throwsA(anything), reason: 'the rules refuse it');
      expect(await EventTicketService.eventOf('ev_jazz'), isNull);
    });

    test('the tickets still list, with the title and currency of their order and no date or venue', () async {
      await seed();
      final List<EventTicketGroup> groups = await EventTicketService.myTicketGroups().first;
      final TicketEventInfo? e = groups.single.event;
      expect((e?.fromOrder, e?.id, e?.title, e?.currency, e?.regionId), (true, 'ev_jazz', 'Jazz Night', 'XAF', 'yde'));
      expect((e?.startAt, e?.venue, e?.isCanceled, e?.isPostponed), (null, '', false, false));
      expect(groups.single.tickets.single.id, 'evt_abc_1');
      expect(EventTicketView.of(groups.single.tickets.single, e).showQr, isTrue, reason: 'the ticket\'s own status rules');
    });

    test('a deleted event reads the same way', () async {
      final FakeFirebaseFirestore open = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = open;
      await open.collection('event_tickets').doc('evt_abc_1').set(ticketDoc('evt_abc_1'));
      await open.collection('event_orders').doc('evo_abc').set({'id': 'evo_abc', 'eventTitle': 'Jazz Night', 'currency': 'XAF', 'userId': 'amina'});
      final List<EventTicketGroup> groups = await EventTicketService.myTicketGroups().first;
      expect((groups.single.event?.fromOrder, groups.single.title), (true, 'Jazz Night'));
    });

    testWidgets('My tickets: the ticket with its QR, code and price, the order\'s title, no date or venue, no error', (tester) async {
      tester.view.physicalSize = const Size(390, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
      await seed();
      await tester.pumpWidget(GetMaterialApp(theme: DsTheme.light(), home: const MyEventTicketsScreen()));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull);
      expect(find.text('Something went wrong'), findsNothing);
      expect(find.text('Jazz Night - VIP'), findsOneWidget);
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text('K7Q2M9X4PA'), findsOneWidget);
      expect(find.text('20000 FCFA'), findsOneWidget);
      expect(find.textContaining('24 Dec 2026'), findsNothing, reason: 'the date only from the event');
      expect(find.text('Palais des Congres, Yaounde'), findsNothing, reason: 'the venue only from the event');
    });

    testWidgets('neither the event nor the order read: "Event - VIP", still with its QR', (tester) async {
      tester.view.physicalSize = const Size(390, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
      await seed(order: false);
      await tester.pumpWidget(GetMaterialApp(theme: DsTheme.light(), home: const MyEventTicketsScreen()));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull);
      expect(find.text('Event - VIP'), findsOneWidget);
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text('K7Q2M9X4PA'), findsOneWidget);
    });
  });

  group('the ticket card', () {
    Future<void> phone(WidgetTester tester, {double height = 2400}) async {
      tester.view.physicalSize = Size(390, height);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
    }

    Widget host(Widget child) => GetMaterialApp(
      theme: DsTheme.light(),
      home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: child)),
    );

    testWidgets('valid: title, date in Douala, venue, holder, type, price, number, a large QR of qrValue and the code under it', (tester) async {
      await phone(tester);
      final FakeFirebaseFirestore db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      await db.collection('event_tickets').doc('evt_abc_1').set(ticketDoc('evt_abc_1'));
      final EventTicket t = EventTicket.fromJson((await db.collection('event_tickets').doc('evt_abc_1').get()).data()!);
      await tester.pumpWidget(host(EventTicketCard(ticket: t, event: event(end: jazzEnd))));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Jazz Night - VIP'), findsOneWidget);
      expect(find.text('Thu 24 Dec 2026, 20:00 - 23:30'), findsOneWidget);
      expect(find.text('Palais des Congres, Yaounde'), findsOneWidget);
      expect(find.text('Amina Bello'), findsOneWidget);
      expect(find.text('VIP'), findsOneWidget);
      expect(find.text('20000 FCFA'), findsOneWidget);
      expect(find.text('evt_abc_1'), findsOneWidget);
      expect(find.text('Valid'), findsOneWidget);
      final Finder qr = find.byType(QrImageView);
      expect(qr, findsOneWidget);
      final QrImageView view = tester.widget<QrImageView>(qr);
      expect(view.key, const ValueKey('ticket-qr:SPDEVT:evt_abc_1:K7Q2M9X4PA'));
      expect(view.backgroundColor, Colors.white);
      expect(tester.getSize(qr).width, greaterThanOrEqualTo(220), reason: 'large enough to scan at the door');
      final Finder code = find.text('K7Q2M9X4PA');
      expect(code, findsOneWidget);
      expect(tester.getTopLeft(code).dy, greaterThan(tester.getBottomLeft(qr).dy), reason: 'the code under the QR');
      expect(tester.widget<Text>(code).style!.fontSize, greaterThanOrEqualTo(28));
    });

    testWidgets('used: "Used" with the time in the event\'s zone, no QR, no code', (tester) async {
      await phone(tester);
      await tester.pumpWidget(host(EventTicketCard(ticket: ticket('evt_abc_1', status: 'used', usedAt: DateTime.utc(2026, 12, 24, 19, 40)), event: event())));
      await tester.pump();
      expect(find.byType(QrImageView), findsNothing);
      expect(find.text('K7Q2M9X4PA'), findsNothing);
      expect(find.text('Used'), findsNWidgets(2), reason: 'the chip and the status in place of the QR');
      expect(find.text('Used on Thu 24 Dec 2026, 20:40'), findsOneWidget);
    });

    testWidgets('refunded / canceled tickets: their status in place of the QR', (tester) async {
      await phone(tester);
      for (final (String status, String label) in [('refunded', 'Refunded'), ('canceled', 'Canceled')]) {
        await tester.pumpWidget(host(EventTicketCard(key: ValueKey(status), ticket: ticket('evt_abc_1', status: status), event: event())));
        await tester.pump();
        expect(find.byType(QrImageView), findsNothing);
        expect(tester.widget<Text>(find.byKey(const ValueKey('event-ticket-status'))).data, label);
      }
    });

    testWidgets('a canceled event: "Canceled - refunded to your wallet"', (tester) async {
      await phone(tester);
      await tester.pumpWidget(host(EventTicketCard(ticket: ticket('evt_abc_1'), event: event(status: 'canceled'))));
      await tester.pump();
      expect(find.byType(QrImageView), findsNothing);
      expect(find.text('Canceled - refunded to your wallet'), findsOneWidget);
      expect(find.text('Canceled'), findsOneWidget, reason: 'the chip');
    });

    testWidgets('a postponed event: the note, and the QR still shows', (tester) async {
      await phone(tester);
      await tester.pumpWidget(host(EventTicketCard(ticket: ticket('evt_abc_1'), event: event(status: 'postponed', note: 'New date to be announced'))));
      await tester.pump();
      expect(find.text('Postponed'), findsOneWidget);
      expect(find.textContaining('New date to be announced'), findsOneWidget);
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text('K7Q2M9X4PA'), findsOneWidget);
    });
  });

  group('My tickets', () {
    late FakeFirebaseFirestore db;

    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    setUp(() async {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      EventTicketService.uidSource = () => 'amina';
    });

    testWidgets('the events newest first, each ticket with its QR', (tester) async {
      tester.view.physicalSize = const Size(390, 6000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
      await db.collection('events').doc('ev_jazz').set(eventDoc('ev_jazz'));
      await db.collection('events').doc('ev_cup').set(eventDoc('ev_cup', title: 'Cup final', start: DateTime.utc(2027, 1, 10, 15)));
      await db.collection('event_tickets').doc('evt_abc_1').set(ticketDoc('evt_abc_1'));
      await db.collection('event_tickets').doc('evt_cup_1').set(ticketDoc('evt_cup_1', event: 'ev_cup', order: 'evo_cup', type: 'Classic', price: 5000, code: 'CUPCODE123'));
      await tester.pumpWidget(GetMaterialApp(theme: DsTheme.light(), home: const MyEventTicketsScreen()));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('My tickets'), findsOneWidget);
      expect(find.text('Cup final - Classic'), findsOneWidget);
      expect(find.text('Jazz Night - VIP'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Cup final - Classic')).dy, lessThan(tester.getTopLeft(find.text('Jazz Night - VIP')).dy), reason: 'the newest event first');
      expect(find.byType(QrImageView), findsNWidgets(2));
      expect(find.text('CUPCODE123'), findsOneWidget);
    });

    testWidgets('none: the empty state', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
      await db.collection('event_tickets').doc('evt_zzz_1').set(ticketDoc('evt_zzz_1', user: 'someone_else'));
      await tester.pumpWidget(GetMaterialApp(theme: DsTheme.light(), home: const MyEventTicketsScreen()));
      await settle(tester);
      expect(find.text('No tickets yet'), findsOneWidget);
      expect(find.byType(QrImageView), findsNothing);
    });
  });
}
