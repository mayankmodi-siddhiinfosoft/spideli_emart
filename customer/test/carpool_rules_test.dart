import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/models/carpool_model.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/utils/carpool_rules.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// Spideli Carpool for people (APP-SPEC-CARPOOL-PEOPLE.md, phase 1, and
/// APP-SPEC-CARPOOL-PEOPLE-2-BOOKING-AND-MONEY, phase 2): the data, the seat
/// price, the booking page, the search (radius, women only), who may do
/// what, the fields each action writes, the free cancellation, a new ride
/// (suggested price and range, hours between rides, the car's seats), the
/// cars, the reviews, the profile, the documents and the wallet lines.
/// Phase 3 (APP-SPEC-CARPOOL-PARCELS-3): the delivery code and the parcel's
/// wallet lines. Phase 5 (APP-SPEC-CARPOOL-PARCELS-QUISHIBA-5): the item
/// types a ride carries, their search, price and page, and the shipping
/// requests and offers.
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
    bool womenOnly = false,
  }) {
    final List<CpPoint> points = [yaounde, ...stops, douala];
    return CpRide(
      id: id,
      driverId: driver,
      sectionId: section,
      regionId: region,
      currency: 'XAF',
      from: yaounde,
      stopOvers: stops,
      to: douala,
      legs: [for (int k = 0; k < legs.length; k++) CpLeg(from: points[k], to: points[min(k + 1, points.length - 1)], price: legs[k])],
      pricePerSeat: price,
      departureAt: at ?? now.add(const Duration(days: 2)),
      totalSeats: seats,
      bookedSeats: booked,
      womenOnly: womenOnly,
      vehicle: const CpRideVehicle(makeName: 'Toyota', modelName: 'Corolla', color: 'Grey', plateNumber: 'LT 123 AB', seats: 5),
      status: status,
    );
  }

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
    test('a ride reads its points in order, its legs, its seats left, its options and its car', () {
      final r = CpRide.fromJson({
        'driverId': 'd',
        'currency': 'xaf',
        'from': {'name': ' Yaoundé ', 'address': 'Mvan, Yaoundé', 'latitude': 3.848, 'longitude': 11.5021},
        'stopOvers': [
          {'name': 'Edéa', 'latitude': '3.8', 'longitude': 10.1333},
        ],
        'to': {'name': 'Douala', 'latitude': 4.0511, 'longitude': 9.7679},
        'legs': [
          {
            'from': {'name': 'Yaoundé'},
            'to': {'name': 'Edéa'},
            'distanceKm': 160.4,
            'price': 3000,
          },
          {'distanceKm': '85', 'price': '1500'},
        ],
        'pricePerSeat': 4500,
        'distanceKm': 245.4,
        'durationMin': 220,
        'departureAt': Timestamp.fromDate(now),
        'totalSeats': 4,
        'bookedSeats': 3,
        'womenOnly': true,
        'luggage': 2,
        'vehicleId': 'cpv_1',
        'vehicle': {'makeName': 'Toyota', 'modelName': 'Corolla', 'plateNumber': 'LT 123 AB', 'color': 'Grey', 'seats': 5},
        'status': 'Published',
      }, id: 'cpr_9');
      expect(r.id, 'cpr_9');
      expect(r.currency, 'XAF');
      expect(r.points.map((p) => p.name), ['Yaoundé', 'Edéa', 'Douala']);
      expect(r.from.address, 'Mvan, Yaoundé');
      expect(r.stopOvers.single.latitude, 3.8);
      expect(r.legPrices, [3000, 1500]);
      expect(r.legs.map((l) => l.distanceKm), [160.4, 85]);
      expect(r.legs.first.to.name, 'Edéa');
      expect([r.distanceKm, r.durationMin, r.totalSeats, r.seatsLeft, r.womenOnly, r.luggage], [245.4, 220, 4, 1, true, 2]);
      expect(r.vehicleId, 'cpv_1');
      expect(r.vehicle.label, 'Toyota Corolla · Grey');
      expect(r.vehicle.plateNumber, 'LT 123 AB');
      expect(r.isPublished, isTrue);
      expect(r.departureAt, now);
      expect(CpRide.fromJson(const {'totalSeats': 2, 'bookedSeats': 5}, id: 'x').seatsLeft, 0);
      expect(CpRide.fromJson(const {'luggage': -1}, id: 'x').luggage, 0);
    });

    test('the section\'s ride settings: the admin\'s limits, the defaults when missing', () {
      final d = CpSettings.fromSection(null);
      expect([d.searchRadiusKm, d.priceVariationPercent, d.hoursBetweenRides, d.publishNeedsVerification, d.bookingNeedsVerification, d.freeCancelHours], [10, 30, 2, true, false, 24]);
      final s = CpSettings.fromSection({
        'carpoolSettings': {'searchRadiusKm': 25, 'priceVariationPercent': '40', 'hoursBetweenRides': 0, 'publishNeedsVerification': false, 'bookingNeedsVerification': true, 'freeCancelHours': 48},
      });
      expect([s.searchRadiusKm, s.priceVariationPercent, s.hoursBetweenRides, s.publishNeedsVerification, s.bookingNeedsVerification, s.freeCancelHours], [25, 40, 0, false, true, 48]);
      final far = CpSettings.fromSection({
        'carpoolSettings': {'searchRadiusKm': 0, 'priceVariationPercent': 150, 'hoursBetweenRides': 100, 'publishNeedsVerification': 'no', 'freeCancelHours': 9999},
      });
      expect([far.searchRadiusKm, far.priceVariationPercent, far.hoursBetweenRides, far.publishNeedsVerification, far.freeCancelHours], [1, 100, 72, true, 720]);
      expect(
        CpSettings.fromSection({
          'carpoolSettings': {'freeCancelHours': 'soon'},
        }).freeCancelHours,
        24,
      );
    });

    test('a car: its label never shows its plate; a ride in it offers its seats but the driver\'s', () {
      const CpVehicle car = CpVehicle(id: 'cpv_1', makeName: 'Toyota', modelName: 'Corolla', color: 'Grey', plateNumber: 'LT 123 AB', seats: 5);
      expect(car.label, 'Toyota Corolla · Grey');
      expect(car.offerableSeats, 4);
      expect(car.rideCopy.toJson(), {'makeName': 'Toyota', 'modelName': 'Corolla', 'plateNumber': 'LT 123 AB', 'color': 'Grey', 'seats': 5});
      expect(const CpRideVehicle(modelName: 'Corolla').label, 'Corolla');
      expect(const CpRideVehicle(plateNumber: 'LT').label, '');
      final read = CpVehicle.fromJson({
        'userId': 'u',
        'seats': '7',
        'year': 2018,
        'photos': ['https://x/1.jpg', 'ftp://x', 3],
      }, id: 'cpv_2');
      expect(
        [read.id, read.seats, read.year, read.photos],
        [
          'cpv_2',
          7,
          2018,
          ['https://x/1.jpg'],
        ],
      );
    });

    test('a profile: rating, Poolmate\'s preferences as known codes, gender, documents approved / pending / never sent', () {
      final p = CpProfile.fromJson({
        'firstName': 'Eric',
        'carpoolBio': ' Driver since 2010 ',
        'carpoolPreferences': {'chattiness': 'quiet', 'music': 'loud', 'pets': 'no', 'other': 'x'},
        'carpoolReviewSum': 23,
        'carpoolReviewCount': 5,
        'gender': 'MALE',
        'carpoolDocumentVerify': true,
      }, uid: 'u1');
      expect([p.uid, p.firstName, p.bio, p.gender, p.approved], ['u1', 'Eric', 'Driver since 2010', 'male', true]);
      expect(p.preferences, {'chattiness': 'quiet', 'pets': 'no'});
      expect(p.rating, closeTo(4.6, 1e-9));
      expect(CpProfile.fromJson(const {}).rating, isNull);
      expect(CpProfile.fromJson(const {'carpoolDocumentVerify': false}).documentVerify, isFalse);
      expect(CpProfile.fromJson(const {}).documentVerify, isNull);
      expect(CpProfile.fromJson(const {'gender': 'other'}).gender, '');
    });

    test('a review, a document type and an upload', () {
      final r = CpReview.fromJson(const {'rating': 9, 'removed': true, 'fromId': 'a'}, id: 'cpb_1_a');
      expect([r.id, r.rating, r.removed], ['cpb_1_a', 5, true]);
      final t = CpDocType.fromJson(const {'title': 'Driving licence', 'backSide': true}, id: 'doc_1');
      expect([t.id, t.title, t.frontSide, t.backSide], ['doc_1', 'Driving licence', true, true]);
      final u = CpDocUpload.fromJson(const {'documentId': 'doc_1', 'frontImage': 'https://f', 'status': 'Rejected', 'rejectionReason': 'Blurred'});
      expect([u.rejected, u.approved, u.rejectReason], [true, false, 'Blurred']);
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

  group('the search (phase 1 3.3)', () {
    List<String> regions = const ['cm'];
    CpMatch? match(CpRide r, CpSearch s, {String uid = 'alice', num radiusKm = 30, String gender = ''}) =>
        CpRules.match(r, s, sectionId: 'sec_cp', customerRegions: regions, now: now, uid: uid, radiusKm: radiusKm, gender: gender);

    test('the nearest points: Yaoundé to Edéa is a part of the ride', () {
      final m = match(
        ride(),
        const CpSearch(
          from: CpPoint(name: 'Yaoundé centre', latitude: 3.87, longitude: 11.52),
          to: CpPoint(name: 'Edéa', latitude: 3.81, longitude: 10.14),
        ),
      )!;
      expect([m.pickupIndex, m.dropoffIndex], [0, 1]);
      expect(m.seatPrice, 3000);
      final whole = match(ride(), const CpSearch())!;
      expect([whole.pickupIndex, whole.dropoffIndex], [0, 2]);
      final fromEdea = match(ride(), const CpSearch(from: edea))!;
      expect([fromEdea.pickupIndex, fromEdea.dropoffIndex], [1, 2]);
    });

    test('never the other way, nor a place farther than the section\'s radius from every point', () {
      expect(match(ride(), const CpSearch(from: douala, to: yaounde)), isNull);
      expect(match(ride(), const CpSearch(from: obala)), isNull, reason: 'Obala is 35 km from Yaoundé');
      expect(match(ride(), const CpSearch(from: obala), radiusKm: 40)!.pickupIndex, 0, reason: 'within a 40 km radius');
      expect(
        match(ride(), const CpSearch(from: CpPoint(name: 'Yaoundé centre', latitude: 3.87, longitude: 11.52)), radiusKm: 1),
        isNull,
        reason: '3 km away, 1 km radius',
      );
      expect(match(ride(stops: const [obala], legs: const [1000, 4000]), const CpSearch(from: obala))!.pickupIndex, 1);
    });

    test('women-only rides: hidden from men, shown to women and to whom has not said; booked by women only', () {
      final r = ride(womenOnly: true);
      expect(match(r, const CpSearch(), gender: CpGender.male), isNull);
      expect(match(r, const CpSearch(), gender: CpGender.female), isNotNull);
      expect(match(r, const CpSearch()), isNotNull);
      expect(match(ride(), const CpSearch(), gender: CpGender.male), isNotNull);
      expect(CpRules.mayBookWomenOnly(r, CpGender.female), isTrue);
      expect(CpRules.mayBookWomenOnly(r, ''), isFalse);
      expect(CpRules.mayBookWomenOnly(r, CpGender.male), isFalse);
      expect(CpRules.mayBookWomenOnly(ride(), CpGender.male), isTrue);
    });

    test('the price shown: the legs between the pick-up and the drop-off × the seats', () {
      final m = CpMatch(ride(), 0, 1);
      expect(m.total(1), 3000);
      expect(m.total(3), 9000);
      expect(CpMatch(ride(), 0, 2).total(2), 9000);
    });

    test('Verify Booking and Verify Publish', () {
      expect(CpRules.mayBook(const CpSettings(), approved: false), isTrue);
      expect(CpRules.mayBook(const CpSettings(bookingNeedsVerification: true), approved: false), isFalse);
      expect(CpRules.mayBook(const CpSettings(bookingNeedsVerification: true), approved: true), isTrue);
      expect(CpRules.mayPublish(const CpSettings(), approved: false), isFalse);
      expect(CpRules.mayPublish(const CpSettings(), approved: true), isTrue);
      expect(CpRules.mayPublish(const CpSettings(publishNeedsVerification: false), approved: false), isTrue);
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
      expect(
        CpRules.canAccept(
          booking(status: CpBookingStatus.accepted),
          ride: ride(),
          uid: 'driver_1',
          now: now,
        ),
        isFalse,
      );
      expect(
        CpRules.canAccept(
          booking(at: now),
          ride: ride(at: now),
          uid: 'driver_1',
          now: now,
        ),
        isFalse,
        reason: 'departed',
      );
      expect(
        CpRules.canAccept(
          booking(),
          ride: ride(status: CpRideStatus.cancelled),
          uid: 'driver_1',
          now: now,
        ),
        isFalse,
      );
      expect(
        CpRules.canAccept(
          booking(),
          ride: ride(status: CpRideStatus.ongoing),
          uid: 'driver_1',
          now: now,
        ),
        isTrue,
      );
      expect(CpRules.canRefuse(booking(), uid: 'driver_1'), isTrue);
      expect(CpRules.canRefuse(booking(status: CpBookingStatus.accepted), uid: 'driver_1'), isFalse);
      expect(CpRules.canRefuse(booking(), uid: ''), isFalse);
    });

    test('start from 2 hours before departure, finish once started, cancel until finished', () {
      final soon = ride(at: now.add(const Duration(hours: 2)));
      expect(CpRules.canStart(soon, uid: 'driver_1', now: now), isTrue);
      expect(
        CpRules.canStart(
          ride(at: now.add(const Duration(hours: 3))),
          uid: 'driver_1',
          now: now,
        ),
        isFalse,
      );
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
      expect(
        CpRules.canCancelBooking(
          booking(status: CpBookingStatus.accepted),
          ride: ride(),
          uid: 'alice',
          now: now,
        ),
        isTrue,
      );
      expect(
        CpRules.canCancelBooking(
          booking(status: CpBookingStatus.refused),
          ride: ride(),
          uid: 'alice',
          now: now,
        ),
        isFalse,
      );
      expect(
        CpRules.canCancelBooking(
          booking(),
          ride: ride(status: CpRideStatus.ongoing),
          uid: 'alice',
          now: now,
        ),
        isFalse,
      );
      expect(
        CpRules.canCancelBooking(
          booking(),
          ride: ride(at: now),
          uid: 'alice',
          now: now,
        ),
        isFalse,
      );
      expect(CpRules.canCancelBooking(booking(), ride: null, uid: 'alice', now: now), isFalse);
      expect(CpRules.canCancelBooking(booking(), ride: ride(), uid: 'bob', now: now), isFalse);
    });

    test('refunded when cancelled at least the free hours before departure', () {
      final DateTime departure = DateTime(2026, 12, 11, 9, 0);
      expect(
        CpRules.freeCancel(departureAt: departure, freeCancelHours: 24, now: now),
        isTrue,
        reason: 'exactly 24 h before',
      );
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
      CpBooking b(String id, String status, int days) => CpBooking(
        id: id,
        status: status,
        departureAt: now.add(Duration(days: days)),
      );
      final list = [b('past', CpBookingStatus.completed, -5), b('later', CpBookingStatus.accepted, 9), b('older', CpBookingStatus.refused, -9), b('next', CpBookingStatus.requested, 1)];
      list.sort((x, y) => CpRules.tripOrder(x, y, now));
      expect(list.map((x) => x.id), ['next', 'later', 'past', 'older']);
    });
  });

  group('a new ride (phase 1 2.2, 2.5)', () {
    const CpVehicle corolla = CpVehicle(id: 'cpv_1', vehicleTypeId: 'vt_car', makeName: 'Toyota', modelName: 'Corolla', color: 'Grey', plateNumber: 'LT 123 AB', seats: 5);
    CpRideDraft draft({
      List<num?> prices = const [3000, 1500],
      List<num?> km = const [],
      DateTime? at,
      int seats = 3,
      CpVehicle? car = corolla,
      bool noCar = false,
      List<CpPoint> stops = const [edea],
      int luggage = 1,
    }) => CpRideDraft(
      from: yaounde,
      stopOvers: stops,
      to: douala,
      legPrices: prices,
      legDistancesKm: km,
      durationMin: km.isEmpty ? null : 230,
      departureAt: at ?? now.add(const Duration(days: 1)),
      totalSeats: seats,
      vehicle: noCar ? null : car,
      luggage: luggage,
    );
    CpProblem? problem(CpRideDraft d, {String currency = 'XAF', CpSettings settings = const CpSettings(), num perKm = 0, List<DateTime> others = const []}) =>
        CpRules.rideProblem(d, now: now, currency: currency, settings: settings, pricePerKm: perKm, otherDepartures: others);

    test('complete: places, a departure ahead, the car, its seats, a price per leg in the currency', () {
      expect(problem(draft()), isNull);
      expect(problem(const CpRideDraft(to: douala)), const CpProblem("Choose where the ride starts."));
      expect(problem(draft(stops: const [CpPoint()])), const CpProblem("Choose each stop-over's place, or remove it."));
      expect(problem(draft(stops: const [yaounde])), const CpProblem("Two places that follow each other are the same."));
      expect(problem(draft(at: now.add(const Duration(minutes: 10)))), const CpProblem("The departure must be at least 30 minutes from now."));
      expect(problem(draft(at: now.add(const Duration(days: 200)))), const CpProblem("The departure must be within 6 months."));
      expect(problem(draft(noCar: true)), const CpProblem("Choose the car of the ride."));
      expect(problem(draft(seats: 5)), const CpProblem("This car takes at most @n passengers.", n: 4), reason: 'a 5-seat car: 4 passengers');
      expect(problem(draft(seats: 1, car: const CpVehicle(id: 'x', seats: 2))), isNull);
      expect(problem(draft(seats: 2, car: const CpVehicle(id: 'x', seats: 2))), const CpProblem("This car takes only 1 passenger."));
      expect(problem(draft(seats: 0)), const CpProblem("Offer at least 1 seat."));
      expect(problem(draft(prices: const [3000])), const CpProblem("Enter the price of a seat for each part of the ride."));
      expect(problem(draft(prices: const [3000, null])), const CpProblem("Enter the price of a seat for each part of the ride."));
      expect(problem(draft(prices: const [3000, 1500.5])), const CpProblem("Prices in this currency are whole numbers."));
      expect(problem(draft(prices: const [30, 15.5]), currency: 'EUR'), isNull);
      expect(problem(draft(prices: const [30, 15.555]), currency: 'EUR'), const CpProblem("A price has at most 2 decimals."));
      expect(problem(draft(luggage: 6)), const CpProblem("At most 5 bags per passenger."));
    });

    test('the suggested price: the leg\'s distance × the vehicle type\'s price per km, in the currency\'s unit; the range around it', () {
      expect(CpRules.suggestedPrice(160.4, 20, 'XAF'), 3208);
      expect(CpRules.suggestedPrice(85, 0.12, 'EUR'), 10.2);
      expect(CpRules.suggestedPrice(null, 20, 'XAF'), isNull);
      expect(CpRules.suggestedPrice(85, 0, 'XAF'), isNull, reason: 'no price per km: no suggestion');
      final r = CpRules.priceRange(3208, 30, 'XAF');
      expect([r.min, r.max], [2245, 4171]);
      final e = CpRules.priceRange(10.2, 30, 'EUR');
      expect([e.min, e.max], [7.14, 13.26]);
      final none = CpRules.priceRange(1, 100, 'XAF');
      expect([none.min, none.max], [1, 2], reason: 'never under one unit');
    });

    test('a price outside the section\'s range is refused, part by part', () {
      final d = draft(km: const [150, 75], prices: const [3000, 1500]);
      expect(problem(d, perKm: 20), isNull, reason: 'suggested 3000 and 1500');
      expect(problem(draft(km: const [150, 75], prices: const [3000, 2000]), perKm: 20), const CpProblem("The price of part @n must be between @min and @max.", n: 2, min: 1050, max: 1950));
      expect(
        problem(
          draft(km: const [150, 75], prices: const [3000, 2000]),
          perKm: 20,
          settings: const CpSettings(priceVariationPercent: 40),
        ),
        isNull,
      );
      expect(
        problem(draft(km: const [150, 75], prices: const [3000, 2000])),
        isNull,
        reason: 'no price per km: no range',
      );
      expect(problem(draft(prices: const [3000, 2000]), perKm: 20), isNull, reason: 'distances not known: no range');
    });

    test('the departure keeps the section\'s hours from the customer\'s other rides', () {
      final DateTime at = now.add(const Duration(days: 1));
      expect(problem(draft(at: at), others: [at.add(const Duration(hours: 1))]), const CpProblem("Leave at least @n hours between the departures of two of your rides.", n: 2));
      expect(
        problem(draft(at: at), others: [at.subtract(const Duration(hours: 2))]),
        isNull,
        reason: 'exactly 2 hours',
      );
      expect(
        problem(
          draft(at: at),
          others: [at.add(const Duration(minutes: 30))],
          settings: const CpSettings(hoursBetweenRides: 1),
        ),
        const CpProblem("Leave at least 1 hour between the departures of two of your rides."),
      );
      expect(
        problem(
          draft(at: at),
          others: [at],
          settings: const CpSettings(hoursBetweenRides: 0),
        ),
        isNull,
      );
      expect(
        CpRules.otherDepartures([
          ride(id: 'a', at: at),
          ride(id: 'b', status: CpRideStatus.cancelled, at: at.add(const Duration(hours: 5))),
          ride(id: 'c', status: CpRideStatus.completed, at: at.subtract(const Duration(days: 3))),
        ]),
        [at, at.subtract(const Duration(days: 3))],
        reason: 'cancelled rides do not count',
      );
    });

    test('the road estimated from the straight line when Google cannot measure it', () {
      final double km = CpRules.estimatedRoadKm(yaounde, edea);
      expect(km, closeTo(CpRules.distanceKm(yaounde, edea) * 1.3, 0.06));
      expect(CpRules.estimatedMinutes(120), 120);
      expect(CpRules.estimatedRoadKm(yaounde, const CpPoint()), 0);
    });

    test('written published as the spec names it, without bookedSeats nor any money field', () {
      final data = CpRules.newRide(
        id: 'cpr_1',
        d: draft(km: const [160.44, 85]),
        driverId: 'driver_1',
        sectionId: 'sec_cp',
        regionId: 'cm',
        currency: 'xaf',
      );
      expect(
        data.keys,
        unorderedEquals([
          'id', 'driverId', 'sectionId', 'regionId', 'currency', 'from', 'stopOvers', 'to', 'legs', 'pricePerSeat', 'distanceKm', 'durationMin', //
          'departureAt', 'totalSeats', 'womenOnly', 'luggage', 'notes', 'vehicleId', 'vehicle', 'status', 'createdAt', 'updatedAt',
        ]),
      );
      expect(data['status'], 'published');
      expect(data['currency'], 'XAF');
      expect(data['legs'], [
        {'from': yaounde.toJson(), 'to': edea.toJson(), 'distanceKm': 160.44, 'price': 3000},
        {'from': edea.toJson(), 'to': douala.toJson(), 'distanceKm': 85, 'price': 1500},
      ]);
      expect([data['pricePerSeat'], data['distanceKm'], data['durationMin'], data['totalSeats'], data['womenOnly'], data['luggage']], [4500, 245.4, 230, 3, false, 1]);
      expect(data['stopOvers'], [
        {'name': 'Edéa', 'address': '', 'latitude': 3.8, 'longitude': 10.1333},
      ]);
      expect(data['departureAt'], isA<Timestamp>());
      expect(data['vehicleId'], 'cpv_1');
      expect(data['vehicle'], {'makeName': 'Toyota', 'modelName': 'Corolla', 'plateNumber': 'LT 123 AB', 'color': 'Grey', 'seats': 5});
      expect(
        CpRules.newRide(id: 'x', d: draft(), driverId: 'd', sectionId: 's', regionId: 'r', currency: 'XAF')['distanceKm'],
        isNull,
        reason: 'not measured',
      );
      expect(RegExp(r'^cpr_\d+_[a-z0-9]{10}$').hasMatch(CpRules.newRideId(now)), isTrue);
    });

    test('approved by the admin', () {
      expect(CpRules.approvedDriver({'carpoolDocumentVerify': true}), isTrue);
      expect(CpRules.approvedDriver({'carpoolDocumentVerify': false}), isFalse);
      expect(CpRules.approvedDriver({'isDocumentVerify': true}), isFalse, reason: 'the green badge is another thing');
      expect(CpRules.approvedDriver(null), isFalse);
    });
  });

  group('the customer\'s cars (phase 1 2.4, photos and catalogue phase 6)', () {
    const CpVehicle car = CpVehicle(
      id: '',
      vehicleTypeId: 'vt_car',
      makeId: 'mk_1',
      makeName: 'Toyota',
      modelId: 'md_1',
      modelName: 'Corolla',
      plateNumber: ' lt 123 ab ',
      color: 'Grey',
      seats: 5,
      photos: ['https://storage.test/carpool_vehicles/eric/a.jpg'],
    );

    test('a car needs its type, make, model, plate, colour, 2 to 9 seats, 1 to 3 photos', () {
      expect(CpRules.vehicleProblem(car, now: now), isNull);
      expect(
        CpRules.vehicleProblem(
          const CpVehicle(id: '', makeName: 'Toyota'),
          now: now,
        ),
        const CpProblem("Choose the vehicle type."),
      );
      expect(
        CpRules.vehicleProblem(
          const CpVehicle(id: '', vehicleTypeId: 'v'),
          now: now,
        ),
        const CpProblem("Choose the make of the car."),
      );
      expect(
        CpRules.vehicleProblem(
          const CpVehicle(id: '', vehicleTypeId: 'v', makeName: 'T'),
          now: now,
        ),
        const CpProblem("Choose the model of the car."),
      );
      expect(
        CpRules.vehicleProblem(
          const CpVehicle(id: '', vehicleTypeId: 'v', makeName: 'T', modelName: 'C', color: 'G', seats: 5),
          now: now,
        ),
        const CpProblem("Enter your car's plate number."),
      );
      expect(
        CpRules.vehicleProblem(
          const CpVehicle(id: '', vehicleTypeId: 'v', makeName: 'T', modelName: 'C', plateNumber: 'P', seats: 5),
          now: now,
        ),
        const CpProblem("Enter the colour of the car."),
      );
      expect(
        CpRules.vehicleProblem(
          const CpVehicle(id: '', vehicleTypeId: 'v', makeName: 'T', modelName: 'C', plateNumber: 'P', color: 'G', seats: 1),
          now: now,
        ),
        const CpProblem("A car has 2 to 9 seats, the driver's included."),
      );
      expect(
        CpRules.vehicleProblem(
          const CpVehicle(id: '', vehicleTypeId: 'v', makeName: 'T', modelName: 'C', plateNumber: 'P', color: 'G', seats: 5, year: 1900),
          now: now,
        ),
        const CpProblem("Enter the year the car was made."),
      );
      expect(CpRules.vehicleProblem(car, now: now, photoCount: 0), const CpProblem("Add at least one photo of the car."), reason: 'phase 6: Poolmate asks for a photo');
      expect(CpRules.vehicleProblem(car, now: now, photoCount: 4), const CpProblem("At most 3 photos of the car."));
      expect(CpRules.vehicleProblem(car, now: now, photoCount: 3), isNull);
    });

    test('no vehicle type while the admin has none (phase 6 2.1): the car is saved without one', () {
      final CpVehicle untyped = CpVehicle(id: '', makeName: 'Toyota', modelName: 'Corolla', plateNumber: 'LT 1', color: 'Grey', seats: 5, photos: const ['https://storage.test/x.jpg']);
      expect(CpRules.vehicleProblem(untyped, now: now, typesAvailable: false), isNull);
      expect(CpRules.vehicleProblem(untyped, now: now), const CpProblem("Choose the vehicle type."), reason: 'required once the admin added types');
    });

    test('what saving a car writes: its owner, the plate in capitals, createdAt only the first time', () {
      final w = CpRules.vehicleWrite(car, userId: 'eric', created: true);
      expect(w['userId'], 'eric');
      expect(w['plateNumber'], 'LT 123 AB');
      expect(w['source'], 'app', reason: 'phase 6 2.2');
      const CpVehicle webCar = CpVehicle(id: 'cpv_1', makeName: 'Toyota', modelName: 'Yaris', plateNumber: 'LT 2', color: 'Red', seats: 4, source: 'website', photos: ['https://storage.test/w.jpg']);
      expect(CpRules.vehicleWrite(webCar, userId: 'eric', created: false)['source'], 'website', reason: 'a website car keeps its source when edited');
      expect(w['seats'], 5);
      expect(w.containsKey('createdAt'), isTrue);
      expect(CpRules.vehicleWrite(car, userId: 'eric', created: false).containsKey('createdAt'), isFalse);
      expect(RegExp(r'^cpv_\d+_[a-z0-9]{10}$').hasMatch(CpRules.newVehicleId(now)), isTrue);
    });
  });

  group('reviews (phase 1 2.7)', () {
    test('one per booking and person; the passenger rates the driver and the driver the passenger', () {
      expect(CpRules.reviewId('cpb_1', 'alice'), 'cpb_1_alice');
      expect(CpRules.reviewTarget(booking(), 'alice'), 'driver_1');
      expect(CpRules.reviewTarget(booking(), 'driver_1'), 'alice');
      expect(CpRules.reviewTarget(booking(), 'bob'), '');
    });

    test('after a completed ride: the booking completed, or accepted on a completed ride', () {
      expect(
        CpRules.canReview(
          booking(status: CpBookingStatus.completed),
          ride: ride(),
          uid: 'alice',
        ),
        isTrue,
      );
      expect(
        CpRules.canReview(
          booking(status: CpBookingStatus.accepted),
          ride: ride(status: CpRideStatus.completed),
          uid: 'driver_1',
        ),
        isTrue,
      );
      expect(
        CpRules.canReview(
          booking(status: CpBookingStatus.accepted),
          ride: ride(status: CpRideStatus.ongoing),
          uid: 'alice',
        ),
        isFalse,
      );
      expect(
        CpRules.canReview(
          booking(status: CpBookingStatus.refused),
          ride: ride(status: CpRideStatus.completed),
          uid: 'alice',
        ),
        isFalse,
      );
      expect(
        CpRules.canReview(
          booking(status: CpBookingStatus.completed),
          ride: ride(),
          uid: 'bob',
        ),
        isFalse,
      );
    });

    test('the review and the rating it adds in the same write', () {
      final r = CpRules.newReview(
        b: booking(status: CpBookingStatus.completed),
        fromId: 'alice',
        rating: 7,
        comment: ' Great ',
      );
      expect(r.keys, unorderedEquals(['id', 'rideId', 'bookingId', 'fromId', 'toId', 'rating', 'comment', 'regionId', 'createdAt']));
      expect([r['id'], r['toId'], r['rating'], r['comment'], r['regionId']], ['cpb_1_alice', 'driver_1', 5, 'Great', 'cm']);
      final bump = CpRules.ratingBump(reviewId: 'cpb_1_alice', rating: 4);
      expect(bump.keys, unorderedEquals(['carpoolReviewSum', 'carpoolReviewCount', 'carpoolReviewLast']));
      expect(bump['carpoolReviewSum'], isA<FieldValue>());
      expect(bump['carpoolReviewLast'], 'cpb_1_alice');
    });
  });

  group('the carpool profile and documents (phase 1 2.3)', () {
    test('the profile writes the bio, the known preference codes and a known gender', () {
      final w = CpRules.profileWrite(bio: '  Hello ', preferences: const {'music': 'mood', 'smoking': 'sometimes'}, gender: CpGender.female);
      expect(w, {
        'carpoolBio': 'Hello',
        'carpoolPreferences': {'music': 'mood'},
        'gender': 'female',
      });
      expect(CpRules.profileWrite(bio: '', preferences: const {}, gender: '').containsKey('gender'), isFalse);
    });

    test('a document: not sent, waiting, approved or refused', () {
      expect(CpRules.docState(null), 'missing');
      expect(CpRules.docState(const CpDocUpload(documentId: 'd')), 'missing');
      expect(CpRules.docState(const CpDocUpload(documentId: 'd', frontImage: 'https://f', status: 'uploaded')), 'pending');
      expect(CpRules.docState(const CpDocUpload(documentId: 'd', frontImage: 'https://f', status: 'approved')), 'approved');
      expect(CpRules.docState(const CpDocUpload(documentId: 'd', frontImage: 'https://f', status: 'rejected')), 'rejected');
    });

    test('sending one again replaces it where it was, for a new review; the others stay as stored', () {
      final List<Object?> current = [
        {'documentId': 'licence', 'frontImage': 'https://old', 'status': 'rejected', 'rejectReason': 'Blurred', 'expireAt': 'x'},
        {'documentId': 'insurance', 'frontImage': 'https://i', 'status': 'approved'},
      ];
      final out = CpRules.docUploadsWith(current, documentId: 'licence', frontImage: 'https://new');
      expect(out, [
        {'documentId': 'licence', 'frontImage': 'https://new', 'backImage': null, 'status': 'uploaded', 'expireAt': 'x'},
        {'documentId': 'insurance', 'frontImage': 'https://i', 'status': 'approved'},
      ]);
      final added = CpRules.docUploadsWith(current, documentId: 'id_card', frontImage: 'https://a', backImage: 'https://b');
      expect(added.length, 3);
      expect(added.last, {'documentId': 'id_card', 'frontImage': 'https://a', 'backImage': 'https://b', 'status': 'uploaded'});
      expect(added.first, current.first, reason: 'untouched');
    });
  });

  group('the wallet lines (spec 2.5)', () {
    WalletTransactionModel line({String id = '', String order = '', bool topup = false, String note = '', String type = 'carpool-service'}) =>
        WalletTransactionModel(id: id, orderId: order, isTopup: topup, note: note, serviceType: type);

    test('a seat, its refund, the driver\'s earning and a payment given back', () {
      expect(CpWalletLine.titleKey(line(id: 'cpb_1_c', order: 'cpb_1', note: 'Carpool seat')), 'Carpool seat');
      expect(CpWalletLine.titleKey(line(id: 'refund_carpool_cpb_1', order: 'cpb_1', topup: true, note: 'Carpool seat refunded')), 'Carpool seat refunded');
      expect(CpWalletLine.titleKey(line(id: 'earning_carpool_cpb_1', order: 'cpb_1', topup: true, note: 'Carpool ride earning')), 'Carpool ride earning');
      expect(
        CpWalletLine.titleKey(line(id: 'cpc_1_r', order: 'cpc_1', topup: true, note: 'Carpool payment returned: seats no longer available')),
        'Carpool payment returned: seats no longer available',
      );
      expect(CpWalletLine.titleKey(line(id: 'abc', order: 'ord_1', note: 'Order', type: 'cab-service')), isNull);
      expect(CpWalletLine.isEarning(line(id: 'earning_carpool_cpb_1', order: 'cpb_1', topup: true)), isTrue);
      expect(CpWalletLine.bookingId(line(order: 'cpb_1')), 'cpb_1');
      expect(CpWalletLine.bookingId(line(order: 'cpc_1')), '', reason: 'a checkout is never read');
    });
  });

  group('parcels on rides (phases 3 and 5)', () {
    const CpParcelSettings on = CpParcelSettings(enabled: true);
    const CpItemType phones = CpItemType(id: 'cpit_phone', title: 'Phones', icon: 'fa-mobile', unit: CpUnit.item, publish: true, order: 1, priceLimits: {'cm': (min: 1000, max: 5000)});
    const CpItemType docs = CpItemType(
      id: 'cpit_docs',
      title: 'Documents',
      icon: 'fa-file-text',
      unit: CpUnit.kg,
      maxWeightKg: 20,
      publish: true,
      order: 2,
      priceLimits: {'cm': (min: 500, max: 2000)},
    );
    const CpItemType rice = CpItemType(id: 'cpit_rice', title: 'Rice', icon: 'fa-shopping-bag', unit: CpUnit.bag, bagKg: 25, publish: true, order: 3);
    const CpItemType tv = CpItemType(id: 'cpit_tv', title: 'TV', unit: CpUnit.item);
    final Map<String, CpItemType> types = {
      for (final CpItemType t in const [phones, docs, rice, tv]) t.id: t,
    };
    const CpParcelLine phoneLine = CpParcelLine(categoryId: 'cpit_phone', price: 2000, quantity: 3);
    const CpParcelLine docsLine = CpParcelLine(categoryId: 'cpit_docs', price: 1000, quantity: 30);
    const CpParcelLine riceLine = CpParcelLine(categoryId: 'cpit_rice', price: 3000, quantity: 2);

    CpRide carrying(
      List<CpParcelLine> lines, {
      Map<String, num> booked = const {},
      String status = CpRideStatus.published,
      DateTime? at,
      String driver = 'driver_1',
      String region = 'cm',
      bool womenOnly = false,
    }) {
      final CpRide r = ride(status: status, at: at, driver: driver, region: region, womenOnly: womenOnly);
      return CpRide(
        id: r.id,
        driverId: r.driverId,
        sectionId: r.sectionId,
        regionId: r.regionId,
        currency: r.currency,
        from: r.from,
        stopOvers: r.stopOvers,
        to: r.to,
        legs: r.legs,
        pricePerSeat: r.pricePerSeat,
        departureAt: r.departureAt,
        totalSeats: r.totalSeats,
        bookedSeats: r.bookedSeats,
        womenOnly: r.womenOnly,
        vehicle: r.vehicle,
        status: r.status,
        parcelOffers: lines,
        parcelBooked: booked,
      );
    }

    test('the data: an item type, a ride\'s parcel lines and what is booked of them, the section\'s parcel settings, a parcel booking', () {
      final CpItemType t = CpItemType.fromJson({
        'title': 'Rice',
        'icon': 'fa-shopping-bag',
        'unit': 'BAG',
        'bagKg': 25,
        'publish': true,
        'order': 3,
        'priceLimits': {
          'cm': {'min': 1000, 'max': 4000},
          'ng': {'min': null, 'max': 900},
          'ci': {'min': -1},
          'bad': 3,
        },
      }, id: 'cpit_rice');
      expect([t.id, t.title, t.icon, t.unit, t.bagKg, t.maxWeightKg, t.publish, t.order, t.countUnit, t.perKg], ['cpit_rice', 'Rice', 'fa-shopping-bag', 'bag', 25, null, true, 3, 'bag', false]);
      expect(t.limitsFor('cm'), (min: 1000, max: 4000));
      expect(t.limitsFor('ng'), (min: null, max: 900));
      expect(t.limitsFor('ci'), (min: null, max: null), reason: 'a negative bound: no limit');
      expect(t.limitsFor('sn'), (min: null, max: null), reason: 'a missing region: no limit');
      expect(t.priceLimits.containsKey('bad'), isFalse);
      final CpItemType odd = CpItemType.fromJson(const {'unit': 'box', 'bagKg': 25}, id: 'x');
      expect([odd.unit, odd.bagKg, odd.icon, odd.publish, odd.countUnit], ['item', null, 'fa-cube', false, 'item'], reason: 'an unknown unit counts per item; published only when said');
      final CpItemType bigBag = CpItemType.fromJson(const {'unit': 'bag', 'bagKg': 150}, id: 'x');
      expect([bigBag.bagKg, bigBag.countUnit], [null, 'item'], reason: 'a bag of more than 100 kg has no size: counted per item');
      expect(
        [
          for (final Map<String, dynamic> j in const [
            {'unit': 'kg'},
            {'unit': 'kg', 'maxWeightKg': 0},
            {'unit': 'kg', 'maxWeightKg': 35},
            {'unit': 'item', 'maxWeightKg': 35},
          ])
            CpItemType.fromJson(j, id: 'x').maxWeightKg,
        ],
        [20, 20, 35, null],
        reason: 'a per-kg type weighs at most 20 kg unless the admin says more',
      );

      final CpRide r = CpRide.fromJson({
        'driverId': 'driver_1',
        'from': yaounde.toJson(),
        'to': douala.toJson(),
        'parcelOffers': [
          {'categoryId': 'cpit_phone', 'price': 2000, 'quantity': 3},
          {'categoryId': 'cpit_docs', 'price': 1000, 'quantity': 30},
          {'categoryId': '', 'price': 1000, 'quantity': 3},
          {'categoryId': 'cpit_x', 'price': -1, 'quantity': 3},
          {'categoryId': 'cpit_y', 'price': 100, 'quantity': 0},
          'bad',
        ],
        'parcelBooked': {'cpit_phone': 2, 'cpit_docs': 31, 'bad': 'x'},
        'parcelSpace': {'maxKg': 30, 'pricePerKg': 1000},
      }, id: 'cpr_1');
      expect([for (final CpParcelLine l in r.parcelOffers) l.categoryId], ['cpit_phone', 'cpit_docs'], reason: 'a line without a type, a price or room is dropped');
      expect([r.lineOf('cpit_phone')?.price, r.lineOf('cpit_rice')], [2000, null]);
      expect([r.leftOf('cpit_phone'), r.leftOf('cpit_docs'), r.leftOf('cpit_rice')], [1, 0, 0], reason: 'never below 0; none for a type not carried');
      expect(r.parcelBooked.containsKey('bad'), isFalse);

      final CpSettings s = CpSettings.fromSection({
        'regionIds': ['qa_douala', '', 'qa_abidjan'],
        'carpoolSettings': {
          'parcel': {
            'enabled': true,
            'commissionType': 'FIXED',
            'commission': 500,
            'maxWeightKg': 25,
            'categoryIds': ['cat_docs'],
          },
        },
      });
      expect(
        [s.parcel.enabled, s.parcel.commissionType, s.parcel.commission, s.regionIds],
        [
          true,
          'fixed',
          500,
          ['qa_douala', 'qa_abidjan'],
        ],
      );
      expect(
        [
          const CpSettings().parcel.enabled,
          CpParcelSettings.fromJson(const {'commission': -3}).commission,
          CpParcelSettings.fromJson(const {}).commissionType,
        ],
        [false, 10, 'percentage'],
        reason: 'off by default; 10 % unless said',
      );

      final CpBooking b = CpBooking.fromJson({
        'kind': 'parcel',
        'rideId': 'cpr_1',
        'passengerId': 'alice',
        'driverId': 'driver_1',
        'seats': null,
        'categoryId': 'cpit_rice',
        'categoryTitle': 'Rice',
        'unit': 'bag',
        'bagKg': 25,
        'quantity': 2,
        'unitPrice': 3000,
        'total': 6000,
        'requestId': 'cpr_req',
        'offerId': 'cpo_1',
        'contents': 'Two bags of rice',
        'receiver': {'name': 'Joseph', 'phone': '+237 690000000'},
        'status': 'accepted',
        'deliveryCodeAttempts': 2,
      }, id: 'cpb_p');
      expect(
        [b.isParcel, b.unit, b.bagKg, b.quantity, b.unitPrice, b.total, b.fromOffer, b.countUnit, b.categoryTitle, b.contents, b.receiverName, b.receiverPhone, b.deliveryCodeAttempts],
        [
          true, 'bag', 25, 2, 3000, 6000, true, 'bag', 'Rice', 'Two bags of rice', 'Joseph', '+237 690000000', 2, //
        ],
      );
      final CpBooking old = CpBooking.fromJson(const {'kind': 'parcel', 'weightKg': 4, 'pricePerKg': 1000, 'total': 4000}, id: 'cpb_old');
      expect([old.unit, old.quantity, old.unitPrice, old.weightKg, old.fromOffer], ['kg', 4, 1000, 4, false], reason: 'a phase 3 parcel reads as per kg');
      expect(CpBooking.fromJson(const {'seats': 2}, id: 'cpb_s').isParcel, isFalse, reason: 'a seat booking by default');
    });

    test('offered to senders: parcels on in the section, the item type published, its price within the region\'s limits, room left; in the types\' order', () {
      final CpRide r = carrying(const [riceLine, docsLine, phoneLine, CpParcelLine(categoryId: 'cpit_tv', price: 100, quantity: 2)]);
      expect([for (final CpParcelLine l in CpRules.offeredLines(r, types, on)) l.categoryId], ['cpit_phone', 'cpit_docs', 'cpit_rice'], reason: 'the TV type is not published');
      expect(CpRules.offeredLines(r, types, const CpParcelSettings()), isEmpty, reason: 'off in the section');
      expect(CpRules.offeredLines(r, const {}, on), isEmpty, reason: 'item types not known');
      const CpParcelLine cheap = CpParcelLine(categoryId: 'cpit_phone', price: 900, quantity: 3);
      expect(CpRules.offeredLines(carrying(const [cheap]), types, on), isEmpty, reason: 'below 1000 a phone in cm');
      expect(CpRules.offeredLines(carrying(const [cheap], region: 'ci'), types, on), hasLength(1), reason: 'no limit there');
      expect(CpRules.offeredLines(carrying(const [phoneLine], booked: const {'cpit_phone': 3}), types, on), isEmpty, reason: 'no room left');
      expect([for (final CpItemType t in CpRules.publishedTypes(types.values)) t.id], ['cpit_phone', 'cpit_docs', 'cpit_rice']);
    });

    test('sendable: published, not departed, not one\'s own, the item type offered, the quantity allowed and left', () {
      final CpRide r = carrying(const [phoneLine, docsLine, riceLine], booked: const {'cpit_phone': 2, 'cpit_docs': 26});
      final CpRide roomy = carrying(const [CpParcelLine(categoryId: 'cpit_docs', price: 1000, quantity: 100)]);
      bool ok(CpRide x, CpItemType? t, num q, {String uid = 'alice'}) => CpRules.parcelBookable(x, uid: uid, now: now, type: t, quantity: q, parcel: on);
      expect(ok(r, phones, 1), isTrue);
      expect(ok(r, phones, 2), isFalse, reason: '1 phone left');
      expect(ok(r, phones, 1.5), isFalse, reason: 'items are whole');
      expect(ok(r, docs, 4), isTrue);
      expect(ok(r, docs, 4.1), isFalse, reason: '4 kg left');
      expect(ok(r, docs, 0.15), isFalse, reason: 'kg to 0.1');
      expect(ok(roomy, docs, 21), isFalse, reason: 'at most 20 kg a parcel');
      expect(ok(r, rice, 2), isTrue);
      expect(ok(r, tv, 1), isFalse);
      expect(ok(r, null, 1), isFalse);
      expect(ok(r, phones, 0), isFalse);
      expect(ok(r, phones, 1, uid: 'driver_1'), isFalse, reason: 'their own ride');
      expect(ok(carrying(const [phoneLine], status: CpRideStatus.ongoing), phones, 1), isFalse);
      expect(ok(carrying(const [phoneLine], at: now.subtract(const Duration(minutes: 1))), phones, 1), isFalse);
      expect(
        CpRules.parcelBookable(r, uid: 'alice', now: now, type: phones, quantity: 1, parcel: const CpParcelSettings()),
        isFalse,
        reason: 'off in the section',
      );
      expect([CpRules.mostFor(r, phones), CpRules.mostFor(r, docs), CpRules.mostFor(roomy, docs)], [1, 4, 20]);
      expect([CpRules.minQuantity(docs), CpRules.minQuantity(phones), CpRules.minQuantity(null)], [0.1, 1, 1]);
      expect([CpRules.shownQuantity(r, phones), CpRules.shownQuantity(r, docs)], [1, 1], reason: 'a card prices 1 item or 1 kg when none is typed');
      expect(CpRules.shownQuantity(carrying(const [docsLine], booked: const {'cpit_docs': 29.6}), docs), 0.4, reason: 'less room than 1 kg');
    });

    test('the search: an item type and its quantity, or any type with room; women-only rides still hidden from men', () {
      CpMatch? m(CpRide r, CpSearch s, {String gender = ''}) =>
          CpRules.match(r, s, sectionId: 'sec_cp', customerRegions: const ['cm'], now: now, uid: 'alice', gender: gender, parcel: on, itemTypes: types);
      final CpRide r = carrying(const [phoneLine, docsLine], booked: const {'cpit_docs': 26});
      final CpMatch? found = m(r, const CpSearch(from: yaounde, to: edea, parcel: true, itemTypeId: 'cpit_docs', quantity: 4));
      expect([found?.pickupIndex, found?.dropoffIndex], [0, 1]);
      expect(found!.parcelPrice(docsLine, 4), 4000, reason: 'the price per unit × the quantity, whatever the part');
      expect(m(r, const CpSearch(parcel: true, itemTypeId: 'cpit_docs', quantity: 5)), isNull, reason: '4 kg left');
      expect(m(r, const CpSearch(parcel: true, itemTypeId: 'cpit_rice')), isNull, reason: 'no rice carried');
      expect(m(r, const CpSearch(parcel: true, itemTypeId: 'cpit_phone')), isNotNull, reason: 'no quantity: one phone');
      expect(m(r, const CpSearch(parcel: true)), isNotNull, reason: 'any item type with room');
      expect(m(ride(), const CpSearch(parcel: true)), isNull, reason: 'no parcel carried');
      expect(m(carrying(const [phoneLine], booked: const {'cpit_phone': 3}), const CpSearch(parcel: true)), isNull, reason: 'no room left');
      expect(m(r, const CpSearch(seats: 3)), isNotNull, reason: 'the seat search ignores parcels');
      expect([const CpSearch(parcel: true).forParcel, const CpSearch().forParcel, const CpSearch(parcel: true).filtered], [true, false, true]);
      const CpSearch typed = CpSearch(parcel: true, itemTypeId: 'cpit_docs', quantity: 4);
      expect([typed.copyWith(clearType: true).itemTypeId, typed.copyWith(clearQuantity: true).quantity, typed.copyWith(seats: 2).itemTypeId], [null, null, 'cpit_docs']);
      final CpRide women = carrying(const [phoneLine], womenOnly: true, driver: 'driver_2');
      expect(m(women, const CpSearch(parcel: true), gender: CpGender.male), isNull);
      expect(m(women, const CpSearch(parcel: true), gender: CpGender.female), isNotNull);
    });

    test('the price: the price per unit × the quantity in the currency\'s unit; the website\'s parcel and request pages; quantities as typed', () {
      final CpRide r = carrying(const [phoneLine, docsLine]);
      expect(CpRules.linePrice(r, phoneLine, 2), 4000);
      expect(CpRules.linePrice(r, docsLine, 2.5), 2500);
      expect(CpRules.linePrice(r, const CpParcelLine(categoryId: 'cpit_docs', price: 333, quantity: 30), 1.5), 500, reason: 'XAF in whole francs');
      expect(CpRules.linePrice(r, phoneLine, 0), 0);
      expect(
        CpRules.parcelPage('cpr_1', pickupIndex: 0, dropoffIndex: 2, itemTypeId: 'cpit_docs', quantity: 4).toString(),
        'https://spideli.com/carpool/ride/cpr_1?mode=parcel&from=0&to=2&type=cpit_docs&qty=4',
      );
      expect(
        CpRules.parcelPage('cpr_1', pickupIndex: 1, dropoffIndex: 2, itemTypeId: 'cpit_docs', quantity: 2.5, base: 'http://10.0.2.2:18091/').toString(),
        'http://10.0.2.2:18091/carpool/ride/cpr_1?mode=parcel&from=1&to=2&type=cpit_docs&qty=2.5',
      );
      expect(CpRules.requestPage('cpr_9').toString(), 'https://spideli.com/carpool/requests/cpr_9');
      expect(CpRules.requestPage('cpr_9', base: 'http://10.0.2.2:18091/').toString(), 'http://10.0.2.2:18091/carpool/requests/cpr_9');
      expect([CpRules.quantityText(4), CpRules.quantityText(2.5), CpRules.quantityText(4.0), CpRules.kgText(0.1)], ['4', '2.5', '4', '0.1']);
      expect(
        [
          for (final String t in const ['4', '2,5', ' 2.5 ', '0', '2.55', 'abc', '', '12345']) CpRules.parseQuantity(t, CpUnit.kg),
        ],
        [4, 2.5, 2.5, null, null, null, null, null],
      );
      expect(
        [
          for (final String t in const ['3', '2.5', '0', ' 12 ', '-1']) CpRules.parseQuantity(t, CpUnit.item),
        ],
        [3, null, null, 12, null],
      );
      expect(
        [
          CpRules.quantityAllowed(docs, 20),
          CpRules.quantityAllowed(docs, 20.1),
          CpRules.quantityAllowed(phones, 50, maxCount: 50),
          CpRules.quantityAllowed(phones, 51, maxCount: 50),
          CpRules.quantityAllowed(phones, 500),
        ],
        [true, false, true, false, true],
      );
    });

    test('offering item types when publishing: parcels on, each type once and published, its room, a price per unit in the currency and within the region\'s limits', () {
      CpProblem? p(List<CpParcelLine> lines, {CpParcelSettings settings = on, String region = 'cm', String currency = 'XAF', Map<String, CpItemType>? with_}) =>
          CpRules.parcelOffersProblem(lines, types: with_ ?? types, settings: settings, regionId: region, currency: currency);
      CpParcelLine l(String type, num price, num quantity) => CpParcelLine(categoryId: type, price: price, quantity: quantity);
      expect(p(const [phoneLine, docsLine, riceLine]), isNull);
      expect(p(const []), isNull, reason: 'no parcels');
      expect(p(const [phoneLine], settings: const CpParcelSettings())?.key, "Parcels are not offered in this section.");
      expect(p([for (int i = 0; i < 11; i++) l('cpit_$i', 1, 1)])?.key, "A ride offers at most 10 item types.");
      expect(p(const [phoneLine, phoneLine])?.key, "Each item type once.");
      expect(p([l('cpit_tv', 100, 1)])?.key, "An item type you chose is no longer offered.");
      expect(p([l('cpit_gone', 100, 1)])?.key, "An item type you chose is no longer offered.");
      expect(p([l('cpit_phone', 2000, 0)]), const CpProblem("@name: enter the room you offer.", name: 'Phones'));
      expect(p([l('cpit_docs', 1000, 1000.5)]), const CpProblem("@name: at most 1000 kg, to 0.1 kg.", name: 'Documents'));
      expect(p([l('cpit_docs', 1000, 2.55)])?.key, "@name: at most 1000 kg, to 0.1 kg.");
      expect(p([l('cpit_rice', 3000, 1.5)]), const CpProblem("@name: a whole number, at most 100.", name: 'Rice'));
      expect(p([l('cpit_rice', 3000, 101)])?.key, "@name: a whole number, at most 100.");
      expect(p([l('cpit_phone', -1, 1)])?.key, "@name: enter the price per unit.");
      expect(p([l('cpit_phone', 2000.5, 1)])?.key, "Prices in this currency are whole numbers.");
      expect(p([l('cpit_rice', 9.999, 1)], currency: 'EUR', region: 'fr')?.key, "A price has at most 2 decimals.");
      expect(p([l('cpit_phone', 22000, 1)]), const CpProblem("@name: the price must be between @min and @max.", name: 'Phones', min: 1000, max: 5000));
      expect(p([l('cpit_phone', 22000, 1)], region: 'ci'), isNull, reason: 'no limit there');
      const CpItemType atLeast = CpItemType(id: 'cpit_phone', title: 'Phones', publish: true, priceLimits: {'cm': (min: 1000, max: null)});
      const CpItemType atMost = CpItemType(id: 'cpit_phone', title: 'Phones', publish: true, priceLimits: {'cm': (min: null, max: 1000)});
      expect(p([l('cpit_phone', 900, 1)], with_: const {'cpit_phone': atLeast}), const CpProblem("@name: the price must be at least @min.", name: 'Phones', min: 1000));
      expect(p([l('cpit_phone', 1100, 1)], with_: const {'cpit_phone': atMost}), const CpProblem("@name: the price must be at most @max.", name: 'Phones', max: 1000));

      final CpRideDraft d = CpRideDraft(
        from: yaounde,
        to: douala,
        legPrices: const [4500],
        departureAt: now.add(const Duration(days: 1)),
        totalSeats: 3,
        vehicle: const CpVehicle(id: 'cpv_1', seats: 5),
        parcelOffers: [l('cpit_phone', 22000, 1), docsLine],
      );
      const CpSettings settings = CpSettings(parcel: on);
      expect(CpRules.rideProblem(d, now: now, currency: 'XAF', settings: settings, regionId: 'cm', itemTypes: types)?.key, "@name: the price must be between @min and @max.");
      expect(CpRules.rideProblem(d.withoutParcels, now: now, currency: 'XAF', settings: settings, regionId: 'cm', itemTypes: types), isNull);
      final Map<String, dynamic> data = CpRules.newRide(id: 'cpr_1', d: d, driverId: 'driver_1', sectionId: 'sec_cp', regionId: 'cm', currency: 'XAF');
      expect(data['parcelOffers'], [
        {'categoryId': 'cpit_phone', 'price': 22000, 'quantity': 1},
        {'categoryId': 'cpit_docs', 'price': 1000, 'quantity': 30},
      ]);
      expect([data.containsKey('parcelBooked'), data.containsKey('bookedKg'), data.containsKey('parcelSpace')], [false, false, false], reason: 'the server\'s, and phase 3\'s room is gone');
      expect(CpRules.newRide(id: 'cpr_2', d: d.withoutParcels, driverId: 'driver_1', sectionId: 'sec_cp', regionId: 'cm', currency: 'XAF').containsKey('parcelOffers'), isFalse);
    });

    CpBooking parcel({String status = CpBookingStatus.accepted, String driver = 'driver_1', String entered = '', int attempts = 0, bool locked = false, String kind = CpBookingKind.parcel}) =>
        CpBooking(
          id: 'cpb_p',
          rideId: 'cpr_1',
          passengerId: 'alice',
          driverId: driver,
          sectionId: 'sec_cp',
          regionId: 'cm',
          currency: 'XAF',
          status: status,
          paymentStatus: CpPayment.paid,
          kind: kind,
          weightKg: 4,
          deliveryCodeEntered: entered,
          deliveryCodeAttempts: attempts,
          deliveryCodeLocked: locked,
        );

    test('the delivery code: typed by the traveller on an accepted parcel, not while checked, never once locked', () {
      expect(CpRules.canEnterCode(parcel(), uid: 'driver_1'), isTrue);
      expect(CpRules.canEnterCode(parcel(), uid: 'alice'), isFalse, reason: 'the sender never types it');
      expect(CpRules.canEnterCode(parcel(status: CpBookingStatus.requested), uid: 'driver_1'), isFalse);
      expect(
        CpRules.canEnterCode(parcel(entered: '482913'), uid: 'driver_1'),
        isFalse,
        reason: 'being checked',
      );
      expect(CpRules.canEnterCode(parcel(locked: true), uid: 'driver_1'), isFalse);
      expect(CpRules.canEnterCode(parcel(kind: CpBookingKind.seat), uid: 'driver_1'), isFalse);
      expect(
        [CpRules.validDeliveryCode('482913'), CpRules.validDeliveryCode('48291'), CpRules.validDeliveryCode('4829133'), CpRules.validDeliveryCode('48291a'), CpRules.validDeliveryCode('')],
        [
          true, false, false, false, false, //
        ],
      );
      final Map<String, dynamic> w = CpRules.deliveryCodeWrite('482913');
      expect(w.keys, unorderedEquals(['deliveryCodeEntered', 'updatedAt']));
      expect(w['deliveryCodeEntered'], '482913');
      expect(
        [
          CpRules.codeState(parcel()),
          CpRules.codeState(parcel(entered: '482913')),
          CpRules.codeState(parcel(attempts: 1)),
          CpRules.codeState(parcel(attempts: 5, locked: true)),
          CpRules.codeState(parcel(status: CpBookingStatus.delivered)),
          CpRules.codeState(parcel(status: CpBookingStatus.requested)),
          CpRules.codeState(parcel(kind: CpBookingKind.seat)),
        ],
        ['waiting', 'checking', 'wrong', 'locked', 'delivered', '', ''],
      );
    });

    test('a delivered parcel ranks with the completed bookings, shows the plate, and is never rated', () {
      expect(CpRules.showsPlate(parcel(status: CpBookingStatus.delivered)), isTrue);
      expect(CpRules.bookingOrder(parcel(status: CpBookingStatus.delivered), booking(status: CpBookingStatus.refused)), lessThan(0));
      expect(
        CpRules.canReview(
          parcel(status: CpBookingStatus.accepted),
          ride: ride(status: CpRideStatus.completed),
          uid: 'alice',
        ),
        isFalse,
      );
    });

    test('the wallet lines of a parcel', () {
      WalletTransactionModel line({String id = '', String order = '', bool topup = false, String note = ''}) =>
          WalletTransactionModel(id: id, orderId: order, isTopup: topup, note: note, serviceType: 'carpool-service');
      expect(CpWalletLine.titleKey(line(id: 'cpb_p_c', order: 'cpb_p', note: 'Carpool parcel')), 'Carpool parcel');
      expect(CpWalletLine.titleKey(line(id: 'refund_carpool_cpb_p', order: 'cpb_p', topup: true, note: 'Carpool parcel refunded')), 'Carpool parcel refunded');
      expect(CpWalletLine.titleKey(line(id: 'earning_carpool_cpb_p', order: 'cpb_p', topup: true, note: 'Carpool parcel earning')), 'Carpool parcel earning');
      final WalletTransactionModel back = line(id: 'cpc_p_r', order: 'cpc_p', topup: true, note: 'Carpool payment returned: parcel space no longer available');
      expect([CpWalletLine.titleKey(back), CpWalletLine.isReturned(back)], ['Carpool payment returned: parcel space no longer available', true]);
      expect(CpWalletLine.isEarning(line(order: 'cpb_p', topup: true, note: 'Carpool parcel earning')), isTrue);
    });
  });

  group('shipping requests and offers (phase 5)', () {
    const CpItemType phones = CpItemType(id: 'cpit_phone', title: 'Phones', icon: 'fa-mobile', unit: CpUnit.item, publish: true, priceLimits: {'cm': (min: 1000, max: 5000)});
    const CpItemType docs = CpItemType(id: 'cpit_docs', title: 'Documents', unit: CpUnit.kg, maxWeightKg: 20, publish: true, priceLimits: {'cm': (min: 333, max: 2000)});
    const CpItemType rice = CpItemType(id: 'cpit_rice', title: 'Rice', unit: CpUnit.bag, bagKg: 25, publish: true);
    final DateTime today = DateTime(now.year, now.month, now.day);
    DateTime day(int n, [int h = 0, int m = 0, int s = 0]) => DateTime(today.year, today.month, today.day + n, h, m, s);

    CpRequestDraft draft({
      CpPoint from = yaounde,
      CpPoint to = douala,
      int firstDay = 1,
      int lastDay = 5,
      CpItemType? type = phones,
      num? quantity = 3,
      String contents = 'Three phones in their boxes',
      num? budget,
      String receiverName = 'Joseph',
      String receiverDigits = '690 00 00 00',
    }) => CpRequestDraft(
      from: from,
      to: to,
      dateFrom: day(firstDay),
      dateTo: day(lastDay),
      type: type,
      quantity: quantity,
      contents: contents,
      budget: budget,
      receiverName: receiverName,
      receiverDigits: receiverDigits,
    );

    CpParcelRequest request({
      String id = 'cpr_req',
      String sender = 'alice',
      String status = CpRequestStatus.open,
      DateTime? dateTo,
      num quantity = 3,
      String unit = CpUnit.item,
      String region = 'cm',
      DateTime? createdAt,
    }) => CpParcelRequest(
      id: id,
      senderId: sender,
      sectionId: 'sec_cp',
      regionId: region,
      currency: 'XAF',
      from: yaounde,
      to: douala,
      dateFrom: today,
      dateTo: dateTo ?? day(5, 23, 59, 59),
      categoryId: 'cpit_phone',
      categoryTitle: 'Phones',
      unit: unit,
      quantity: quantity,
      status: status,
      createdAt: createdAt,
    );

    test('the data: a request as stored, expired once its last day is over, an offer', () {
      final CpParcelRequest r = CpParcelRequest.fromJson({
        'senderId': 'alice',
        'sectionId': 'sec_cp',
        'regionId': 'cm',
        'currency': 'xaf',
        'from': yaounde.toJson(),
        'to': douala.toJson(),
        'dateFrom': Timestamp.fromDate(today),
        'dateTo': Timestamp.fromDate(day(2, 23, 59, 59)),
        'categoryId': 'cpit_rice',
        'categoryTitle': 'Rice',
        'categoryIcon': '',
        'unit': 'Bag',
        'bagKg': 25,
        'quantity': 2,
        'contents': 'Rice',
        'receiver': {'name': 'Joseph', 'phone': '+237 690000000'},
        'budget': 0,
        'status': 'OPEN',
        'source': 'app',
      }, id: 'cpr_1');
      expect(
        [r.currency, r.categoryIcon, r.unit, r.bagKg, r.quantity, r.countUnit, r.receiverName, r.receiverPhone, r.budget, r.status],
        ['XAF', 'fa-cube', 'bag', 25, 2, 'bag', 'Joseph', '+237 690000000', null, 'open'],
      );
      expect([r.openAt(now), r.expiredAt(now), r.stateAt(now)], [true, false, 'open']);
      expect([r.openAt(day(2, 23, 59)), r.openAt(day(3)), r.expiredAt(day(3)), r.stateAt(day(3))], [true, false, true, 'expired']);
      expect(
        request(status: CpRequestStatus.accepted, dateTo: day(1)).stateAt(day(3)),
        'accepted',
        reason: 'only an open request expires',
      );
      final CpParcelOffer o = CpParcelOffer.fromJson(const {
        'requestId': 'cpr_1',
        'travellerId': 'bob',
        'rideId': 'cpr_r',
        'price': 9000,
        'currency': 'xaf',
        'note': 'At the station',
        'status': 'Pending',
      }, id: 'cpo_1');
      expect([o.id, o.requestId, o.travellerId, o.rideId, o.price, o.currency, o.note, o.isPending], ['cpo_1', 'cpr_1', 'bob', 'cpr_r', 9000, 'XAF', 'At the station', true]);
    });

    test('the region: the customer\'s own region in the section, else the section\'s region of their country; the dial code; the receiver\'s digits', () {
      String? region({List<String> user = const [], List<String> section = const ['qa_douala', 'qa_abidjan'], String iso = ''}) =>
          CpRules.requestRegion(userRegionIds: user, sectionRegionIds: section, countryIso: iso, countryOf: (id) => const {'qa_douala': 'CM', 'qa_abidjan': 'ci'}[id]);
      expect(region(user: const ['qa_lagos', 'qa_abidjan']), 'qa_abidjan');
      expect(
        region(user: const ['qa_lagos'], iso: 'cm'),
        'qa_douala',
        reason: 'by the country when no region matches',
      );
      expect(region(iso: 'CI'), 'qa_abidjan');
      expect(region(iso: 'NG'), isNull);
      expect(region(), isNull, reason: 'nothing known: not offered');
      expect(region(user: const ['qa_douala'], section: const []), isNull);
      expect([CpRules.dialCode('CM'), CpRules.dialCode('ci'), CpRules.dialCode('IN'), CpRules.dialCode(''), CpRules.dialCode(null), CpRules.dialCode('ZZ')], ['+237', '+225', '+91', '', '', '']);
      expect(
        [
          for (final String t in const ['690 00 00 00', '690-00.00(00)', '1234', '123456789012345', '69O000000', '']) CpRules.phoneDigits(t),
        ],
        ['690000000', '690000000', null, null, null, null],
      );
    });

    test('posting a request: the places, the days, the item type and its quantity, the contents, the budget in the currency, the receiver', () {
      CpProblem? p(CpRequestDraft d, {String region = 'cm', String currency = 'XAF'}) => CpRules.requestProblem(d, now: now, currency: currency, regionId: region);
      expect(p(draft()), isNull);
      expect(p(draft(), region: '')?.key, CpRules.noRegionKey);
      expect(p(draft(from: const CpPoint()))?.key, "Choose where the parcel leaves from.");
      expect(p(draft(to: const CpPoint(name: 'Douala')))?.key, "Choose where the parcel goes.");
      expect(p(draft(to: yaounde))?.key, "The two places are the same.");
      expect(p(CpRequestDraft(from: yaounde, to: douala, dateTo: day(1), type: phones, quantity: 1))?.key, "Choose the first and the last day.");
      expect(p(draft(firstDay: -1))?.key, "The first day is past.");
      expect(p(draft(firstDay: 0, lastDay: 0)), isNull, reason: 'today is fine, even after 9:00');
      expect(p(draft(firstDay: 3, lastDay: 2))?.key, "The last day is before the first day.");
      expect(p(draft(lastDay: 180)), isNull);
      expect(p(draft(lastDay: 181))?.key, "The last day must be within 6 months.");
      expect(p(draft(type: null))?.key, "Choose the item type.");
      expect(
        p(
          draft(
            type: const CpItemType(id: 'cpit_tv', title: 'TV'),
          ),
        )?.key,
        "Choose the item type.",
        reason: 'not published',
      );
      expect(p(draft(type: docs, quantity: 20)), isNull);
      expect(p(draft(type: docs, quantity: 20.5)), const CpProblem("Enter the weight: at most @max kg, to 0.1 kg.", max: 20));
      expect(p(draft(type: docs, quantity: null))?.key, "Enter the weight: at most @max kg, to 0.1 kg.");
      expect(p(draft(quantity: 51))?.key, "Enter a whole number from 1 to 50.");
      expect(p(draft(quantity: 1.5))?.key, "Enter a whole number from 1 to 50.");
      expect(p(draft(type: rice, quantity: 50)), isNull);
      expect(p(draft(contents: '  '))?.key, "Say what is in the parcel.");
      expect(p(draft(contents: 'x' * 501))?.key, "The contents are too long.");
      expect(p(draft(budget: 0))?.key, "The budget must be more than 0.");
      expect(p(draft(budget: 9000.5))?.key, "Prices in this currency are whole numbers.");
      expect(p(draft(budget: 9.999), currency: 'EUR')?.key, "A price has at most 2 decimals.");
      expect(p(draft(budget: 9000)), isNull);
      expect(p(draft(receiverName: ' '))?.key, "Enter the receiver's name.");
      expect(p(draft(receiverName: 'J' * 81))?.key, "The receiver's name is too long.");
      expect(p(draft(receiverDigits: '1234'))?.key, "Enter the receiver's phone number: 5 to 14 digits.");
    });

    test('what posting writes: the whole request, open, from the app; the window from the first day\'s start to the last day\'s end; the phone with its dial code', () {
      final Map<String, dynamic> w = CpRules.newRequest(
        id: 'cpr_1',
        d: draft(type: rice, quantity: 2, budget: 9000, contents: '  Rice  ', receiverName: ' Joseph '),
        senderId: 'alice',
        sectionId: 'sec_cp',
        regionId: 'qa_douala',
        currency: 'xaf',
        dialCode: '+237',
      );
      expect(
        w.keys,
        unorderedEquals([
          'id', 'senderId', 'sectionId', 'regionId', 'currency', 'from', 'to', 'dateFrom', 'dateTo', 'categoryId', 'categoryTitle', 'categoryIcon', //
          'unit', 'bagKg', 'quantity', 'contents', 'receiver', 'budget', 'status', 'source', 'createdAt', 'updatedAt',
        ]),
      );
      expect(
        [
          w['id'],
          w['senderId'],
          w['regionId'],
          w['currency'],
          w['categoryId'],
          w['categoryTitle'],
          w['categoryIcon'],
          w['unit'],
          w['bagKg'],
          w['quantity'],
          w['contents'],
          w['budget'],
          w['status'],
          w['source'],
        ],
        ['cpr_1', 'alice', 'qa_douala', 'XAF', 'cpit_rice', 'Rice', 'fa-cube', 'bag', 25, 2, 'Rice', 9000, 'open', 'app'],
      );
      expect(w['receiver'], {'name': 'Joseph', 'phone': '+237 690000000'});
      expect([(w['dateFrom'] as Timestamp).toDate(), (w['dateTo'] as Timestamp).toDate()], [day(1), day(5, 23, 59, 59)]);
      expect([w.containsKey('acceptedOfferId'), w.containsKey('bookingId')], [false, false], reason: 'the server\'s');
      expect(CpRules.newRequestId(now), matches(RegExp(r'^cpr_\d+_[a-z0-9]{10}$')));
      expect(CpRules.newOfferId(now), matches(RegExp(r'^cpo_\d+_[a-z0-9]{10}$')));
    });

    test('the lists: open requests newest first (one just posted on top); the days since posting; the sender closes an open request', () {
      final List<CpParcelRequest> list = CpRules.openRequests([
        request(id: 'a', createdAt: now.subtract(const Duration(days: 2))),
        request(id: 'b', createdAt: now.subtract(const Duration(hours: 1))),
        request(id: 'c', status: CpRequestStatus.cancelled, createdAt: now),
        request(id: 'd', dateTo: now.subtract(const Duration(minutes: 1)), createdAt: now),
        request(id: 'e'),
      ], now);
      expect([for (final CpParcelRequest r in list) r.id], ['e', 'b', 'a']);
      expect(
        [CpRules.daysSince(now, now), CpRules.daysSince(now.subtract(const Duration(hours: 30)), now), CpRules.daysSince(null, now), CpRules.daysSince(now.add(const Duration(hours: 1)), now)],
        [0, 1, 0, 0],
      );
      expect(CpRules.canCloseRequest(request(), uid: 'alice', now: now), isTrue);
      expect(CpRules.canCloseRequest(request(), uid: 'bob', now: now), isFalse);
      expect(CpRules.canCloseRequest(request(), uid: '', now: now), isFalse);
      expect(
        CpRules.canCloseRequest(
          request(status: CpRequestStatus.accepted),
          uid: 'alice',
          now: now,
        ),
        isFalse,
      );
      expect(
        CpRules.canCloseRequest(
          request(dateTo: now.subtract(const Duration(minutes: 1))),
          uid: 'alice',
          now: now,
        ),
        isFalse,
        reason: 'expired',
      );
      final Map<String, dynamic> w = CpRules.requestCloseWrite();
      expect(w.keys, unorderedEquals(['status', 'cancelledBy', 'updatedAt']));
      expect([w['status'], w['cancelledBy']], ['cancelled', 'sender']);
    });

    test('an offer: on an open request not one\'s own, with one of one\'s rides not departed in the section, a price for the whole parcel within the type\'s limits × the quantity', () {
      final CpParcelRequest r = request();
      final CpRide mine = ride(driver: 'bob');
      const CpSettings settings = CpSettings(parcel: CpParcelSettings(enabled: true));
      CpProblem? p({
        CpParcelRequest? req,
        String uid = 'bob',
        CpRide? withRide,
        bool noRide = false,
        num? price = 9000,
        String note = '',
        CpItemType? type = phones,
        CpSettings s = settings,
        bool approved = true,
      }) => CpRules.offerProblem(req ?? r, uid: uid, now: now, ride: noRide ? null : (withRide ?? mine), price: price, note: note, type: type, settings: s, approved: approved);
      const String noRide = "Choose one of your published rides that has not left.";
      expect(p(), isNull);
      expect(p(uid: 'alice')?.key, "This is your own request.");
      expect(p(req: request(status: CpRequestStatus.cancelled))?.key, "This request no longer takes offers.");
      expect(p(req: request(dateTo: now.subtract(const Duration(minutes: 1))))?.key, "This request no longer takes offers.");
      expect(p(s: const CpSettings())?.key, "Parcels are not offered in this section.");
      expect(p(approved: false)?.key, CpRules.notApprovedKey);
      expect(p(approved: false, s: const CpSettings(publishNeedsVerification: false, parcel: CpParcelSettings(enabled: true))), isNull);
      expect(p(noRide: true)?.key, noRide);
      expect(p(withRide: ride(driver: 'carol'))?.key, noRide);
      expect(
        p(
          withRide: ride(driver: 'bob', status: CpRideStatus.ongoing),
        )?.key,
        noRide,
      );
      expect(
        p(
          withRide: ride(driver: 'bob', at: now.subtract(const Duration(minutes: 1))),
        )?.key,
        noRide,
      );
      expect(
        p(
          withRide: ride(driver: 'bob', section: 'sec_other'),
        )?.key,
        noRide,
      );
      expect(p(price: null)?.key, "Enter your price for the whole parcel.");
      expect(p(price: 0)?.key, "Enter your price for the whole parcel.");
      expect(p(price: 9000.5)?.key, "Prices in this currency are whole numbers.");
      expect(p(price: 22000), const CpProblem("For this parcel, your price must be between @min and @max.", min: 3000, max: 15000), reason: '1000 to 5000 a phone, 3 phones');
      expect(p(price: 1000), const CpProblem("For this parcel, your price must be between @min and @max.", min: 3000, max: 15000));
      expect([p(price: 3000), p(price: 15000)], [null, null]);
      expect(p(price: 22000, type: null), isNull, reason: 'the item type not found: no limit');
      expect(
        p(price: 22000, req: request(region: 'ci')),
        isNull,
        reason: 'no limit there',
      );
      expect(p(note: 'x' * 301)?.key, "The note is too long.");

      final CpParcelRequest kg = request(quantity: 2.5, unit: CpUnit.kg);
      expect(CpRules.offerRange(r, phones), (min: 3000, max: 15000));
      expect(CpRules.offerRange(kg, docs), (min: 833, max: 5000), reason: '333 × 2.5 = 832.5, rounded up');
      expect(CpRules.offerRange(r, null), (min: null, max: null));
      expect(p(req: kg, type: docs, price: 832)?.min, 833);
      expect(
        p(req: kg, type: docs, price: 833),
        isNull,
        reason: 'the least of the range shown is allowed',
      );
      const CpItemType atLeast = CpItemType(id: 'cpit_phone', title: 'Phones', publish: true, priceLimits: {'cm': (min: 1000, max: null)});
      const CpItemType atMost = CpItemType(id: 'cpit_phone', title: 'Phones', publish: true, priceLimits: {'cm': (min: null, max: 1000)});
      expect(p(price: 2000, type: atLeast), const CpProblem("For this parcel, your price must be at least @min.", min: 3000));
      expect(p(price: 4000, type: atMost), const CpProblem("For this parcel, your price must be at most @max.", max: 3000));

      final Map<String, dynamic> w = CpRules.newOffer(id: 'cpo_1', r: r, travellerId: 'bob', rideId: mine.id, price: 9000, note: '  At the station  ');
      expect(w.keys, unorderedEquals(['id', 'requestId', 'travellerId', 'rideId', 'price', 'currency', 'note', 'status', 'source', 'createdAt', 'updatedAt']));
      expect(
        [w['id'], w['requestId'], w['travellerId'], w['rideId'], w['price'], w['currency'], w['note'], w['status'], w['source']],
        ['cpo_1', 'cpr_req', 'bob', 'cpr_1', 9000, 'XAF', 'At the station', 'pending', 'app'],
      );
      expect(w.containsKey('bookingId'), isFalse, reason: 'the server\'s');
    });

    test('the rides an offer may use, withdrawing a pending offer, the offers in the sender\'s order', () {
      final List<CpRide> rides = CpRules.offerRides(
        [
          ride(id: 'later', driver: 'bob', at: now.add(const Duration(days: 3))),
          ride(id: 'soon', driver: 'bob', at: now.add(const Duration(days: 1))),
          ride(id: 'gone', driver: 'bob', at: now.subtract(const Duration(hours: 1))),
          ride(id: 'other', driver: 'carol'),
          ride(id: 'elsewhere', driver: 'bob', section: 'sec_x'),
          ride(id: 'done', driver: 'bob', status: CpRideStatus.completed),
        ],
        request(),
        uid: 'bob',
        now: now,
      );
      expect([for (final CpRide x in rides) x.id], ['soon', 'later']);
      expect(
        CpRules.offerRides(
          [ride(driver: 'bob')],
          request(),
          uid: '',
          now: now,
        ),
        isEmpty,
      );

      const CpParcelOffer pending = CpParcelOffer(id: 'cpo_1', travellerId: 'bob', status: CpOfferStatus.pending);
      expect([CpRules.canWithdrawOffer(pending, uid: 'bob'), CpRules.canWithdrawOffer(pending, uid: 'alice'), CpRules.canWithdrawOffer(pending, uid: '')], [true, false, false]);
      for (final String s in const [CpOfferStatus.accepted, CpOfferStatus.declined, CpOfferStatus.withdrawn]) {
        expect(
          CpRules.canWithdrawOffer(
            CpParcelOffer(id: 'x', travellerId: 'bob', status: s),
            uid: 'bob',
          ),
          isFalse,
          reason: s,
        );
      }
      final Map<String, dynamic> w = CpRules.offerWithdrawWrite();
      expect(w.keys, unorderedEquals(['status', 'updatedAt']));
      expect(w['status'], 'withdrawn');

      final List<CpParcelOffer> offers = [
        const CpParcelOffer(id: 'w', price: 1, status: CpOfferStatus.withdrawn),
        CpParcelOffer(id: 'p2', price: 9000, status: CpOfferStatus.pending, createdAt: now),
        CpParcelOffer(id: 'p1', price: 9000, status: CpOfferStatus.pending, createdAt: now.subtract(const Duration(hours: 1))),
        const CpParcelOffer(id: 'cheap', price: 8000, status: CpOfferStatus.pending),
        const CpParcelOffer(id: 'acc', price: 12000, status: CpOfferStatus.accepted),
      ]..sort(CpRules.offerOrder);
      expect([for (final CpParcelOffer o in offers) o.id], ['acc', 'cheap', 'p1', 'p2', 'w']);
    });
  });
}
