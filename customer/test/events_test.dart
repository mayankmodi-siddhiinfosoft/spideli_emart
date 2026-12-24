// Spideli F5 (APP-SPEC-F5-EVENT-TICKETS sections 2.1-2.4, 3.1-3.3; the
// user's decisions of 1 Dec 2026): an Event section's events, the status
// rule, the quantity box, the checkout request the app writes, the methods,
// the event's own time zone, the ID token header the website page gets
// (events and #114, never F14), and the page's statuses.
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/event_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/events/event_checkout_screen.dart';
import 'package:customer/screen_ui/events/event_details_screen.dart';
import 'package:customer/screen_ui/events/events_home_screen.dart';
import 'package:customer/screen_ui/finance/finance_topup_screen.dart';
import 'package:customer/service/event_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/provider_subscription_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/event_checkout_rules.dart';
import 'package:customer/utils/event_rules.dart';
import 'package:customer/utils/finance_topup_rules.dart';
import 'package:customer/utils/home_services.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

/// "Now" in every test: 1 Dec 2026, noon UTC.
final DateTime now = DateTime.utc(2026, 12, 1, 12);

/// An event as the admin panel writes it (spec 2.3).
Map<String, dynamic> eventDoc(
  String id, {
  String section = 'evs',
  String region = 'yde',
  String category = 'concert',
  bool published = true,
  bool featured = false,
  String status = 'active',
  DateTime? start,
  DateTime? end,
  Object maxPerOrder = 10,
  Map<String, dynamic>? types,
}) =>
    {
      'id': id,
      'title': 'Jazz Night $id',
      'sectionId': section,
      'regionId': region,
      'currency': 'XAF',
      'timezone': 'Africa/Douala',
      'categoryId': category,
      'categoryName': 'Concert',
      'organizerId': 'org1',
      'organizerName': 'Live Nation CM',
      'image': '',
      'startAt': Timestamp.fromDate(start ?? DateTime.utc(2026, 12, 24, 19)),
      'endAt': end == null ? null : Timestamp.fromDate(end),
      'venueName': 'Palais des Sports',
      'venueAddress': 'Warda, Yaounde',
      'latitude': 3.87,
      'longitude': 11.52,
      'description': 'Line one\nLine two',
      'program': '20:00 doors',
      'accessInfo': 'Bus 3',
      'practicalInfo': 'Bring your ID',
      'conditions': 'No refund\nNo re-entry',
      'documents': [
        {'name': 'Programme', 'url': 'https://example.com/p.pdf'},
        {'name': 'Not https', 'url': 'http://example.com/x.pdf'},
      ],
      'ticketTypes': types ??
          {
            'classic': {'id': 'classic', 'name': 'Classic', 'price': 5000, 'quantity': 100, 'sold': 0, 'order': 1, 'isActive': true},
            'vip': {'id': 'vip', 'name': 'VIP', 'price': 20000, 'quantity': 20, 'sold': 0, 'order': 2, 'isActive': true},
          },
      'fromPrice': 5000,
      'totalQuantity': 120,
      'ticketsSold': 0,
      'status': status,
      'statusNote': status == 'postponed' ? 'New date to be announced' : '',
      'isPublished': published,
      'isFeatured': featured,
      'maxPerOrder': maxPerOrder,
    };

EventModel event(String id, {Map<String, dynamic>? types, String status = 'active', DateTime? start, DateTime? end, Object maxPerOrder = 10}) =>
    EventModel.fromJson(eventDoc(id, types: types, status: status, start: start, end: end, maxPerOrder: maxPerOrder), id: id);

Map<String, dynamic> type(String id, int quantity, int sold, {bool active = true, num price = 5000}) => {'id': id, 'name': id, 'price': price, 'quantity': quantity, 'sold': sold, 'isActive': active};

