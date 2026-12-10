import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/models/carpool_model.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/utils/carpool_rules.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// Spideli Carpool for people (APP-SPEC-CARPOOL-PEOPLE-2-BOOKING-AND-MONEY):
/// the seat price, the booking page, the search, who may do what, the fields
/// each action writes, the free cancellation and the wallet lines.
void main() {
  // FieldValue.serverTimestamp() binds the field-value factory the first time
  // it is used: make the fake Firestore first.
  setUpAll(FakeFirebaseFirestore.new);

  final DateTime now = DateTime(2026, 12, 10, 9, 0);
  const CpPoint yaounde = CpPoint(name: 'Yaoundé', latitude: 3.8480, longitude: 11.5021);
  const CpPoint obala = CpPoint(name: 'Obala', latitude: 4.1667, longitude: 11.5333);
  const CpPoint edea = CpPoint(name: 'Edéa', latitude: 3.8000, longitude: 10.1333);
  const CpPoint douala = CpPoint(name: 'Douala', latitude: 4.0511, longitude: 9.7679);

  CpRide ride({
    String id = 'cpr_1',
    String driver = 'driver_1',
    String section = 'sec_cp',
    String region = 'cm',
    String status = CpRideStatus.published,
    List<CpPoint> stops = const [edea],
    List<num> legs = const [3000, 1500],
    num price = 4500,
    DateTime? at,
    int seats = 3,
    int booked = 0,
  }) =>
      CpRide(
        id: id,
        driverId: driver,
        sectionId: section,
        regionId: region,
        currency: 'XAF',
        from: yaounde,
        stopOvers: stops,
        to: douala,
        legPrices: legs,
        pricePerSeat: price,
        departureAt: at ?? now.add(const Duration(days: 2)),
        seats: seats,
        bookedSeats: booked,
        car: const CpCar(brand: 'Toyota', model: 'Corolla', color: 'Grey', plate: 'LT 123 AB'),
        status: status,
      );

  CpBooking booking({String status = CpBookingStatus.requested, String passenger = 'alice', String driver = 'driver_1', DateTime? at}) => CpBooking(
        id: 'cpb_1',
        rideId: 'cpr_1',
        passengerId: passenger,
        driverId: driver,
        sectionId: 'sec_cp',
        regionId: 'cm',
        currency: 'XAF',
        seats: 2,
        status: status,
        paymentStatus: CpPayment.paid,
        departureAt: at ?? now.add(const Duration(days: 2)),
      );

  group('the data', () {
    test('a ride reads its points in order, its legs and its seats left', () {
      final r = CpRide.fromJson({
        'driverId': 'd',
        'currency': 'xaf',
        'from': {'name': ' Yaoundé ', 'latitude': 3.848, 'longitude': 11.5021},
        'stopOvers': [
          {'name': 'Edéa', 'latitude': '3.8', 'longitude': 10.1333},
        ],
        'to': {'name': 'Douala', 'latitude': 4.0511, 'longitude': 9.7679},
        'legs': [
          {'price': 3000},
          {'price': '1500'},
        ],
        'pricePerSeat': 4500,
        'departureAt': Timestamp.fromDate(now),
        'seats': 4,
        'bookedSeats': 3,
        'status': 'Published',
      }, id: 'cpr_9');
      expect(r.id, 'cpr_9');
      expect(r.currency, 'XAF');
      expect(r.points.map((p) => p.name), ['Yaoundé', 'Edéa', 'Douala']);
      expect(r.stopOvers.single.latitude, 3.8);
      expect(r.legPrices, [3000, 1500]);
      expect(r.seatsLeft, 1);
      expect(r.isPublished, isTrue);
      expect(r.departureAt, now);
      expect(CpRide.fromJson(const {'seats': 2, 'bookedSeats': 5}, id: 'x').seatsLeft, 0);
    });

    test('free cancellation hours: the section\'s, whole, 0 to 720, 24 when missing', () {
      expect(CpSettings.fromSection(null).freeCancelHours, 24);
      expect(CpSettings.fromSection({'carpoolSettings': {}}).freeCancelHours, 24);
      expect(CpSettings.fromSection({'carpoolSettings': {'freeCancelHours': 48}}).freeCancelHours, 48);
      expect(CpSettings.fromSection({'carpoolSettings': {'freeCancelHours': 0}}).freeCancelHours, 0);
      expect(CpSettings.fromSection({'carpoolSettings': {'freeCancelHours': '12'}}).freeCancelHours, 12);
      expect(CpSettings.fromSection({'carpoolSettings': {'freeCancelHours': 9999}}).freeCancelHours, 720);
      expect(CpSettings.fromSection({'carpoolSettings': {'freeCancelHours': 'soon'}}).freeCancelHours, 24);
    });

    test('the car\'s label never shows its plate', () {
      expect(const CpCar(brand: 'Toyota', model: 'Corolla', color: 'Grey', plate: 'LT 123 AB').label, 'Toyota Corolla · Grey');
      expect(const CpCar(model: 'Corolla').label, 'Corolla');
      expect(const CpCar(plate: 'LT').label, '');
    });
  });

  group('the price and the booking page (spec 2.3, 3.1)', () {
    test('a seat: the sum of the legs travelled, else the whole ride', () {
      final r = ride();
      expect(CpRules.seatPrice(r, 0, 2), 4500);
      expect(CpRules.seatPrice(r, 0, 1), 3000);
      expect(CpRules.seatPrice(r, 1, 2), 1500);
      expect(CpRules.seatPrice(r, 1, 1), 0, reason: 'not forward');
      expect(CpRules.seatPrice(r, 2, 1), 0);
      expect(CpRules.seatPrice(r, 0, 3), 0, reason: 'no such point');
      final noLegs = ride(legs: const [], price: 5000);
      expect(CpRules.seatPrice(noLegs, 0, 1), 5000);
      expect(CpRules.seatPrice(noLegs, 1, 2), 5000);
    });

    test('the website\'s ride page with the pick-up, the drop-off and the seats', () {
      expect(CpRules.bookingPage('cpr_1', pickupIndex: 0, dropoffIndex: 2, seats: 2).toString(), 'https://spideli.com/carpool/ride/cpr_1?from=0&to=2&seats=2');
      expect(CpRules.bookingPage('cpr_1', pickupIndex: 1, dropoffIndex: 2, seats: 1, base: 'http://127.0.0.1:18091/').toString(), 'http://127.0.0.1:18091/carpool/ride/cpr_1?from=1&to=2&seats=1');
    });
  });

  group('the search (spec 1)', () {
    List<String> regions = const ['cm'];
    CpMatch? match(CpRide r, CpSearch s, {String uid = 'alice'}) => CpRules.match(r, s, sectionId: 'sec_cp', customerRegions: regions, now: now, uid: uid);

    test('the nearest points: Yaoundé to Edéa is a part of the ride', () {
      final m = match(ride(), const CpSearch(from: CpPoint(name: 'Yaoundé centre', latitude: 3.87, longitude: 11.52), to: CpPoint(name: 'Edéa', latitude: 3.81, longitude: 10.14)))!;
      expect([m.pickupIndex, m.dropoffIndex], [0, 1]);
      expect(m.seatPrice, 3000);
      final whole = match(ride(), const CpSearch())!;
      expect([whole.pickupIndex, whole.dropoffIndex], [0, 2]);
      final fromEdea = match(ride(), const CpSearch(from: edea))!;
      expect([fromEdea.pickupIndex, fromEdea.dropoffIndex], [1, 2]);
    });

    test('never the other way, nor a place far from every point', () {
      expect(match(ride(), const CpSearch(from: douala, to: yaounde)), isNull);
      expect(match(ride(), const CpSearch(from: obala)), isNull, reason: 'Obala is 35 km from Yaoundé');
      expect(match(ride(stops: const [obala], legs: const [1000, 4000]), const CpSearch(from: obala))!.pickupIndex, 1);
    });

    test('published, in the section and the regions, not departed, not full, not one\'s own, on the day', () {
      expect(match(ride(status: CpRideStatus.ongoing), const CpSearch()), isNull);
      expect(match(ride(section: 'sec_food'), const CpSearch()), isNull);
      expect(match(ride(region: 'ga'), const CpSearch()), isNull);
      regions = const [];
      expect(match(ride(region: 'ga'), const CpSearch()), isNotNull, reason: 'no region known: every region');
      regions = const ['cm'];
      expect(match(ride(at: now), const CpSearch()), isNull);
      expect(match(ride(booked: 3), const CpSearch()), isNull);
      expect(match(ride(booked: 1), const CpSearch(seats: 2)), isNotNull);
      expect(match(ride(booked: 2), const CpSearch(seats: 2)), isNull);
      expect(match(ride(), const CpSearch(), uid: 'driver_1'), isNull);
      expect(match(ride(), CpSearch(day: DateTime(2026, 12, 12))), isNotNull);
      expect(match(ride(), CpSearch(day: DateTime(2026, 12, 13))), isNull);
    });

    test('soonest first, then the cheaper seat', () {
      final a = CpMatch(ride(id: 'a', at: now.add(const Duration(days: 3))), 0, 2);
      final b = CpMatch(ride(id: 'b'), 0, 2);
      final c = CpMatch(ride(id: 'c'), 0, 1);
      expect(([a, b, c]..sort(CpRules.bySoonest)).map((m) => m.ride.id), ['c', 'b', 'a']);
    });
  });

  group('the driver (spec 3.2)', () {
    test('accept a request before departure, its ride neither cancelled nor finished; refuse a request', () {
      expect(CpRules.canAccept(booking(), ride: ride(), uid: 'driver_1', now: now), isTrue);
      expect(CpRules.canAccept(booking(), ride: ride(), uid: 'alice', now: now), isFalse);
      expect(CpRules.canAccept(booking(status: CpBookingStatus.accepted), ride: ride(), uid: 'driver_1', now: now), isFalse);
      expect(CpRules.canAccept(booking(at: now), ride: ride(at: now), uid: 'driver_1', now: now), isFalse, reason: 'departed');
      expect(CpRules.canAccept(booking(), ride: ride(status: CpRideStatus.cancelled), uid: 'driver_1', now: now), isFalse);
      expect(CpRules.canAccept(booking(), ride: ride(status: CpRideStatus.ongoing), uid: 'driver_1', now: now), isTrue);
      expect(CpRules.canRefuse(booking(), uid: 'driver_1'), isTrue);
      expect(CpRules.canRefuse(booking(status: CpBookingStatus.accepted), uid: 'driver_1'), isFalse);
      expect(CpRules.canRefuse(booking(), uid: ''), isFalse);
    });

    test('start from 2 hours before departure, finish once started, cancel until finished', () {
      final soon = ride(at: now.add(const Duration(hours: 2)));
      expect(CpRules.canStart(soon, uid: 'driver_1', now: now), isTrue);
      expect(CpRules.canStart(ride(at: now.add(const Duration(hours: 3))), uid: 'driver_1', now: now), isFalse);
      expect(CpRules.canStart(soon, uid: 'alice', now: now), isFalse);
      expect(CpRules.canFinish(ride(status: CpRideStatus.ongoing), uid: 'driver_1'), isTrue);
      expect(CpRules.canFinish(ride(), uid: 'driver_1'), isFalse);
      expect(CpRules.canCancelRide(ride(), uid: 'driver_1'), isTrue);
      expect(CpRules.canCancelRide(ride(status: CpRideStatus.ongoing), uid: 'driver_1'), isTrue);
      expect(CpRules.canCancelRide(ride(status: CpRideStatus.completed), uid: 'driver_1'), isFalse);
    });

    test('statuses only: the answer, a step and a cancel write their fields and updatedAt', () {
      expect(CpRules.answerWrite(accept: true).keys, unorderedEquals(['status', 'updatedAt']));
      expect(CpRules.answerWrite(accept: true)['status'], 'accepted');
      expect(CpRules.answerWrite(accept: false)['status'], 'refused');
      expect(CpRules.rideStatusWrite(CpRideStatus.ongoing).keys, unorderedEquals(['status', 'updatedAt']));
      final cancel = CpRules.rideCancelWrite('  Breakdown ');
      expect(cancel.keys, unorderedEquals(['status', 'cancelledBy', 'cancelReason', 'cancelledAt', 'updatedAt']));
      expect([cancel['status'], cancel['cancelledBy'], cancel['cancelReason']], ['cancelled', 'driver', 'Breakdown']);
      expect(cancel['cancelledAt'], isA<FieldValue>());
    });
  });

  group('the passenger (spec 3.3, 3.4)', () {
    test('cancel an open booking of a published ride that has not left', () {
      expect(CpRules.canCancelBooking(booking(), ride: ride(), uid: 'alice', now: now), isTrue);
      expect(CpRules.canCancelBooking(booking(status: CpBookingStatus.accepted), ride: ride(), uid: 'alice', now: now), isTrue);
      expect(CpRules.canCancelBooking(booking(status: CpBookingStatus.refused), ride: ride(), uid: 'alice', now: now), isFalse);
      expect(CpRules.canCancelBooking(booking(), ride: ride(status: CpRideStatus.ongoing), uid: 'alice', now: now), isFalse);
      expect(CpRules.canCancelBooking(booking(), ride: ride(at: now), uid: 'alice', now: now), isFalse);
      expect(CpRules.canCancelBooking(booking(), ride: null, uid: 'alice', now: now), isFalse);
      expect(CpRules.canCancelBooking(booking(), ride: ride(), uid: 'bob', now: now), isFalse);
    });

    test('refunded when cancelled at least the free hours before departure', () {
      final DateTime departure = DateTime(2026, 12, 11, 9, 0);
      expect(CpRules.freeCancel(departureAt: departure, freeCancelHours: 24, now: now), isTrue, reason: 'exactly 24 h before');
      expect(CpRules.freeCancel(departureAt: departure, freeCancelHours: 24, now: now.add(const Duration(minutes: 1))), isFalse);
      expect(CpRules.freeCancel(departureAt: departure, freeCancelHours: 0, now: departure), isTrue);
      expect(CpRules.freeCancelUntil(departure, 48), DateTime(2026, 12, 9, 9, 0));
    });

    test('the cancel writes the passenger\'s fields and the server\'s time', () {
      final w = CpRules.passengerCancelWrite();
      expect(w.keys, unorderedEquals(['status', 'cancelledBy', 'cancelReason', 'cancelledAt', 'updatedAt']));
      expect([w['status'], w['cancelledBy'], w['cancelReason']], ['cancelled', 'passenger', 'passenger']);
      expect(w['cancelledAt'], isA<FieldValue>());
    });

    test('the plate once accepted', () {
      expect(CpRules.showsPlate(booking()), isFalse);
      expect(CpRules.showsPlate(booking(status: CpBookingStatus.accepted)), isTrue);
      expect(CpRules.showsPlate(booking(status: CpBookingStatus.completed)), isTrue);
      expect(CpRules.showsPlate(booking(status: CpBookingStatus.refused)), isFalse);
    });

    test('trips: the coming open ones first, soonest first; then the others latest first', () {
      CpBooking b(String id, String status, int days) => CpBooking(id: id, status: status, departureAt: now.add(Duration(days: days)));
      final list = [b('past', CpBookingStatus.completed, -5), b('later', CpBookingStatus.accepted, 9), b('older', CpBookingStatus.refused, -9), b('next', CpBookingStatus.requested, 1)];
      list.sort((x, y) => CpRules.tripOrder(x, y, now));
      expect(list.map((x) => x.id), ['next', 'later', 'past', 'older']);
    });
  });

  group('a new ride', () {
    CpRideDraft draft({List<num?> prices = const [3000, 1500], DateTime? at, int seats = 3, CpCar car = const CpCar(brand: 'Toyota', model: 'Corolla', plate: 'LT 123 AB'), List<CpPoint> stops = const [edea]}) =>
        CpRideDraft(from: yaounde, stopOvers: stops, to: douala, legPrices: prices, departureAt: at ?? now.add(const Duration(days: 1)), seats: seats, car: car);

    test('complete: places, a departure ahead, 1 to 8 seats, a price per leg in the currency, the car', () {
      expect(CpRules.rideProblem(draft(), now: now, currency: 'XAF'), isNull);
      expect(CpRules.rideProblem(const CpRideDraft(to: douala), now: now, currency: 'XAF'), "Choose where the ride starts.");
      expect(CpRules.rideProblem(draft(stops: const [CpPoint()]), now: now, currency: 'XAF'), "Choose each stop-over's place, or remove it.");
      expect(CpRules.rideProblem(draft(stops: const [yaounde]), now: now, currency: 'XAF'), "Two places that follow each other are the same.");
      expect(CpRules.rideProblem(draft(at: now.add(const Duration(minutes: 10))), now: now, currency: 'XAF'), "The departure must be at least 30 minutes from now.");
      expect(CpRules.rideProblem(draft(at: now.add(const Duration(days: 200))), now: now, currency: 'XAF'), "The departure must be within 6 months.");
      expect(CpRules.rideProblem(draft(seats: 9), now: now, currency: 'XAF'), "Offer between 1 and 8 seats.");
      expect(CpRules.rideProblem(draft(prices: const [3000]), now: now, currency: 'XAF'), "Enter the price of a seat.");
      expect(CpRules.rideProblem(draft(prices: const [3000, null]), now: now, currency: 'XAF'), "Enter the price of a seat.");
      expect(CpRules.rideProblem(draft(prices: const [3000, 1500.5]), now: now, currency: 'XAF'), "Prices in this currency are whole numbers.");
      expect(CpRules.rideProblem(draft(prices: const [30, 15.5]), now: now, currency: 'EUR'), isNull);
      expect(CpRules.rideProblem(draft(prices: const [30, 15.555]), now: now, currency: 'EUR'), "A price has at most 2 decimals.");
      expect(CpRules.rideProblem(draft(car: const CpCar(model: 'Corolla', plate: 'LT')), now: now, currency: 'XAF'), "Enter your car's make and model.");
      expect(CpRules.rideProblem(draft(car: const CpCar(brand: 'Toyota', model: 'Corolla')), now: now, currency: 'XAF'), "Enter your car's plate number.");
    });

    test('written published, priced by legs, without bookedSeats nor any money field', () {
      final data = CpRules.newRide(id: 'cpr_1', d: draft(), driverId: 'driver_1', sectionId: 'sec_cp', regionId: 'cm', currency: 'xaf');
      expect(
        data.keys,
        unorderedEquals(['id', 'driverId', 'sectionId', 'regionId', 'currency', 'from', 'stopOvers', 'to', 'legs', 'pricePerSeat', 'departureAt', 'seats', 'car', 'notes', 'status', 'createdAt', 'updatedAt']),
      );
      expect(data['status'], 'published');
      expect(data['currency'], 'XAF');
      expect(data['legs'], [
        {'price': 3000},
        {'price': 1500},
      ]);
      expect(data['pricePerSeat'], 4500);
      expect(data['stopOvers'], [
        {'name': 'Edéa', 'latitude': 3.8, 'longitude': 10.1333},
      ]);
      expect(data['departureAt'], isA<Timestamp>());
      expect(data['car'], {'brand': 'Toyota', 'model': 'Corolla', 'color': '', 'plate': 'LT 123 AB'});
      expect(RegExp(r'^cpr_\d+_[a-z0-9]{10}$').hasMatch(CpRules.newRideId(now)), isTrue);
    });

    test('approved by the admin', () {
      expect(CpRules.approvedDriver({'carpoolDocumentVerify': true}), isTrue);
      expect(CpRules.approvedDriver({'carpoolDocumentVerify': false}), isFalse);
      expect(CpRules.approvedDriver({'isDocumentVerify': true}), isFalse, reason: 'the green badge is another thing');
      expect(CpRules.approvedDriver(null), isFalse);
    });
  });

  group('the wallet lines (spec 2.5)', () {
    WalletTransactionModel line({String id = '', String order = '', bool topup = false, String note = '', String type = 'carpool-service'}) =>
        WalletTransactionModel(id: id, orderId: order, isTopup: topup, note: note, serviceType: type);

    test('a seat, its refund, the driver\'s earning and a payment given back', () {
      expect(CpWalletLine.titleKey(line(id: 'cpb_1_c', order: 'cpb_1', note: 'Carpool seat')), 'Carpool seat');
      expect(CpWalletLine.titleKey(line(id: 'refund_carpool_cpb_1', order: 'cpb_1', topup: true, note: 'Carpool seat refunded')), 'Carpool seat refunded');
      expect(CpWalletLine.titleKey(line(id: 'earning_carpool_cpb_1', order: 'cpb_1', topup: true, note: 'Carpool ride earning')), 'Carpool ride earning');
      expect(CpWalletLine.titleKey(line(id: 'cpc_1_r', order: 'cpc_1', topup: true, note: 'Carpool payment returned: seats no longer available')), 'Carpool payment returned: seats no longer available');
      expect(CpWalletLine.titleKey(line(id: 'abc', order: 'ord_1', note: 'Order', type: 'cab-service')), isNull);
      expect(CpWalletLine.isEarning(line(id: 'earning_carpool_cpb_1', order: 'cpb_1', topup: true)), isTrue);
      expect(CpWalletLine.bookingId(line(order: 'cpb_1')), 'cpb_1');
      expect(CpWalletLine.bookingId(line(order: 'cpc_1')), '', reason: 'a checkout is never read');
    });
  });
}
