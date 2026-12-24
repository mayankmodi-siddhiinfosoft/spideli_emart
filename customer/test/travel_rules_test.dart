import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:customer/models/travel_model.dart';
import 'package:customer/utils/travel_rules.dart';
import 'package:flutter_test/flutter_test.dart';

/// Spideli Travel's pure rules (APP-SPEC-TR-TRAVEL 2.4, 2.5, 3.1-3.5; design
/// .qa/specs/TRAVEL-DESIGN.md T-D4-T-D8): a departure on sale, the arrival
/// (+1 the next day), the cities and shortcuts (case and accents ignored),
/// the search's results, the state a ticket shows (Missed / Expired at their
/// boundaries), what the customer may do with it, and the website's pages.
void main() {
  final DateTime now = DateTime(2026, 12, 22, 10);

  Map<String, dynamic> dep({
    String status = 'scheduled',
    DateTime? at,
    String region = 'yde',
    String from = 'Yaounde',
    String to = 'Douala',
    Object? onSale,
    Map<String, dynamic>? booked,
  }) =>
      {
        'status': status,
        'departAt': Timestamp.fromDate(at ?? now.add(const Duration(hours: 2))),
        'regionId': region,
        'from': {'city': from, 'place': 'Mvan'},
        'to': {'city': to, 'place': 'Bonaberi'},
        'date': '2026-12-22',
        'time': '12:00',
        'durationMin': 270,
        'classes': [
          {'key': 'std', 'name': 'Standard', 'price': 6000, 'seats': 40},
          {'key': 'vip', 'name': 'VIP', 'price': 10000, 'seats': 20},
        ],
        'booked': booked ?? {'std': 2},
        'companyOnSale': ?onSale,
      };

  TrDeparture d(String id, Map<String, dynamic> json) => TrDeparture.fromJson(json, id: id);

  group('a departure on sale (spec 2.4; T-D4)', () {
    test('scheduled, to come, its company on sale (only companyOnSale: false hides it)', () {
      expect(TrRules.onSale(d('a', dep()), now), isTrue);
      expect(TrRules.onSale(d('a', dep(onSale: true)), now), isTrue);
      expect(TrRules.onSale(d('a', dep(onSale: false)), now), isFalse);
      expect(TrRules.onSale(d('a', dep(onSale: 'false')), now), isFalse);
      expect(TrRules.onSale(d('a', dep(status: 'cancelled')), now), isFalse);
      expect(TrRules.onSale(d('a', dep(status: 'departed')), now), isFalse);
      expect(TrRules.onSale(d('a', dep(at: now)), now), isFalse, reason: 'leaving now is no longer on sale');
      expect(TrRules.onSale(d('a', {...dep(), 'departAt': null}), now), isFalse, reason: 'undated');
      expect(d('a', dep()).companyOnSale, isNull, reason: 'a departure that does not say');
    });

    test('seats left: seats less booked, never below 0; a full class; a class it does not have', () {
      final TrDeparture x = d('a', dep(booked: {'std': 38, 'vip': 25}));
      expect([x.seatsLeft('std'), x.seatsLeft('vip'), x.seatsLeft('eco'), TrRules.seatsLeft(x, 'std')], [2, 0, 0, 2]);
      expect(x.hasSeats, isTrue);
      final TrDeparture full = d('b', dep(booked: {'std': 40, 'vip': 20}));
      expect([full.hasSeats, TrRules.bookable(full, now), TrRules.bookable(x, now)], [false, false, true]);
      expect([TrRules.seatsLeftLabel(0).$1, TrRules.seatsLeftLabel(0).$2], ['tr_class_full', isEmpty]);
      expect([TrRules.seatsLeftLabel(12).$1, TrRules.seatsLeftLabel(12).$2], ['@n left', {'n': '12'}]);
    });

    test('the arrival: time + duration, "+1" the next day; local times only', () {
      expect(TrRules.arrival('07:00', 270), ('11:30', false));
      expect(TrRules.arrival('15:30', 270), ('20:00', false));
      expect(TrRules.arrival('21:45', 150), ('00:15', true));
      expect(TrRules.arrival('23:59', 1), ('00:00', true));
      expect(TrRules.arrival('7:05', 0), ('07:05', false));
      expect(TrRules.arrival('08:00', 24 * 60), ('08:00', true));
      for (final String bad in ['', '7h', '24:00', '12:60', 'noon']) {
        expect(TrRules.arrival(bad, 60), ('', false), reason: bad);
      }
    });

    test('the arrival day: 0 the same day, 1 the next, 2 and more after a long trip (23 Dec 2026)', () {
      expect(TrRules.arrivalDays('07:00', 270), 0);
      expect(TrRules.arrivalDays('21:45', 150), 1);
      expect(TrRules.arrivalDays('08:00', 24 * 60), 1);
      expect(TrRules.arrivalDays('22:30', 27 * 60 + 30), 2);
      expect(TrRules.arrivalDays('00:00', 48 * 60), 2);
      expect(TrRules.arrivalDays('23:00', 49 * 60), 3);
      expect(TrRules.arrivalDays('bad', 49 * 60), 0);
      expect(TrRules.arrivalDays('07:00', -60), 0);
      expect(TrRules.arrival('22:30', 27 * 60 + 30), ('02:00', true));
    });

    test('the duration: "5 h 30", "5 h", "45 min"', () {
      expect([TrRules.durationLabel(330), TrRules.durationLabel(300), TrRules.durationLabel(45), TrRules.durationLabel(305), TrRules.durationLabel(0)], ['5 h 30', '5 h', '45 min', '5 h 05', '']);
    });
  });

  group('the search (spec 3.1; T-D5)', () {
    TrRoute route(String id, String from, String to, {String region = 'yde', Object? active}) =>
        TrRoute.fromJson({'regionId': region, 'from': {'city': from}, 'to': {'city': to}, 'active': ?active}, id: id);

    test('cities: active routes of the region, each once whatever its case and accents, sorted', () {
      final List<TrRoute> routes = [
        route('1', 'Yaoundé', 'Douala'),
        route('2', 'yaounde ', 'Bafoussam'),
        route('3', 'Douala', 'Édéa'),
        route('4', 'Kribi', 'Ebolowa', active: false),
        route('5', 'Garoua', 'Maroua', region: 'nord'),
        route('6', 'Bamenda', 'edea'),
      ];
      final c = TrRules.cities(routes, 'yde');
      expect(c.from, ['Bamenda', 'Douala', 'Yaoundé']);
      expect(c.to, ['Bafoussam', 'Douala', 'Édéa']);
      expect(TrRules.cities(routes, null).from, ['Bamenda', 'Douala', 'Garoua', 'Yaoundé'], reason: 'no region known: every region');
      expect(TrRules.cities(routes, '').to, contains('Maroua'));
    });

    test('a city key: trimmed, lower case, accents folded (composed or not), a hyphen as a space', () {
      expect(TrRules.cityKey('  Yaoundé '), 'yaounde');
      expect(TrRules.cityKey('Yaounde\u0301'), 'yaounde');
      expect(TrRules.cityKey('Saint-Louis'), 'saint louis');
      expect(TrRules.cityKey('NGAOUNDÉRÉ'), 'ngaoundere');
      expect(TrRules.sameCity('Édéa', 'edea'), isTrue);
      expect(TrRules.sameCity('Douala', 'Doula'), isFalse);
    });

    test('shortcuts: each pair once, sorted, at most 6, never a city to itself', () {
      final List<TrRoute> routes = [
        route('1', 'Yaounde', 'Douala'),
        route('2', 'Yaoundé', 'douala'),
        route('3', 'Douala', 'Yaounde'),
        route('4', 'Douala', 'Douala'),
        for (int i = 0; i < 6; i++) route('x$i', 'Bafia', 'Town $i'),
      ];
      final s = TrRules.shortcuts(routes, 'yde');
      expect(s, hasLength(6));
      expect(s.first, (from: 'Bafia', to: 'Town 0'));
      expect(TrRules.shortcuts(routes.take(4), null), [(from: 'Douala', to: 'Yaounde'), (from: 'Yaounde', to: 'Douala')]);
    });

    test('results: the region, the cities (any case or accent), on sale; by departAt then id', () {
      final List<TrDeparture> day = [
        d('b', dep(at: now.add(const Duration(hours: 5)))),
        d('a', dep(at: now.add(const Duration(hours: 5)))),
        d('c', dep(at: now.add(const Duration(hours: 1)), from: 'YAOUNDÉ')),
        d('d', dep(region: 'dla')),
        d('e', dep(to: 'Kribi')),
        d('f', dep(status: 'cancelled')),
        d('g', dep(at: now.subtract(const Duration(minutes: 1)))),
        d('h', dep(onSale: false)),
      ];
      expect(TrRules.results(day, regionId: 'yde', from: 'yaounde', to: 'douala', now: now).map((x) => x.id), ['c', 'a', 'b']);
      expect(TrRules.results(day, from: 'Yaounde', to: 'Douala', now: now).map((x) => x.id), ['c', 'd', 'a', 'b'], reason: 'no region known');
      expect(TrRules.results(day, regionId: 'yde', now: now).map((x) => x.id), ['c', 'e', 'a', 'b'], reason: 'no city chosen');
    });

    test('days: "2026-12-23" both ways; the picker from today to 60 days later', () {
      expect(TrRules.dayKey(DateTime(2026, 1, 5, 23)), '2026-01-05');
      expect(TrRules.dayOf('2026-12-23'), DateTime(2026, 12, 23));
      expect([TrRules.dayOf('2026-02-30'), TrRules.dayOf('23/12/2026'), TrRules.dayOf('')], [null, null, null]);
      final days = TrRules.searchDays(DateTime(2026, 12, 22, 18, 30));
      expect([days.first, days.last], [DateTime(2026, 12, 22), DateTime(2027, 2, 20)]);
    });
  });

  group('the state a ticket shows (spec 2.5; T-D7)', () {
    TrBooking t(String status, {DateTime? departAt, DateTime? validUntil, String code = 'TRV-AAAAAA'}) => TrBooking.fromJson({
          'status': status,
          'customerId': 'alice',
          if (departAt != null) 'departAt': Timestamp.fromDate(departAt),
          if (validUntil != null) 'validUntil': Timestamp.fromDate(validUntil),
        }, id: code);
    final DateTime later = now.add(const Duration(days: 1));
    final DateTime earlier = now.subtract(const Duration(days: 1));
    final DateTime valid = now.add(const Duration(days: 30));

    test('booked, missed, used, cancelled, expired, refunded, other', () {
      expect(TrRules.displayState(t('booked', departAt: later, validUntil: valid), now), TrState.booked);
      expect(TrRules.displayState(t('booked', departAt: earlier, validUntil: valid), now), TrState.missed);
      expect(TrRules.displayState(t('booked', departAt: earlier, validUntil: earlier), now), TrState.expired);
      expect(TrRules.displayState(t('boarded', departAt: earlier, validUntil: earlier), now), TrState.used);
      expect(TrRules.displayState(t('open', departAt: later, validUntil: valid), now), TrState.cancelled);
      expect(TrRules.displayState(t('open', departAt: later, validUntil: earlier), now), TrState.expired);
      expect(TrRules.displayState(t('refunded', departAt: later, validUntil: earlier), now), TrState.refunded);
      expect(TrRules.displayState(t('frozen', departAt: later), now), TrState.other);
      expect(TrRules.displayState(t('BOOKED', departAt: later), now), TrState.booked, reason: 'statuses are read in lower case');
    });

    test('the boundaries: leaving at now is past; valid until now is ended', () {
      expect(TrRules.displayState(t('booked', departAt: now, validUntil: valid), now), TrState.missed);
      expect(TrRules.displayState(t('booked', departAt: now.add(const Duration(seconds: 1)), validUntil: valid), now), TrState.booked);
      expect(TrRules.displayState(t('booked', departAt: earlier, validUntil: now), now), TrState.expired);
      expect(TrRules.displayState(t('booked', departAt: earlier, validUntil: now.add(const Duration(seconds: 1))), now), TrState.missed);
      expect(TrRules.displayState(t('open', validUntil: now), now), TrState.expired);
      expect(TrRules.displayState(t('open'), now), TrState.cancelled, reason: 'no validUntil: still valid');
    });

    test('keys and tones', () {
      expect([for (final TrState s in TrState.values) TrRules.stateKey(s)],
          ['tr_state_booked', 'tr_state_missed', 'tr_state_used', 'tr_state_cancelled', 'tr_state_expired', 'tr_state_refunded', 'tr_state_other']);
      expect(TrRules.stateNoteKey(TrState.booked), isNull);
      expect(TrRules.stateNoteKey(TrState.refunded), contains('refunded to your Spideli wallet'));
      expect(TrRules.stateNoteKey(TrState.expired), "This ticket's validity has ended.");
    });

    test('the QR code: booked, missed and cancelled keep it; used, refunded and expired do not (as the event tickets)', () {
      expect({for (final TrState s in TrState.values) s: TrRules.showsQr(s)}, {
        TrState.booked: true,
        TrState.missed: true,
        TrState.used: false,
        TrState.cancelled: true,
        TrState.expired: false,
        TrState.refunded: false,
        TrState.other: true,
      });
    });

    test('Change and Cancel: booked, departure to come, valid; Rebook: cancelled or missed, valid', () {
      final Map<String, TrBooking> cases = {
        'booked': t('booked', departAt: later, validUntil: valid),
        'booked, validity ended': t('booked', departAt: later, validUntil: earlier),
        'missed': t('booked', departAt: earlier, validUntil: valid),
        'expired': t('booked', departAt: earlier, validUntil: earlier),
        'cancelled': t('open', departAt: later, validUntil: valid),
        'cancelled, expired': t('open', validUntil: earlier),
        'used': t('boarded', departAt: earlier, validUntil: valid),
        'refunded': t('refunded', departAt: later, validUntil: valid),
      };
      final Map<String, List<bool>> can = {for (final e in cases.entries) e.key: [TrRules.canChange(e.value, now), TrRules.canRebook(e.value, now), TrRules.canCancel(e.value, now)]};
      expect(can, {
        'booked': [true, false, true],
        'booked, validity ended': [false, false, false],
        'missed': [false, true, false],
        'expired': [false, false, false],
        'cancelled': [false, true, false],
        'cancelled, expired': [false, false, false],
        'used': [false, false, false],
        'refunded': [false, false, false],
      });
    });

    test('My bus tickets: the latest departure first, undated last, then the code', () {
      final List<TrBooking> list = TrRules.sortTickets([
        t('booked', departAt: earlier, code: 'TRV-B'),
        t('booked', code: 'TRV-Z'),
        t('booked', departAt: later, code: 'TRV-C'),
        t('booked', departAt: earlier, code: 'TRV-A'),
      ]);
      expect(list.map((b) => b.code), ['TRV-C', 'TRV-A', 'TRV-B', 'TRV-Z']);
    });

    test('a new ticket: the first not in before', () {
      final List<TrBooking> mine = [t('booked', code: 'TRV-NEW'), t('booked', code: 'TRV-OLD')];
      expect(TrRules.newTicketOf(mine, {'TRV-OLD'}), {'code': 'TRV-NEW', 'status': 'booked'});
      expect(TrRules.newTicketOf(mine, {'TRV-OLD', 'TRV-NEW'}), isNull);
    });
  });

  group('a ticket\'s changes (spec 2.5, 3.4)', () {
    final TrBooking b = TrBooking.fromJson({
      'status': 'booked',
      'departureId': 'r1_20261223_0700',
      'history': [
        {'kind': 'cancel', 'at': Timestamp.fromDate(DateTime(2026, 12, 20))},
        {'kind': 'rebook', 'at': Timestamp.fromDate(DateTime(2026, 12, 21)), 'toLabel': 'Wed 23 Dec 07:00', 'fee': 500, 'diff': 1000},
        {'kind': 'reschedule', 'at': Timestamp.fromDate(DateTime(2026, 12, 21, 12)), 'fee': 0, 'diff': 0},
        {'kind': 'other'},
      ],
    }, id: 'TRV-AAAAAA');

    test('labels, the amount paid (fee + difference when above 0), latest first', () {
      expect([for (final h in b.history) TrRules.historyKey(h.kind)], ['tr_history_cancel', 'tr_history_rebook', 'tr_history_reschedule', 'tr_history_other']);
      expect([for (final h in b.history) h.paid], [null, 1500, null, null]);
      expect(TrRules.historyLatestFirst(b).map((h) => h.kind), ['reschedule', 'rebook', 'cancel', 'other']);
    });

    test('a change is done when the departure changed, open went booked, or the history grew', () {
      final Map<String, dynamic> before = TrRules.changeData(b)!;
      expect(before, {'status': 'booked', 'departureId': 'r1_20261223_0700', 'history': 4});
      expect(TrRules.changed(before, before), isFalse);
      expect(TrRules.changed(before, null), isFalse);
      expect(TrRules.changed(before, {...before, 'departureId': 'r1_20261223_1530'}), isTrue);
      expect(TrRules.changed(before, {...before, 'history': 5}), isTrue);
      expect(TrRules.changed({...before, 'status': 'open'}, before), isTrue);
      expect(TrRules.changed(before, {...before, 'status': 'open'}), isFalse, reason: 'cancelled is not changed');
    });
  });

  group('the website\'s pages (spec 3.5; T-D1)', () {
    test('ids encoded, no trailing slash, a base of its own', () {
      expect(TrWebsite.departurePage('r1_20261223_0700').toString(), 'https://spideli.com/travel/departure/r1_20261223_0700');
      expect(TrWebsite.myTickets().toString(), 'https://spideli.com/travel/my-tickets');
      expect(TrWebsite.ticketPage('TRV-ABC234').toString(), 'https://spideli.com/travel/my-tickets/TRV-ABC234');
      expect(TrWebsite.changePage(' TRV-ABC234 ').toString(), 'https://spideli.com/travel/my-tickets/TRV-ABC234/change');
      expect(TrWebsite.ticketPage('a b/c?').toString(), 'https://spideli.com/travel/my-tickets/a%20b%2Fc%3F');
      expect(TrWebsite.departurePage('x', base: 'http://10.0.2.2:18091///').toString(), 'http://10.0.2.2:18091/travel/departure/x');
      expect(TrWebsite.myTickets(base: ' ').toString(), 'https://spideli.com/travel/my-tickets');
    });
  });

  group('lenient data (the models never throw)', () {
    test('a departure, a route and a ticket of every wrong type read as empty', () {
      final Map<String, dynamic> junk = {
        'from': 7,
        'to': ['x'],
        'durationMin': 'long',
        'departAt': 1e300,
        'classes': 'std',
        'booked': ['std'],
        'nextNumber': -3,
        'status': {'a': 1},
        'companyLogo': 'http://x.test/logo.png',
        'companyOnSale': 'maybe',
        'passengers': 'Alice',
        'history': {'kind': 'cancel'},
        'validUntil': 'soon',
        'paidTotal': 'NaN',
        'active': 'false',
      };
      final TrDeparture x = TrDeparture.fromJson(junk, id: 'x');
      expect([x.from.city, x.to.city, x.durationMin, x.departAt, x.classes, x.booked, x.nextNumber, x.status, x.companyLogo, x.companyOnSale],
          ['7', '', 0, null, isEmpty, isEmpty, 0, '', '', null]);
      final TrBooking b = TrBooking.fromJson(junk, id: 'TRV-X');
      expect([b.passengers, b.history, b.validUntil, b.paidTotal, b.code], [isEmpty, isEmpty, null, null, 'TRV-X']);
      expect(TrRoute.fromJson(junk, id: 'r').active, isFalse);
      expect(TrRoute.fromJson(const {}, id: 'r').active, isTrue);
      final TrDeparture y = TrDeparture.fromJson({
        'classes': [
          {'key': 'std', 'seats': '40', 'price': '6000'},
          {'name': 'no key'},
          'vip',
        ],
        'booked': {'std': '3', 'vip': null},
        'companyLogo': 'https://x.test/logo.png',
      }, id: 'y');
      expect([y.classes.single.name, y.classes.single.price, y.seatsLeft('std'), y.companyLogo], ['std', 6000, 37, 'https://x.test/logo.png']);
    });

    test('a passenger reads `class` (the server\'s name) or classKey; seat numbers sorted', () {
      final TrBooking b = TrBooking.fromJson({
        'passengers': [
          {'number': 2, 'name': 'Ben', 'class': 'std', 'className': 'Standard'},
          {'number': '1', 'name': 'Alice', 'classKey': 'std'},
          {'name': 'No seat'},
        ],
      }, id: 'TRV-B');
      expect(b.passengers.map((p) => p.classKey), ['std', 'std', '']);
      expect(b.seatNumbers, [1, 2]);
    });
  });
}