/// Yaounde, priced in XAF (FCFA, no decimals).
Future<void> seedRegion(FakeFirebaseFirestore db) async {
  await db.collection('currencies').doc('xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'decimal_degits': 0, 'symbolAtRight': true, 'isActive': true});
  await db.collection('regions').doc('yde').set({'id': 'yde', 'name': 'Yaounde', 'currencyId': 'xaf', 'publish': true});
  await RegionService.ensureLoaded(force: true);
}

void main() {
  // FieldValue.serverTimestamp() binds the field-value factory the first time
  // it is used: make the fake Firestore first, so every test gets the fake one.
  setUpAll(FakeFirebaseFirestore.new);

  setUp(() {
    EventService.now = () => now;
    TransactionGuard.reset();
    EventService.regionsSource = () => const ['yde'];
  });

  group('the models read tolerantly (spec 2.2 and 2.3)', () {
    test('ticketTypes is a map; prices numbers or text; dates Timestamps; defaults for the missing', () {
      final e = EventModel.fromJson({
        'title': ' Jazz ',
        'startAt': Timestamp.fromDate(DateTime.utc(2026, 12, 24, 19)),
        'endAt': '2026-12-24T22:00:00Z',
        'ticketTypes': {
          'b': {'name': 'VIP', 'price': '20000', 'quantity': '20', 'sold': 2, 'order': 2},
          'a': {'name': 'Classic', 'price': 5000.0, 'quantity': 100, 'order': 1, 'isActive': false},
        },
        'latitude': '3.87',
        'maxPerOrder': 500,
        'documents': [
          {'name': 'Plan', 'url': 'https://x.com/a.pdf'},
          {'name': 'Bad', 'url': 'ftp://x'},
          'not a map',
        ],
      }, id: 'e1');
      expect((e.id, e.title, e.status, e.isPublished, e.isFeatured, e.maxPerOrder), ('e1', 'Jazz', 'active', false, false, 10), reason: 'out of 1-100: the default');
      expect(e.startAt!.toUtc(), DateTime.utc(2026, 12, 24, 19));
      expect(e.endAt!.toUtc(), DateTime.utc(2026, 12, 24, 22));
      expect([for (final t in e.ticketTypes) t.id], ['a', 'b'], reason: 'by order; the map key is the id');
      expect((e.type('b')!.price, e.type('b')!.quantity, e.type('b')!.sold, e.type('b')!.left), (20000, 20, 2, 18));
      expect((e.type('a')!.isActive, e.type('a')!.sold), (false, 0));
      expect((e.latitude, e.longitude, e.hasLocation), (3.87, null, false));
      expect([for (final d in e.documents) d.name], ['Plan']);
      expect((e.fromPrice, e.currency, e.timezone, e.statusNote), (null, '', '', ''));
      final empty = EventModel.fromJson(const {});
      expect((empty.id, empty.startAt, empty.maxPerOrder, empty.status, empty.isPublished), ('', null, 10, 'active', false));
      expect(empty.ticketTypes, isEmpty);
    });

    test('categories by order then title, the switched-off dropped; an organizer\'s phone from its parts', () {
      final list = [
        EventCategory.fromJson({'title': 'Sport', 'order': 2}, id: 's'),
        EventCategory.fromJson({'title': 'Show', 'order': '1'}, id: 'sh'),
        EventCategory.fromJson({'title': 'Concert', 'order': 1}, id: 'c'),
        EventCategory.fromJson({'title': 'Off', 'order': 0, 'isActive': false}, id: 'o'),
      ].where((c) => c.isActive).toList()
        ..sort(EventCategory.byOrder);
      expect([for (final c in list) c.id], ['c', 'sh', 's']);
      expect(EventOrganizer.fromJson({'countryCode': '+237', 'phoneNumber': '650000001'}).phone, '+237 650000001');
    });
  });

  group('the status the customer sees (spec 2.3, the numbered rule)', () {
    EventStatus statusOf(Map<String, dynamic> types, {String status = 'active', DateTime? start, DateTime? end}) => EventRules.status(event('e', types: types, status: status, start: start, end: end), now: now);
    final open = {'a': type('a', 100, 0)};

    test('1. canceled, postponed: before anything else', () {
      expect(statusOf(open, status: 'canceled'), EventStatus.canceled);
      expect(statusOf(open, status: 'postponed'), EventStatus.postponed);
      expect(statusOf({'a': type('a', 10, 10)}, status: 'canceled', start: DateTime.utc(2026, 1, 1)), EventStatus.canceled, reason: 'canceled beats ended and sold out');
      expect(event('e', status: 'postponed').statusNote, 'New date to be announced');
    });

    test('2. ended: its end, or its start without an end, is past', () {
      expect(statusOf(open, start: DateTime.utc(2026, 11, 30), end: DateTime.utc(2026, 12, 1, 11)), EventStatus.ended);
      expect(statusOf(open, start: DateTime.utc(2026, 11, 30, 20)), EventStatus.ended, reason: 'no end: the start');
      expect(statusOf(open, start: DateTime.utc(2026, 12, 1, 10), end: DateTime.utc(2026, 12, 1, 23)), EventStatus.available, reason: 'started, not over');
      expect(statusOf({'a': type('a', 10, 10)}, start: DateTime.utc(2026, 11, 1)), EventStatus.ended, reason: 'ended beats sold out');
    });

    test('3. sold out, almost sold out (left <= max(1, ceil(total x 10 %))), available; switched-off types left out', () {
      expect(statusOf({'a': type('a', 20, 20), 'b': type('b', 10, 12)}), EventStatus.soldOut, reason: 'oversold counts as 0 left');
      expect(statusOf({'a': type('a', 20, 0, active: false)}), EventStatus.soldOut, reason: 'no type on: none left');
      // Total 30: from 3 left (30 x 0.1 is 3.0000000000000004 in floating point).
      expect(statusOf({'a': type('a', 20, 17), 'b': type('b', 10, 10)}), EventStatus.almostSoldOut);
      expect(statusOf({'a': type('a', 20, 16), 'b': type('b', 10, 10)}), EventStatus.available);
      // Total 100: from 10 left.
      expect(statusOf({'a': type('a', 100, 90)}), EventStatus.almostSoldOut);
      expect(statusOf({'a': type('a', 100, 89)}), EventStatus.available);
      // Total 5: max(1, ceil(0.5)) = 1.
      expect(statusOf({'a': type('a', 5, 4)}), EventStatus.almostSoldOut);
      expect(statusOf({'a': type('a', 5, 3)}), EventStatus.available);
      expect(statusOf({'a': type('a', 100, 95), 'off': type('off', 1000, 0, active: false)}), EventStatus.almostSoldOut, reason: 'a type switched off counts neither in left nor in total');
      expect([EventRules.almostSoldOutFrom(0), EventRules.almostSoldOutFrom(1), EventRules.almostSoldOutFrom(9), EventRules.almostSoldOutFrom(10), EventRules.almostSoldOutFrom(11), EventRules.almostSoldOutFrom(30), EventRules.almostSoldOutFrom(31)], [1, 1, 1, 1, 2, 3, 4]);
    });

    test('buying only when Available or Almost sold out; a type on sale when on and sold < quantity', () {
      expect({for (final s in EventStatus.values) s: s.canBuy}, {
        EventStatus.canceled: false,
        EventStatus.postponed: false,
        EventStatus.ended: false,
        EventStatus.soldOut: false,
        EventStatus.almostSoldOut: true,
        EventStatus.available: true,
      });
      expect(EventRules.onSale(EventTicketType.fromJson(type('a', 10, 9))), isTrue);
      expect(EventRules.onSale(EventTicketType.fromJson(type('a', 10, 10))), isFalse);
      expect(EventRules.onSale(EventTicketType.fromJson(type('a', 10, 0, active: false))), isFalse);
    });
  });

  group('the quantity box (spec 3.2)', () {
    final e = event('e', maxPerOrder: 5, types: {'classic': type('classic', 100, 98), 'vip': type('vip', 20, 0, price: 20000), 'gone': type('gone', 10, 10)});

    test('each type from 0 to min(left, maxPerOrder)', () {
      expect(EventRules.maxOf(e, e.type('classic')!), 2, reason: '2 left');
      expect(EventRules.maxOf(e, e.type('vip')!), 5, reason: 'maxPerOrder');
      expect(EventRules.maxOf(e, e.type('gone')!), 0, reason: 'sold out');
      expect(EventRules.withQuantity(e, {}, 'classic', 9), {'classic': 2});
      expect(EventRules.withQuantity(e, {'classic': 2}, 'classic', -1), isEmpty);
      expect(EventRules.withQuantity(e, {}, 'gone', 1), isEmpty);
      expect(EventRules.withQuantity(e, {}, 'nope', 1), isEmpty);
    });

    test('the total of all types at most maxPerOrder; a message while the choice is wrong', () {
      expect(EventRules.problem(e, {}, now: now), EventChoiceProblem.empty);
      expect(EventRules.problem(e, {'classic': 2, 'vip': 3}, now: now), isNull);
      expect(EventRules.problem(e, {'classic': 2, 'vip': 4}, now: now), EventChoiceProblem.overTotal);
      expect(EventRules.problem(e, {'classic': 3}, now: now), EventChoiceProblem.overLeft, reason: 'the event changed meanwhile');
      expect(EventRules.problem(e, {'gone': 1}, now: now), EventChoiceProblem.notOnSale);
      expect(EventRules.problem(event('x', status: 'postponed'), {'classic': 1}, now: now), EventChoiceProblem.notBuyable);
      expect(EventRules.message(EventChoiceProblem.overTotal), 'At most @max tickets per purchase.');
      expect(EventRules.message(null), isNull);
      expect(EventRules.total(e, {'classic': 2, 'vip': 3}), 70000, reason: 'shown only: never sent');
      expect(EventRules.count({'classic': 2, 'vip': 3}), 5);
      expect(event('d', maxPerOrder: '').maxPerOrder, 10, reason: 'default 10');
      expect(event('d', maxPerOrder: '4').maxPerOrder, 4, reason: 'as text');
    });
  });

  group('the checkout request (decision of 1 Dec 2026)', () {
    final e = event('jazz', types: {'classic': type('classic', 100, 0), 'vip': type('vip', 20, 0, price: 20000)});
    const keys = {'id', 'eventId', 'customerId', 'method', 'items', 'quantity', 'regionId', 'sectionId', 'source', 'status', 'createdAt'};

    test('exactly these keys; never a price, amount or commission; a holder name per ticket', () {
      final r = EventCheckouts.request(
        id: 'evc_Ab12',
        event: e,
        customerId: 'amina',
        method: 'mycoolpay',
        chosen: {'vip': 2, 'classic': 1},
        names: {
          'vip': ['  Moussa Diallo ', ''],
        },
        buyerName: 'Amina Bello',
      );
      expect(r.keys.toSet(), keys);
      expect((r['id'], r['eventId'], r['customerId'], r['method'], r['quantity'], r['regionId'], r['sectionId'], r['source'], r['status']), ('evc_Ab12', 'jazz', 'amina', 'mycoolpay', 3, 'yde', 'evs', 'app', 'created'));
      expect(r['createdAt'], FieldValue.serverTimestamp());
      expect(r['items'], [
        {'ticketTypeId': 'classic', 'quantity': 1, 'holderNames': ['Amina Bello']},
        {'ticketTypeId': 'vip', 'quantity': 2, 'holderNames': ['Moussa Diallo', 'Amina Bello']},
      ], reason: 'in the event\'s order of types; a blank name is the buyer\'s');
      for (final String serverOnly in ['price', 'amount', 'total', 'commission', 'organizerAmount', 'currency', 'eventTitle', 'customerName', 'orderId']) {
        expect(r.containsKey(serverOnly), isFalse, reason: '$serverOnly: the server re-prices');
      }
      for (final item in r['items'] as List) {
        expect((item as Map).keys.toSet(), {'ticketTypeId', 'quantity', 'holderNames'});
      }
      expect(EventCheckouts.newId('Xy'), 'evc_Xy');
      expect(EventCheckouts.holderNames(['x' * 100], 1, fallback: 'B').single.length, EventCheckouts.holderNameMax);
    });

    test('written to event_checkouts with an evc_ id, and nothing else', () async {
      final db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      EventService.uidSource = () => 'amina';
      final String id = await EventService.createCheckout(event: e, method: 'wallet', chosen: {'vip': 1}, names: const {}, buyerName: 'Amina Bello');
      expect(id, startsWith('evc_'));
      expect(id.length, 'evc_'.length + 20, reason: 'a Firestore auto id');
      final stored = (await db.collection('event_checkouts').doc(id).get()).data()!;
      expect(stored.keys.toSet(), keys);
      expect(stored['createdAt'], isA<Timestamp>());
      for (final String c in ['event_orders', 'event_tickets', 'wallet', 'users', 'events']) {
        expect((await db.collection(c).get()).docs, isEmpty, reason: '$c: the server writes it');
      }
    });

    test('never another method, a wrong choice, or without a signed-in customer', () async {
      FireStoreUtils.fireStore = FakeFirebaseFirestore();
      EventService.uidSource = () => 'amina';
      expect(() => EventService.createCheckout(event: e, method: 'stripe', chosen: {'vip': 1}, names: const {}, buyerName: 'A'), throwsArgumentError);
      expect(() => EventService.createCheckout(event: e, method: 'wallet', chosen: {'vip': 11}, names: const {}, buyerName: 'A'), throwsStateError);
      EventService.uidSource = () => '';
      expect(() => EventService.createCheckout(event: e, method: 'wallet', chosen: {'vip': 1}, names: const {}, buyerName: 'A'), throwsStateError);
    });
  });

  group('the methods (as #114)', () {
    test('a guest none; signed in, the wallet then the website gateways in order', () {
      expect(EventCheckouts.available(signedIn: false, gateways: {'mycoolpay'}), isEmpty);
      expect(EventCheckouts.available(signedIn: true, gateways: const {}), ['wallet']);
      expect(EventCheckouts.available(signedIn: true, gateways: {'pispi', 'mycoolpay', 'stripe'}), ['wallet', 'mycoolpay', 'pispi']);
      expect(EventCheckouts.walletCovers(40000, 40000), isTrue);
      expect(EventCheckouts.walletCovers(39999, 40000), isFalse);
      expect(EventCheckouts.walletCovers(null, 1), isFalse);
    });

    test('a gateway on for the event\'s region and taking its currency', () {
      expect(EventCheckouts.gatewayOffered('mycoolpay', {'isEnabled': true}, regionId: 'yde', currency: 'XAF'), isTrue);
      expect(EventCheckouts.gatewayOffered('mycoolpay', {'isEnabled': true, 'regionIds': ['dla']}, regionId: 'yde', currency: 'XAF'), isFalse);
      expect(EventCheckouts.gatewayOffered('sebpay_gn', {'isEnabled': true}, regionId: 'yde', currency: 'XAF'), isFalse, reason: 'GNF only');
      expect(EventCheckouts.gatewayOffered('mycoolpay', {'isEnabled': false}, regionId: 'yde', currency: 'XAF'), isFalse);
      expect(EventCheckouts.gatewayOffered('wallet', {'isEnabled': true}, regionId: 'yde', currency: 'XAF'), isFalse);
    });

    test('read from settings for the event: its region and currency', () async {
      final db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      await seedRegion(db);
      await db.collection('settings').doc('mycoolpay_settings').set({'isEnabled': true});
      await db.collection('settings').doc('pispi_settings').set({'isEnabled': true});
      await db.collection('settings').doc('mypvit_settings').set({'isEnabled': true, 'regionIds': ['lbv']});
      expect(await EventService.websiteGateways(event('e')), {'mycoolpay'});
    });
  });

  group('dates in the event\'s own time zone', () {
    test('Africa/Douala (UTC+1), whatever the phone\'s zone', () {
      final DateTime at = DateTime.utc(2026, 12, 24, 19);
      expect(EventTime.dateTime(at, 'Africa/Douala'), 'Thu 24 Dec 2026 · 20:00');
      expect(EventTime.time(at, 'Asia/Kolkata'), '00:30');
      expect(EventTime.range(at, DateTime.utc(2026, 12, 24, 22), 'Africa/Douala'), 'Thu 24 Dec 2026 · 20:00 - 23:00');
      expect(EventTime.range(at, DateTime.utc(2026, 12, 25, 23), 'Africa/Douala'), 'Thu 24 Dec 2026 · 20:00 - Sat 26 Dec 2026 · 00:00');
      expect(EventTime.dateTime(null, 'Africa/Douala'), '');
    });

    test('an unknown or missing zone: the phone\'s own time', () {
      final DateTime at = DateTime.utc(2026, 12, 24, 19);
      final String local = DateFormat('EEE d MMM yyyy · HH:mm').format(at.toLocal());
      expect(EventTime.dateTime(at, 'Mars/Olympus'), local);
      expect(EventTime.dateTime(at, ''), local);
      expect(EventTime.dateTime(at, null), local);
    });
  });

  group('the lists (spec 3.1, 3.2 and 2.4)', () {
    late FakeFirebaseFirestore db;

    setUp(() async {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      await seedRegion(db);
      final events = db.collection('events');
      await events.doc('late').set(eventDoc('late', start: DateTime.utc(2027, 2, 1)));
      await events.doc('soon').set(eventDoc('soon', start: DateTime.utc(2026, 12, 10), featured: true));
      await events.doc('ended').set(eventDoc('ended', start: DateTime.utc(2026, 11, 1)));
      await events.doc('draft').set(eventDoc('draft', published: false));
      await events.doc('abroad').set(eventDoc('abroad', region: 'lbv'));
      await events.doc('other').set(eventDoc('other', section: 'evs2'));
      await events.doc('sport').set(eventDoc('sport', category: 'sport'));
    });

    test('published, of the section, in the customer\'s regions, not ended, by startAt', () async {
      expect([for (final e in await EventService.events('evs')) e.id], ['soon', 'sport', 'late']);
      EventService.regionsSource = () => const [];
      expect([for (final e in await EventService.events('evs')) e.id], ['soon', 'abroad', 'sport', 'late'], reason: 'no region known: every region; the same time by title');
      expect(await EventService.event('draft'), isNull, reason: 'only published events are shown');
    });

    test('search by title or venue, and the category chip', () {
      final e = event('x');
      expect(EventRules.matches(e, query: 'jazz'), isTrue);
      expect(EventRules.matches(e, query: 'PALAIS'), isTrue);
      expect(EventRules.matches(e, query: 'opera'), isFalse);
      expect(EventRules.matches(e, categoryId: 'concert'), isTrue);
      expect(EventRules.matches(e, categoryId: 'sport'), isFalse);
    });

    test('similar: same category, published, not ended, not this one, up to 6', () async {
      final List<EventModel> list = await EventService.similar((await EventService.event('late'))!);
      expect([for (final e in list) e.id], ['soon']);
      for (int i = 0; i < 8; i++) {
        await db.collection('events').doc('c$i').set(eventDoc('c$i'));
      }
      expect((await EventService.similar((await EventService.event('late'))!)).length, 6);
    });

    test('banners of the section: published, the customer\'s regions, by set_order, by position', () async {
      final b = db.collection('banner_items');
      await b.doc('t2').set({'sectionId': 'evs', 'is_publish': true, 'position': 'top', 'set_order': '2', 'photo': 'https://x/2.jpg', 'redirect_type': 'event', 'redirect_id': 'soon'});
      await b.doc('t1').set({'sectionId': 'evs', 'is_publish': true, 'position': 'top', 'set_order': 1, 'photo': 'https://x/1.jpg', 'redirect_type': ''});
      await b.doc('m').set({'sectionId': 'evs', 'is_publish': true, 'position': 'middle', 'photo': 'https://x/m.jpg'});
      await b.doc('bt').set({'sectionId': 'evs', 'is_publish': true, 'position': 'bottom_up', 'photo': 'https://x/b.jpg'});
      await b.doc('off').set({'sectionId': 'evs', 'is_publish': false, 'position': 'top', 'photo': 'https://x/o.jpg'});
      await b.doc('away').set({'sectionId': 'evs', 'is_publish': true, 'position': 'top', 'photo': 'https://x/a.jpg', 'regionIds': ['lbv']});
      await b.doc('food').set({'sectionId': 'food', 'is_publish': true, 'position': 'top', 'photo': 'https://x/f.jpg'});
      final r = await EventService.banners('evs');
      expect([for (final x in r.top) x.photo], ['https://x/1.jpg', 'https://x/2.jpg']);
      expect([for (final x in r.middle) x.photo], ['https://x/m.jpg']);
      expect([for (final x in r.bottom) x.photo], ['https://x/b.jpg']);
      expect((r.top.last.redirect_type, r.top.last.redirect_id), ('event', 'soon'));
    });

    test('a home banner of redirect_type "event" opens that event', () {
      expect(HomeBanner(imageUrl: 'x', redirectType: 'event', redirectId: 'soon').targetIn('event-service'), BannerTarget.event);
      expect(HomeBanner(imageUrl: 'x', redirectType: '', redirectId: '').targetIn('event-service'), BannerTarget.none);
      expect(EventSection.isEvent(SectionModel(serviceTypeFlag: 'event-service')), isTrue);
      expect(EventSection.isEvent(SectionModel(serviceTypeFlag: 'ondemand-service')), isFalse);
    });
  });

  group('the website page gets the customer\'s ID token (events and #114, never F14)', () {
    tearDown(() {
      websiteIdToken = () async => null;
      openWebsitePage = (browser) async => await Get.to<Map<String, dynamic>?>(() => browser);
    });

    test('Authorization: Bearer <token>; none without a token', () async {
      expect(FinanceTopups.bearerHeaders('tok'), {'Authorization': 'Bearer tok'});
      expect(FinanceTopups.bearerHeaders(''), isNull);
      expect(FinanceTopups.bearerHeaders(null), isNull);
      websiteIdToken = () async => 'id-1';
      expect(await websiteAuthHeaders(), {'Authorization': 'Bearer id-1'});
      websiteIdToken = () async => throw StateError('offline');
      expect(await websiteAuthHeaders(), isNull);
    });

    test('the browsers: the event\'s carries it; F14\'s none', () {
      FireStoreUtils.fireStore = FakeFirebaseFirestore();
      final Map<String, String> h = {'Authorization': 'Bearer id-1'};
      final ev = eventCheckoutBrowser(id: 'evc_1', method: 'wallet', headers: h);
      expect((ev.headers, ev.page, ev.topupId), (h, Uri.parse('https://spideli.com/events/app/evc_1'), 'evc_1'));
      expect(ev.isFinal!({'status': 'refunded_sold_out'}), isTrue);
      expect(ev.isFinal!({'status': 'paying'}), isFalse);
      const f14 = FinanceTopupScreen(topupId: 'Ab12Cd34Ef56Gh78Ij90', title: 'PI-SPI');
      expect((f14.headers, f14.isFinal, f14.page), (null, null, null), reason: 'F14 opens its page as before');
    });
  });

  group('the event checkout page and its statuses (spec 3.3)', () {
    const id = 'evc_Ab12Cd34Ef56Gh78Ij90';
    final String page = EventCheckouts.page(id).toString();

    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
    }

    Future<(Map<String, dynamic>?, bool)> run(WidgetTester tester, StreamController<Map<String, dynamic>?> status, Future<void> Function() during, {bool events = true}) async {
      Map<String, dynamic>? result;
      bool closed = false;
      await tester.pumpWidget(GetMaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await Navigator.of(context).push<Map<String, dynamic>?>(MaterialPageRoute(
                  builder: (_) => FinanceTopupScreen(
                    topupId: id,
                    title: 'Wallet',
                    page: EventCheckouts.page(id),
                    leaveMessage: EventCheckouts.leaveMessage,
                    showWebView: false,
                    status: status.stream,
                    readNow: () async => null,
                    headers: const {'Authorization': 'Bearer t'},
                    isFinal: events ? EventCheckouts.isFinalData : null,
                  ),
                ));
                closed = true;
              },
              child: const Text('buy'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('buy'));
      await settle(tester);
      await during();
      return (result, closed);
    }

    testWidgets('the page missing (404) or failing (5xx): the panel and Retry; another page\'s error shows as it is', (tester) async {
      final status = StreamController<Map<String, dynamic>?>();
      await run(tester, status, () async {
        final s = tester.state<FinanceTopupScreenState>(find.byType(FinanceTopupScreen));
        s.httpError(404, Uri.parse(page));
        s.pageStarted(page);
        s.pageFinished(page);
        await settle(tester);
        expect(find.text('Could not open the payment page.'), findsOneWidget);
        await tester.tap(find.text('Retry'));
        await tester.pump();
        s.pageStarted(page);
        s.httpError(503, null);
        s.pageFinished(page);
        await settle(tester);
        expect(find.text('Retry'), findsOneWidget, reason: 'iOS: no address, the page started stands in');
        expect(FinanceTopups.pageError(status: 404, uri: FinanceTopups.page(id), shown: false, id: id, pageUri: EventCheckouts.page(id)), isFalse, reason: 'not the event page');
        expect(FinanceTopups.pageError(status: 403, uri: Uri.parse(page), shown: false, id: id, pageUri: EventCheckouts.page(id)), isFalse, reason: 'the website\'s refusal page');
        status.add({'status': 'completed'});
        await settle(tester);
      });
      unawaited(status.close());
    });

    testWidgets('client point 64: the event page missing (404): the panel says nothing was charged, and Back leaves at once with the request\'s last word', (tester) async {
      final status = StreamController<Map<String, dynamic>?>();
      final (r, closed) = await run(tester, status, () async {
        status.add({'status': 'created'});
        await tester.pump();
        final s = tester.state<FinanceTopupScreenState>(find.byType(FinanceTopupScreen));
        // Android's order, as on the phone: the HTTP error, then started, then finished.
        s.httpError(404, Uri.parse(page));
        s.pageStarted(page);
        s.pageFinished(page);
        await settle(tester);
        expect(find.text('Could not open the payment page.'), findsOneWidget);
        expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);
        expect(find.text('This payment page is not available right now. You were not charged.'), findsOneWidget);
        expect(find.text('The payment service did not answer. Please try again in a moment.'), findsNothing);
        await tester.tap(find.byIcon(Icons.arrow_back));
        await settle(tester);
        expect(find.text('Leave the payment?'), findsNothing, reason: 'nothing could be paid on a page that never opened');
      });
      expect((closed, r?['status']), (true, 'created'), reason: 'the request\'s own last word: "The payment was not started."');
      unawaited(status.close());
    });

    testWidgets('client point 64: the website failing (5xx): the service did not answer, never "not charged", and Back still asks', (tester) async {
      final status = StreamController<Map<String, dynamic>?>();
      final (r, closed) = await run(tester, status, () async {
        final s = tester.state<FinanceTopupScreenState>(find.byType(FinanceTopupScreen));
        // iOS's order: started, then the HTTP error naming no page, then finished.
        s.pageStarted(page);
        s.httpError(503, null);
        s.pageFinished(page);
        await settle(tester);
        expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);
        expect(find.text('The payment service did not answer. Please try again in a moment.'), findsOneWidget);
        expect(find.text('This payment page is not available right now. You were not charged.'), findsNothing, reason: 'the website may be at work on it');
        await tester.tap(find.byIcon(Icons.arrow_back));
        await settle(tester);
        expect(find.text('Leave the payment?'), findsOneWidget);
        expect(find.text(EventCheckouts.leaveMessage), findsOneWidget);
        await tester.tap(find.text('Stay'));
        await settle(tester);
        // The phone's own Back asks the same.
        await tester.binding.handlePopRoute();
        await settle(tester);
        expect(find.text('Leave the payment?'), findsOneWidget);
        await tester.tap(find.text('Stay'));
        await settle(tester);
        expect(find.byType(FinanceTopupScreen), findsOneWidget, reason: 'stayed');
        status.add({'status': 'completed', 'orderId': 'evo_1'});
        await settle(tester);
      });
      expect((closed, r?['status']), (true, 'completed'));
      unawaited(status.close());
    });

    testWidgets('created, paying (banner), then each final status closes; refunded_sold_out too', (tester) async {
      for (final s in ['completed', 'refunded_sold_out', 'failed', 'paid_not_credited']) {
        final status = StreamController<Map<String, dynamic>?>();
        final (r, closed) = await run(tester, status, () async {
          status.add({'status': 'created'});
          await tester.pump();
          status.add({'status': 'paying'});
          await tester.pump();
          expect(find.text('Payment in progress'), findsOneWidget);
          status.add({'status': s, 'orderId': 'evo_1'});
          await settle(tester);
        });
        expect((closed, r?['status']), (true, s));
        unawaited(status.close());
      }
    });

    testWidgets('F14\'s own statuses unchanged: refunded_sold_out is not one of a top-up\'s', (tester) async {
      final status = StreamController<Map<String, dynamic>?>();
      final (_, closed) = await run(tester, status, () async {
        status.add({'status': 'refunded_sold_out'});
        await settle(tester);
      }, events: false);
      expect(closed, isFalse);
      unawaited(status.close());
    });

    test('what the customer is told, and where they go', () {
      expect(EventCheckouts.title(EventCheckoutStatus.refundedSoldOut), 'Sold out meanwhile');
      expect(EventCheckouts.message(EventCheckoutStatus.refundedSoldOut), 'These tickets sold out meanwhile: the amount is back in your wallet.');
      expect({for (final s in [...EventCheckoutStatus.values, null]) s?.key: EventCheckouts.next(s)}, {
        'created': CheckoutNext.stay,
        'paying': CheckoutNext.close,
        'completed': CheckoutNext.showMine,
        'refunded_sold_out': CheckoutNext.close,
        'failed': CheckoutNext.stay,
        'paid_not_credited': CheckoutNext.close,
        null: CheckoutNext.close,
      });
      expect(EventCheckouts.failureReason({'status': 'failed', 'failureReason': ' Balance too low '}), 'Balance too low');
      expect(EventCheckouts.failureReason({'status': 'completed', 'failureReason': 'x'}), isNull);
    });
  });

  group('the screens', () {
    late FakeFirebaseFirestore db;

    Future<void> settle(WidgetTester tester, [int n = 10]) async {
      for (int i = 0; i < n; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> phone(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
    }

    Widget host(Widget home) => GetMaterialApp(theme: DsTheme.light(), builder: EasyLoading.init(), home: home);

    setUp(() async {
      EasyLoading.instance.animationDuration = Duration.zero;
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      Constant.currencyModel = CurrencyModel(code: 'XAF', symbol: 'FCFA', decimal: 0, symbolatright: true);
      Constant.userModel = null;
      EventService.uidSource = () => 'amina';
      ProviderSubscriptionService.uidSource = () => 'amina';
      await seedRegion(db);
      await db.collection('events').doc('jazz').set(eventDoc('jazz',
          maxPerOrder: 3,
          types: {
            'classic': {'id': 'classic', 'name': 'Classic', 'price': 5000, 'quantity': 100, 'sold': 98, 'order': 1},
            'vip': {'id': 'vip', 'name': 'VIP', 'price': 20000, 'quantity': 20, 'sold': 0, 'order': 2},
            'premium': {'id': 'premium', 'name': 'Premium', 'price': 50000, 'quantity': 5, 'sold': 5, 'order': 3},
          }));
      await db.collection('event_organizers').doc('org1').set({'name': 'Live Nation CM', 'description': 'Concerts since 2001', 'logo': ''});
      await db.collection('settings').doc('mycoolpay_settings').set({'isEnabled': true});
    });

    tearDown(() {
      Constant.userModel = null;
      websiteIdToken = () async => null;
      openWebsitePage = (browser) async => await Get.to<Map<String, dynamic>?>(() => browser);
    });

    testWidgets('the Events home: featured then upcoming, the ended / other region / unpublished left out, search', (tester) async {
      await phone(tester);
      final events = db.collection('events');
      await events.doc('gala').set(eventDoc('gala', featured: true, start: DateTime.utc(2026, 12, 5)));
      await events.doc('ended').set(eventDoc('ended', start: DateTime.utc(2026, 11, 1)));
      await events.doc('abroad').set(eventDoc('abroad', region: 'lbv'));
      await events.doc('draft').set(eventDoc('draft', published: false));
      await db.collection('event_categories').doc('concert').set({'title': 'Concert', 'order': 1});
      await tester.pumpWidget(host(EventsHomeScreen(section: SectionModel(id: 'evs', name: 'Events', serviceTypeFlag: 'event-service'))));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Featured'), findsOneWidget);
      expect(find.text('Jazz Night gala'), findsOneWidget);
      expect(find.text('Jazz Night jazz'), findsOneWidget);
      expect(find.text('Thu 24 Dec 2026 · 20:00'), findsOneWidget, reason: 'in Africa/Douala');
      for (final hidden in ['Jazz Night ended', 'Jazz Night abroad', 'Jazz Night draft']) {
        expect(find.text(hidden), findsNothing, reason: hidden);
      }
      expect(find.text('Concert'), findsWidgets);
      await tester.enterText(find.byType(TextField).first, 'gala');
      await settle(tester, 3);
      expect(find.text('Jazz Night jazz'), findsNothing);
      expect(find.text('Jazz Night gala'), findsOneWidget);
    });

    testWidgets('the event page: types with "n left" or Sold out, - and + from 0 to min(left, maxPerOrder), the total at most maxPerOrder', (tester) async {
      await phone(tester);
      await tester.pumpWidget(host(const EventDetailsScreen(eventId: 'jazz')));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Jazz Night jazz'), findsWidgets);
      expect(find.text('2 left'), findsOneWidget);
      expect(find.text('20 left'), findsOneWidget);
      expect(find.text('Sold out'), findsOneWidget, reason: 'Premium');
      expect(find.byKey(const Key('event_plus_premium')), findsNothing);
      expect(find.text('Live Nation CM'), findsWidgets);
      expect(find.text('No refund\nNo re-entry'), findsOneWidget, reason: 'the line breaks kept');
      expect(find.text('Programme'), findsOneWidget);
      expect(find.text('Not https'), findsNothing);
      DsButton buy() => tester.widget<DsButton>(find.byKey(const Key('event_buy')));
      DsIconButton btn(String key) => tester.widget<DsIconButton>(find.byKey(Key(key)));
      expect(buy().onPressed, isNull, reason: 'nothing chosen');
      expect(btn('event_minus_classic').onPressed, isNull, reason: 'from 0');

      await tester.tap(find.byKey(const Key('event_plus_classic')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('event_plus_classic')));
      await tester.pump();
      expect(tester.widget<Text>(find.byKey(const Key('event_qty_classic'))).data, '2');
      expect(btn('event_plus_classic').onPressed, isNull, reason: '2 left');
      expect(buy().onPressed, isNotNull);

      for (int i = 0; i < 3; i++) {
        await tester.tap(find.byKey(const Key('event_plus_vip')));
        await tester.pump();
      }
      expect(tester.widget<Text>(find.byKey(const Key('event_qty_vip'))).data, '3');
      expect(btn('event_plus_vip').onPressed, isNull, reason: 'maxPerOrder 3');
      expect(find.byKey(const Key('event_choice_message')), findsOneWidget, reason: '5 > 3 in all');
      expect(find.text('At most 3 tickets per purchase.'), findsOneWidget);
      expect(buy().onPressed, isNull);

      await tester.tap(find.byKey(const Key('event_minus_classic')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('event_minus_classic')));
      await tester.pump();
      expect(find.byKey(const Key('event_choice_message')), findsNothing);
      expect(buy().onPressed, isNotNull);
      expect(find.text('Tickets: 3 · 60000 FCFA'), findsOneWidget);

      // A guest sees everything but signs in to buy.
      await tester.tap(find.byKey(const Key('event_buy')));
      await settle(tester, 4);
      expect(find.text('Please log in to buy tickets'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settle(tester, 4);
      expect(find.byType(EventCheckoutScreen), findsNothing);
    });

    testWidgets('a postponed event: its note, and no buying', (tester) async {
      await phone(tester);
      await db.collection('events').doc('later').set(eventDoc('later', status: 'postponed'));
      await tester.pumpWidget(host(const EventDetailsScreen(eventId: 'later')));
      await settle(tester);
      expect(find.text('New date to be announced'), findsOneWidget);
      expect(find.byKey(const Key('event_plus_classic')), findsNothing);
      expect(tester.widget<DsButton>(find.byKey(const Key('event_buy'))).onPressed, isNull);
    });

    testWidgets('the checkout: names pre-filled and editable, the wallet and the gateways, Pay writes the request and opens the page with the token', (tester) async {
      await phone(tester);
      Constant.userModel = UserModel(id: 'amina', firstName: 'Amina', lastName: 'Bello', walletAmount: 50000);
      await db.collection('users').doc('amina').set({'id': 'amina', 'wallet_amount': 50000});
      final EventModel jazz = (await EventService.event('jazz'))!;
      websiteIdToken = () async => 'id-token-1';
      FinanceTopupScreen? opened;
      openWebsitePage = (browser) async {
        opened = browser;
        return {'status': 'failed', 'failureReason': 'Refused'};
      };
      await tester.pumpWidget(host(EventCheckoutScreen(event: jazz, chosen: const {'vip': 2})));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Amina Bello'), findsNWidgets(2), reason: 'each ticket pre-filled with the buyer');
      expect(find.text('Wallet'), findsOneWidget);
      expect(find.text('MyCoolPay'), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const Key('event_checkout_total'))).data, '40000 FCFA');
      await tester.enterText(find.descendant(of: find.byKey(const Key('event_holder_vip_1')), matching: find.byType(TextField)), 'Moussa Diallo');
      await tester.pump();

      await tester.tap(find.byKey(const Key('event_pay')));
      for (int i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await settle(tester, 4);

      final docs = (await db.collection('event_checkouts').get()).docs;
      expect(docs, hasLength(1));
      final stored = docs.single.data();
      expect(stored.keys.toSet(), {'id', 'eventId', 'customerId', 'method', 'items', 'quantity', 'regionId', 'sectionId', 'source', 'status', 'createdAt'});
      expect((stored['id'], stored['eventId'], stored['customerId'], stored['method'], stored['quantity'], stored['status'], stored['source']), (docs.single.id, 'jazz', 'amina', 'wallet', 2, 'created', 'app'));
      expect(stored['items'], [
        {'ticketTypeId': 'vip', 'quantity': 2, 'holderNames': ['Amina Bello', 'Moussa Diallo']},
      ]);
      expect(opened?.headers, {'Authorization': 'Bearer id-token-1'});
      expect(opened?.page, EventCheckouts.page(docs.single.id));
      expect(find.text('Payment not completed'), findsOneWidget);
      expect(find.textContaining('Reason: Refused'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await settle(tester, 4);
      expect(find.byType(EventCheckoutScreen), findsOneWidget, reason: 'not paid: the customer may try again');
    });

    testWidgets('no ID token: nothing is written, the customer is told to try again', (tester) async {
      await phone(tester);
      Constant.userModel = UserModel(id: 'amina', firstName: 'Amina', lastName: 'Bello', walletAmount: 50000);
      final EventModel jazz = (await EventService.event('jazz'))!;
      websiteIdToken = () async => null;
      bool opened = false;
      openWebsitePage = (browser) async {
        opened = true;
        return null;
      };
      await tester.pumpWidget(host(EventCheckoutScreen(event: jazz, chosen: const {'vip': 1})));
      await settle(tester);
      await tester.tap(find.byKey(const Key('event_pay')));
      for (int i = 0; i < 4; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect((await db.collection('event_checkouts').get()).docs, isEmpty);
      expect(opened, isFalse);
      expect(find.text('Could not start the payment. Check your connection and try again.'), findsOneWidget);
      // The toast runs out on the real clock (EasyLoading).
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2600)));
      await tester.pump(const Duration(seconds: 3));
      await settle(tester, 4);
    });
  });
}
