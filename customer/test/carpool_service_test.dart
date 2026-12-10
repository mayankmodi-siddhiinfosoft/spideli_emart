import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/models/carpool_model.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/service/carpool_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/carpool_rules.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// Spideli Carpool for people (APP-SPEC-CARPOOL-PEOPLE-2 sections 3.2 to
/// 3.4): what CarpoolService reads and writes. Statuses only: never a
/// booking, an amount, paymentStatus or bookedSeats.
void main() {
  setUpAll(FakeFirebaseFirestore.new);

  final DateTime now = DateTime(2026, 12, 10, 9, 0);
  late FakeFirebaseFirestore db;

  Map<String, dynamic> rideDoc(String id, {String driver = 'driver_1', String status = 'published', DateTime? at, int seats = 3, int booked = 0, String section = 'sec_cp'}) => {
    'id': id,
    'driverId': driver,
    'sectionId': section,
    'regionId': 'cm',
    'currency': 'XAF',
    'from': {'name': 'Yaoundé', 'latitude': 3.848, 'longitude': 11.5021},
    'stopOvers': [],
    'to': {'name': 'Douala', 'latitude': 4.0511, 'longitude': 9.7679},
    'legs': [
      {'price': 5000},
    ],
    'pricePerSeat': 5000,
    'departureAt': Timestamp.fromDate(at ?? now.add(const Duration(days: 2))),
    'seats': seats,
    'bookedSeats': booked,
    'car': {'brand': 'Toyota', 'model': 'Corolla', 'color': 'Grey', 'plate': 'LT 123 AB'},
    'status': status,
  };

  // What the website's server writes at payment (spec 2.3).
  Map<String, dynamic> bookingDoc(String id, {String ride = 'cpr_1', String passenger = 'alice', String driver = 'driver_1', String status = 'requested', DateTime? at}) => {
    'id': id,
    'rideId': ride,
    'passengerId': passenger,
    'driverId': driver,
    'sectionId': 'sec_cp',
    'regionId': 'cm',
    'currency': 'XAF',
    'seats': 2,
    'pickup': {'name': 'Yaoundé', 'latitude': 3.848, 'longitude': 11.5021},
    'dropoff': {'name': 'Douala', 'latitude': 4.0511, 'longitude': 9.7679},
    'pickupIndex': 0,
    'dropoffIndex': 1,
    'seatPrice': 5000,
    'subTotal': 10000,
    'total': 10000,
    'commission': 1000,
    'departureAt': Timestamp.fromDate(at ?? now.add(const Duration(days: 2))),
    'status': status,
    'paymentStatus': 'paid',
    'source': 'website',
  };

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    CarpoolService.uidSource = () => 'alice';
    CarpoolService.now = () => now;
    CarpoolService.regionsSource = () => const ['cm'];
    CarpoolService.clearCaches();
    NetworkMonitor.probe = () async => true;
    TransactionGuard.reset();
  });

  Future<Map<String, dynamic>> stored(String path) async => (await db.doc(path).get()).data()!;

  /// The StateError's message of [action], null when it went through.
  Future<String?> refusal(Future<void> Function() action) async {
    try {
      await action();
      return null;
    } on StateError catch (e) {
      return e.message;
    } on CpRideException catch (e) {
      return e.key;
    }
  }

  group('reads', () {
    test('the search reads the section\'s published rides; the passenger\'s own and full ones do not match', () async {
      await db.doc('carpool_rides/cpr_1').set(rideDoc('cpr_1'));
      await db.doc('carpool_rides/cpr_own').set(rideDoc('cpr_own', driver: 'alice'));
      await db.doc('carpool_rides/cpr_full').set(rideDoc('cpr_full', booked: 3));
      await db.doc('carpool_rides/cpr_gone').set(rideDoc('cpr_gone', status: 'cancelled'));
      await db.doc('carpool_rides/cpr_food').set(rideDoc('cpr_food', section: 'sec_food'));
      final rides = await CarpoolService.rides('sec_cp');
      expect(rides.map((r) => r.id), unorderedEquals(['cpr_1', 'cpr_own', 'cpr_full']));
      expect(CarpoolService.matches(rides, const CpSearch(), sectionId: 'sec_cp').map((m) => m.ride.id), ['cpr_1']);
    });

    test('the section\'s free cancellation hours, 24 when missing', () async {
      await db.doc('sections/sec_cp').set({
        'name': 'Carpool',
        'carpoolSettings': {'freeCancelHours': 12},
      });
      expect((await CarpoolService.settings('sec_cp')).freeCancelHours, 12);
      expect((await CarpoolService.settings('sec_none')).freeCancelHours, 24);
    });

    test('My trips: the passenger\'s bookings only; the new one the website made', () async {
      await db.doc('carpool_bookings/cpb_1').set(bookingDoc('cpb_1'));
      await db.doc('carpool_bookings/cpb_bob').set(bookingDoc('cpb_bob', passenger: 'bob'));
      expect((await CarpoolService.myTrips().first).map((b) => b.id), ['cpb_1']);
      final Set<String> before = await CarpoolService.myBookingIdsOn('cpr_1');
      expect(before, {'cpb_1'});
      expect(await CarpoolService.readNewBooking('cpr_1', before), isNull);
      await db.doc('carpool_bookings/cpb_2').set(bookingDoc('cpb_2'));
      expect(await CarpoolService.readNewBooking('cpr_1', before), {'id': 'cpb_2', 'status': 'requested'});
      expect(await CarpoolService.watchNewBooking('cpr_1', before).first, {'id': 'cpb_2', 'status': 'requested'});
    });

    test('the seats went while the passenger paid: the payment given back ends the page', () async {
      Map<String, dynamic> returnedLine(String checkout, {String user = 'alice'}) => {
        'id': '${checkout}_r',
        'user_id': user,
        'order_id': checkout,
        'serviceType': 'carpool-service',
        'amount': 6000,
        'isTopUp': true,
        'note': 'Carpool payment returned: seats no longer available',
      };
      // One from an earlier day, and another passenger's: not this page's.
      await db.doc('wallet/cpc_8_r').set(returnedLine('cpc_8'));
      await db.doc('wallet/cpc_bob_r').set(returnedLine('cpc_bob', user: 'bob'));
      final Set<String> bookings = await CarpoolService.myBookingIdsOn('cpr_1');
      final Set<String> returned = await CarpoolService.myReturnedPaymentIds();
      expect(returned, {'cpc_8_r'});
      expect(await CarpoolService.readBookingOutcome('cpr_1', bookings: bookings, returned: returned), isNull);
      final Future<Map<String, dynamic>?> watched = CarpoolService.watchBookingOutcome('cpr_1', bookings: bookings, returned: returned).firstWhere((d) => d != null);
      await db.doc('wallet/cpc_9_r').set(returnedLine('cpc_9'));
      expect(await watched, {'returned': 6000.0});
      expect(await CarpoolService.readBookingOutcome('cpr_1', bookings: bookings, returned: returned), {'returned': 6000.0});
      // A booking made is the answer, whatever else came back.
      await db.doc('carpool_bookings/cpb_2').set(bookingDoc('cpb_2'));
      expect(await CarpoolService.readBookingOutcome('cpr_1', bookings: bookings, returned: returned), {'id': 'cpb_2', 'status': 'requested'});
    });

    test('a carpool line is priced in its booking\'s region; a checkout is never read', () async {
      await db.doc('carpool_bookings/cpb_1').set(bookingDoc('cpb_1'));
      final regions = await CarpoolService.walletOrderRegions([
        WalletTransactionModel(id: 'cpb_1_c', orderId: 'cpb_1', serviceType: 'carpool-service'),
        WalletTransactionModel(id: 'cpc_1_r', orderId: 'cpc_1', serviceType: 'carpool-service'),
        WalletTransactionModel(id: 'x', orderId: 'cpb_9', regionId: 'ga'),
      ]);
      expect(regions, {'cpb_1': 'cm'});
    });
  });

  group('the driver (spec 3.2)', () {
    setUp(() async {
      CarpoolService.uidSource = () => 'driver_1';
      await db.doc('carpool_rides/cpr_1').set(rideDoc('cpr_1'));
      await db.doc('carpool_bookings/cpb_1').set(bookingDoc('cpb_1'));
      await db.doc('carpool_bookings/cpb_2').set(bookingDoc('cpb_2'));
    });

    test('accept and refuse write the status and updatedAt only', () async {
      await CarpoolService.answer('cpb_1', accept: true);
      await CarpoolService.answer('cpb_2', accept: false);
      final a = await stored('carpool_bookings/cpb_1');
      final r = await stored('carpool_bookings/cpb_2');
      expect([a['status'], r['status']], ['accepted', 'refused']);
      expect(a['updatedAt'], isA<Timestamp>());
      // Everything else is the server's, untouched.
      for (final d in [a, r]) {
        expect([d['paymentStatus'], d['total'], d['commission'], d['seats']], ['paid', 10000, 1000, 2]);
      }
      expect((await stored('carpool_rides/cpr_1'))['bookedSeats'], 0);
      expect(await refusal(() => CarpoolService.answer('cpb_1', accept: false)), 'not_allowed', reason: 'already accepted');
    });

    test('never another driver\'s booking, nor after departure', () async {
      CarpoolService.uidSource = () => 'driver_2';
      expect(await refusal(() => CarpoolService.answer('cpb_1', accept: true)), 'not_allowed');
      CarpoolService.uidSource = () => 'driver_1';
      CarpoolService.now = () => now.add(const Duration(days: 3));
      expect(await refusal(() => CarpoolService.answer('cpb_1', accept: true)), 'not_allowed');
      expect(await refusal(() => CarpoolService.answer('cpb_1', accept: false)), isNull, reason: 'a request may still be refused');
    });

    test('start (from 2 hours before), finish, and the ride\'s status only', () async {
      expect(await refusal(() => CarpoolService.startRide('cpr_1')), 'not_allowed', reason: 'two days before');
      CarpoolService.now = () => now.add(const Duration(days: 2, minutes: -90));
      expect(await refusal(() => CarpoolService.finishRide('cpr_1')), 'not_allowed', reason: 'not started');
      await CarpoolService.startRide('cpr_1');
      expect((await stored('carpool_rides/cpr_1'))['status'], 'ongoing');
      await CarpoolService.finishRide('cpr_1');
      final r = await stored('carpool_rides/cpr_1');
      expect(r['status'], 'completed');
      expect(r['bookedSeats'], 0);
      expect(r.containsKey('completedBy'), isFalse);
    });

    test('cancel with a reason and the server\'s time', () async {
      expect(await refusal(() => CarpoolService.cancelRide('cpr_1', '  ')), "Say why you cancel the ride.");
      await CarpoolService.cancelRide('cpr_1', ' My car broke down ');
      final r = await stored('carpool_rides/cpr_1');
      expect([r['status'], r['cancelledBy'], r['cancelReason']], ['cancelled', 'driver', 'My car broke down']);
      expect(r['cancelledAt'], isA<Timestamp>());
      expect(await refusal(() => CarpoolService.cancelRide('cpr_1', 'again')), 'not_allowed');
    });

    test('publish: only a customer the admin approved; the ride without bookedSeats', () async {
      final draft = CpRideDraft(
        from: const CpPoint(name: 'Yaoundé', latitude: 3.848, longitude: 11.5021),
        to: const CpPoint(name: 'Douala', latitude: 4.0511, longitude: 9.7679),
        legPrices: const [5000],
        departureAt: now.add(const Duration(days: 1)),
        seats: 3,
        car: const CpCar(brand: 'Toyota', model: 'Corolla', plate: 'LT 123 AB'),
      );
      await db.doc('users/driver_1').set({'firstName': 'Paul', 'carpoolDocumentVerify': false});
      expect(await refusal(() => CarpoolService.publishRide(draft: draft, sectionId: 'sec_cp', regionId: 'cm', currency: 'XAF')), CarpoolService.notApprovedKey);
      await db.doc('users/driver_1').update({'carpoolDocumentVerify': true});
      final CpRide written = await CarpoolService.publishRide(draft: draft, sectionId: 'sec_cp', regionId: 'cm', currency: 'XAF');
      final String id = written.id;
      final r = await stored('carpool_rides/$id');
      // What the ride's page shows before its first read.
      expect([written.driverId, written.status, written.pricePerSeat, written.seats, written.departureAt], ['driver_1', 'published', 5000, 3, draft.departureAt]);
      expect([r['driverId'], r['status'], r['pricePerSeat'], r['seats']], ['driver_1', 'published', 5000, 3]);
      expect(r.containsKey('bookedSeats'), isFalse);
      expect(await refusal(() => CarpoolService.publishRide(draft: const CpRideDraft(), sectionId: 'sec_cp', regionId: 'cm', currency: 'XAF')), "Choose where the ride starts.");
    });
  });

  group('the passenger (spec 3.3)', () {
    setUp(() async {
      await db.doc('carpool_rides/cpr_1').set(rideDoc('cpr_1'));
      await db.doc('carpool_bookings/cpb_1').set(bookingDoc('cpb_1'));
    });

    test('cancels an open booking: the passenger\'s fields and the server\'s time, nothing else', () async {
      await CarpoolService.cancelBooking('cpb_1');
      final b = await stored('carpool_bookings/cpb_1');
      expect([b['status'], b['cancelledBy'], b['cancelReason']], ['cancelled', 'passenger', 'passenger']);
      expect(b['cancelledAt'], isA<Timestamp>());
      expect([b['paymentStatus'], b['total']], ['paid', 10000]);
      expect(await refusal(() => CarpoolService.cancelBooking('cpb_1')), 'not_allowed', reason: 'already cancelled');
    });

    test('never someone else\'s, nor once the ride left or is no longer published', () async {
      CarpoolService.uidSource = () => 'bob';
      expect(await refusal(() => CarpoolService.cancelBooking('cpb_1')), 'not_allowed');
      CarpoolService.uidSource = () => 'alice';
      await db.doc('carpool_rides/cpr_1').update({'status': 'ongoing'});
      expect(await refusal(() => CarpoolService.cancelBooking('cpb_1')), 'not_allowed');
      await db.doc('carpool_rides/cpr_1').update({'status': 'published'});
      CarpoolService.now = () => now.add(const Duration(days: 3));
      expect(await refusal(() => CarpoolService.cancelBooking('cpb_1')), 'not_allowed');
      expect((await stored('carpool_bookings/cpb_1'))['status'], 'requested');
    });
  });
}
