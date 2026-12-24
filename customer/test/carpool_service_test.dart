import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/carpool_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/service/carpool_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/carpool_rules.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// Spideli Carpool for people (APP-SPEC-CARPOOL-PEOPLE.md, phase 1;
/// APP-SPEC-CARPOOL-PEOPLE-2 sections 3.2 to 3.4): what CarpoolService reads
/// and writes. Statuses only: never a booking, an amount, paymentStatus or
/// bookedSeats. The profile, documents, cars, reviews, SOS and complaints.
/// Phase 3 (APP-SPEC-CARPOOL-PARCELS-3): the delivery code the traveller
/// types and the sender reads. Phase 5 (APP-SPEC-CARPOOL-PARCELS-QUISHIBA-5):
/// the item types, the parcel search, the item types offered at publishing
/// (never parcelBooked), the shipping requests and the offers.
void main() {
  setUpAll(FakeFirebaseFirestore.new);

  final DateTime now = DateTime(2026, 12, 10, 9, 0);
  late FakeFirebaseFirestore db;

  const Map<String, dynamic> yaounde = {'name': 'Yaoundé', 'address': 'Yaoundé, Cameroon', 'latitude': 3.848, 'longitude': 11.5021};
  const Map<String, dynamic> douala = {'name': 'Douala', 'address': 'Douala, Cameroon', 'latitude': 4.0511, 'longitude': 9.7679};

  Map<String, dynamic> rideDoc(String id, {String driver = 'driver_1', String status = 'published', DateTime? at, int seats = 3, int booked = 0, String section = 'sec_cp', bool womenOnly = false}) =>
      {
        'id': id,
        'driverId': driver,
        'sectionId': section,
        'regionId': 'cm',
        'currency': 'XAF',
        'from': yaounde,
        'stopOvers': [],
        'to': douala,
        'legs': [
          {'from': yaounde, 'to': douala, 'distanceKm': 240, 'price': 5000},
        ],
        'pricePerSeat': 5000,
        'distanceKm': 240,
        'durationMin': 230,
        'departureAt': Timestamp.fromDate(at ?? now.add(const Duration(days: 2))),
        'totalSeats': seats,
        'bookedSeats': booked,
        'womenOnly': womenOnly,
        'luggage': 1,
        'notes': '',
        'vehicleId': 'cpv_1',
        'vehicle': {'makeName': 'Toyota', 'modelName': 'Corolla', 'plateNumber': 'LT 123 AB', 'color': 'Grey', 'seats': 5},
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
    CarpoolService.routeSource = (_) async => null;
    CarpoolService.uploader = (File f, String path) async => 'https://storage.test/$path';
    CarpoolService.positionSource = () async => (latitude: 3.9, longitude: 11.5);
    // No geocoder (client point 68).
    CarpoolService.countrySource = (_, _) async => null;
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

  const CpVehicle corolla = CpVehicle(id: 'cpv_1', userId: 'driver_1', vehicleTypeId: 'vt_car', makeName: 'Toyota', modelName: 'Corolla', plateNumber: 'LT 123 AB', color: 'Grey', seats: 5);

  /// A square zone of ±[d] degrees around [lat], [lng] serving [regionIds].
  Map<String, dynamic> zoneDoc(String name, double lat, double lng, List<String> regionIds, {double d = 0.3}) => {
    'name': name,
    'publish': true,
    'regionIds': regionIds,
    'latitude': lat,
    'longitude': lng,
    'area': [GeoPoint(lat - d, lng - d), GeoPoint(lat - d, lng + d), GeoPoint(lat + d, lng + d), GeoPoint(lat + d, lng - d)],
  };

  /// The regions and zones of the test in RegionService, emptied after it.
  Future<void> loadRegions() async {
    await RegionService.ensureLoaded(force: true);
    addTearDown(() async {
      FireStoreUtils.fireStore = FakeFirebaseFirestore();
      await RegionService.ensureLoaded(force: true);
    });
  }

  /// The service finds a ride's region from its start (client point 68):
  /// Cameroun ('cm', XAF) served around Yaoundé, where the rides start.
  Future<void> seedRideRegion() async {
    await db.doc('regions/cm').set({'name': 'Cameroun', 'countryCode': 'CM', 'currencyId': 'xaf', 'publish': true});
    await db.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'symbol': 'FCFA', 'decimal_degits': 0, 'isActive': true});
    await db.doc('zone/z_cm').set(zoneDoc('Yaounde', 3.848, 11.5021, ['cm']));
    await loadRegions();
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

    test('the section\'s ride settings, the defaults when missing', () async {
      await db.doc('sections/sec_cp').set({
        'name': 'Carpool',
        'carpoolSettings': {'freeCancelHours': 12, 'searchRadiusKm': 40, 'bookingNeedsVerification': true},
      });
      final CpSettings s = await CarpoolService.settings('sec_cp');
      expect([s.freeCancelHours, s.searchRadiusKm, s.bookingNeedsVerification, s.priceVariationPercent], [12, 40, true, 30]);
      expect((await CarpoolService.settings('sec_none')).freeCancelHours, 24);
    });

    test('the search: within the section\'s radius; women-only rides hidden from men', () async {
      await db.doc('carpool_rides/cpr_1').set(rideDoc('cpr_1'));
      await db.doc('carpool_rides/cpr_w').set(rideDoc('cpr_w', womenOnly: true));
      final rides = await CarpoolService.rides('sec_cp');
      const CpSearch obala = CpSearch(from: CpPoint(name: 'Obala', latitude: 4.1667, longitude: 11.5333));
      expect(CarpoolService.matches(rides, obala, sectionId: 'sec_cp'), isEmpty, reason: '35 km, 10 km radius');
      expect(CarpoolService.matches(rides, obala, sectionId: 'sec_cp', settings: const CpSettings(searchRadiusKm: 40)).length, 2);
      expect(CarpoolService.matches(rides, const CpSearch(), sectionId: 'sec_cp', gender: 'male').map((m) => m.ride.id), ['cpr_1']);
      expect(CarpoolService.matches(rides, const CpSearch(), sectionId: 'sec_cp', gender: 'female').length, 2);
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

    test('publish: only as the section allows (approved documents, hours between rides, the price range); the ride without bookedSeats', () async {
      CpRideDraft draft({List<num?> prices = const [5000], DateTime? at, int seats = 3}) => CpRideDraft(
        from: CpPoint.fromJson(yaounde),
        to: CpPoint.fromJson(douala),
        legPrices: prices,
        legDistancesKm: const [240],
        durationMin: 230,
        departureAt: at ?? now.add(const Duration(days: 1)),
        totalSeats: seats,
        vehicle: corolla,
        luggage: 2,
        womenOnly: false,
      );
      Future<CpRide> publish(CpRideDraft d) => CarpoolService.publishRide(draft: d, sectionId: 'sec_cp');
      await seedRideRegion();
      await db.doc('users/driver_1').set({'firstName': 'Paul', 'carpoolDocumentVerify': false});
      await db.doc('carpool_vehicle_types/vt_car').set({'name': 'Car', 'active': true, 'pricePerKm': 20});
      expect(await refusal(() => publish(draft())), CarpoolService.notApprovedKey);
      await db.doc('sections/sec_cp').set({
        'carpoolSettings': {'publishNeedsVerification': false},
      });
      expect(await refusal(() => publish(draft(prices: const [9000]))), "The price of part @n must be between @min and @max.", reason: 'suggested 4800: 3360 to 6240');
      // The car's type turned off (phase 6 2.1): no suggested price, so no
      // range either; the form shows none (on the AVD, 14 Dec 2026, the
      // service still held the price to the hidden type's range).
      await db.doc('carpool_vehicle_types/vt_car').update({'active': false});
      expect(await CarpoolService.vehicleType('vt_car'), isNull);
      expect(await refusal(() => publish(draft(prices: const [9000], at: now.add(const Duration(days: 9))))), isNull);
      await db.doc('carpool_vehicle_types/vt_car').update({'active': true});
      final CpRide written = await publish(draft());
      final String id = written.id;
      final r = await stored('carpool_rides/$id');
      // What the ride's page shows before its first read.
      expect([written.driverId, written.status, written.pricePerSeat, written.totalSeats, written.departureAt], ['driver_1', 'published', 5000, 3, draft().departureAt]);
      expect(
        [r['driverId'], r['status'], r['pricePerSeat'], r['totalSeats'], r['distanceKm'], r['durationMin'], r['luggage'], r['vehicleId']],
        ['driver_1', 'published', 5000, 3, 240, 230, 2, 'cpv_1'],
      );
      expect(r['vehicle'], {'makeName': 'Toyota', 'modelName': 'Corolla', 'plateNumber': 'LT 123 AB', 'color': 'Grey', 'seats': 5});
      expect((r['legs'] as List).single, {'from': yaounde, 'to': douala, 'distanceKm': 240, 'price': 5000});
      expect(r.containsKey('bookedSeats'), isFalse);
      expect(
        await refusal(() => publish(draft(at: now.add(const Duration(days: 1, minutes: 90))))),
        "Leave at least @n hours between the departures of two of your rides.",
        reason: '90 minutes after the first one',
      );
      expect(await refusal(() => publish(draft(at: now.add(const Duration(days: 1, hours: 3))))), isNull);
      expect(await refusal(() => publish(const CpRideDraft())), "Choose where the ride starts.");
      expect(await refusal(() => publish(draft(seats: 5))), "This car takes at most @n passengers.");
    });
  });

  group('the carpool profile, documents and cars (phase 1 2.3, 2.4)', () {
    setUp(() async {
      await db.doc('users/alice').set({'firstName': 'Alice', 'profilePictureURL': 'https://p', 'wallet_amount': 0});
    });

    test('the profile: bio, preference codes and gender saved on the user', () async {
      await CarpoolService.saveProfile(bio: ' I like quiet rides ', preferences: const {'chattiness': 'quiet', 'music': 'nope'}, gender: 'female');
      final u = await stored('users/alice');
      expect(
        [u['carpoolBio'], u['carpoolPreferences'], u['gender']],
        [
          'I like quiet rides',
          {'chattiness': 'quiet'},
          'female',
        ],
      );
      final CpProfile me = await CarpoolService.profile('alice');
      expect(
        [me.firstName, me.bio, me.gender, me.preferences],
        [
          'Alice',
          'I like quiet rides',
          'female',
          {'chattiness': 'quiet'},
        ],
      );
      expect(await refusal(() => CarpoolService.saveProfile(bio: 'x' * 501, preferences: const {}, gender: '')), "The bio is too long.");
    });

    test('the carpool documents: enabled ones of the type; sending one puts the user pending, its photos in their own folder', () async {
      await db.doc('documents/licence').set({'title': 'Driving licence', 'type': 'carpool', 'enable': true, 'frontSide': true, 'backSide': true});
      await db.doc('documents/old').set({'title': 'Old', 'type': 'carpool', 'enable': false});
      await db.doc('documents/kbis').set({'title': 'Kbis', 'type': 'driver', 'enable': true});
      final types = await CarpoolService.docTypes();
      expect(types.map((t) => t.id), ['licence']);
      final File f = File('front.jpg');
      expect(await refusal(() => CarpoolService.sendDocument(types.single, front: f)), "Add the back of the document.");
      await CarpoolService.sendDocument(types.single, front: f, back: File('back.png'));
      final dv = await stored('documents_verify/alice');
      expect(dv['id'], 'alice');
      expect(dv['type'], 'customer');
      final entry = (dv['documents'] as List).single as Map;
      expect(entry['documentId'], 'licence');
      expect(entry['status'], 'uploaded');
      expect(entry['frontImage'], startsWith('https://storage.test/carpool_documents/alice/licence_front_'));
      expect(entry['backImage'], endsWith('.png'));
      expect((await stored('users/alice'))['carpoolDocumentVerify'], isFalse);
      expect((await CarpoolService.watchMyDocs().first)['licence']!.status, 'uploaded');
      // Refused by the admin, then sent again: replaced where it was.
      await db.doc('documents_verify/alice').update({
        'documents': [
          {...entry, 'status': 'rejected', 'rejectReason': 'Blurred'},
        ],
      });
      await CarpoolService.sendDocument(types.single, front: f, back: f);
      final again = ((await stored('documents_verify/alice'))['documents'] as List).single as Map;
      expect([again['status'], again.containsKey('rejectReason')], ['uploaded', false]);
    });

    test('the cars: added with their photos in the owner\'s folder, changed, removed (the carpool catalogue, phase 6 2.1)', () async {
      await db.doc('carpool_vehicle_brands/mk_1').set({'name': 'Toyota', 'active': true});
      await db.doc('carpool_vehicle_brands/mk_2').set({'name': 'Lada', 'active': false});
      await db.doc('carpool_vehicle_models/md_1').set({'name': 'Corolla', 'brandId': 'mk_1', 'brandName': 'Toyota', 'active': true});
      await db.doc('carpool_vehicle_models/md_2').set({'name': 'Yaris', 'brandId': 'mk_1', 'brandName': 'Toyota', 'active': false});
      await db.doc('carpool_vehicle_types/vt_car').set({'name': 'Car', 'active': true, 'pricePerKm': 20, 'order': 2});
      await db.doc('carpool_vehicle_types/vt_bus').set({'name': 'Bus', 'active': true, 'pricePerKm': 30, 'order': 1});
      await db.doc('carpool_vehicle_types/vt_off').set({'name': 'Old', 'active': false, 'pricePerKm': 9});
      expect((await CarpoolService.carMakes()).map((m) => m.name), ['Toyota'], reason: 'active brands only');
      expect((await CarpoolService.carModels(makeId: 'mk_1')).map((m) => m.name), ['Corolla'], reason: 'active models of the brand only');
      expect(await CarpoolService.carModels(makeId: 'mk_9'), isEmpty);
      final types = await CarpoolService.vehicleTypes();
      expect(types.map((t) => t.id), ['vt_bus', 'vt_car'], reason: 'active ones by order');
      expect(types.first.pricePerKm, 30);
      expect((await CarpoolService.vehicleType('vt_car'))!.pricePerKm, 20);
      expect(await CarpoolService.vehicleType('qa_old_vehicle_type_id'), isNull, reason: 'a car from before the catalogue keeps its old id');

      final CpVehicle car = await CarpoolService.saveVehicle(
        const CpVehicle(id: '', vehicleTypeId: 'vt_car', makeId: 'mk_1', makeName: 'Toyota', modelId: 'md_1', modelName: 'Corolla', plateNumber: 'lt 1 ab', color: 'Grey', seats: 5),
        newPhotos: [File('a.jpg')],
      );
      final v = await stored('carpool_vehicles/${car.id}');
      expect([v['userId'], v['plateNumber'], v['seats'], v['makeName']], ['alice', 'LT 1 AB', 5, 'Toyota']);
      expect((v['photos'] as List).single, startsWith('https://storage.test/carpool_vehicles/alice/${car.id}_'));
      expect(v['createdAt'], isA<Timestamp>());
      expect((await CarpoolService.myVehicles()).single.id, car.id);
      await CarpoolService.saveVehicle(CpVehicle.fromJson(v, id: car.id).copyWith(color: 'Blue'));
      final changed = await stored('carpool_vehicles/${car.id}');
      expect([changed['color'], changed['createdAt']], ['Blue', v['createdAt']]);
      expect(await refusal(() => CarpoolService.saveVehicle(const CpVehicle(id: '', makeName: 'Toyota'))), "Choose the vehicle type.");
      // No vehicle type on live (phase 6 2.1): the car saves without one.
      final CpVehicle untyped = await CarpoolService.saveVehicle(
        const CpVehicle(id: '', makeId: 'mk_1', makeName: 'Toyota', modelId: 'md_1', modelName: 'Corolla', plateNumber: 'LT 2 AB', color: 'Red', seats: 5),
        newPhotos: [File('b.jpg')],
        typesAvailable: false,
      );
      expect((await stored('carpool_vehicles/${untyped.id}'))['vehicleTypeId'], '');
      await CarpoolService.deleteVehicle(untyped.id);
      // Another customer's car is never changed.
      CarpoolService.uidSource = () => 'bob';
      expect(await refusal(() => CarpoolService.saveVehicle(CpVehicle.fromJson(v, id: car.id))), 'not_allowed');
      CarpoolService.uidSource = () => 'alice';
      await CarpoolService.deleteVehicle(car.id);
      expect((await db.doc('carpool_vehicles/${car.id}').get()).exists, isFalse);
    });

    test('Verify Booking: approved documents when the section asks for them', () async {
      expect(await CarpoolService.bookingProblem('sec_cp'), isNull);
      await db.doc('sections/sec_cp').set({
        'carpoolSettings': {'bookingNeedsVerification': true},
      });
      expect(await CarpoolService.bookingProblem('sec_cp'), CarpoolService.notApprovedKey);
      await db.doc('users/alice').update({'carpoolDocumentVerify': true});
      expect(await CarpoolService.bookingProblem('sec_cp'), isNull);
    });

    test('the route: Google\'s when it answers, else estimated from the straight lines', () async {
      final List<CpPoint> points = [CpPoint.fromJson(yaounde), CpPoint.fromJson(douala)];
      final CpRouteInfo estimated = await CarpoolService.measureRoute(points);
      expect(estimated.measured, isFalse);
      expect(estimated.legKm.single, closeTo(CpRules.distanceKm(points[0], points[1]) * 1.3, 0.06));
      CarpoolService.routeSource = (_) async => const CpRouteInfo(legKm: [243.5], durationMin: 236, measured: true);
      final CpRouteInfo measured = await CarpoolService.measureRoute(points);
      expect(
        [measured.measured, measured.legKm, measured.durationMin],
        [
          true,
          [243.5],
          236,
        ],
      );
      CarpoolService.routeSource = (_) async => throw const SocketException('offline');
      expect((await CarpoolService.measureRoute(points)).measured, isFalse);
    });
  });

  group('reviews, SOS and complaints (phase 1 2.7, 3.7)', () {
    setUp(() async {
      await db.doc('users/alice').set({'firstName': 'Alice'});
      await db.doc('users/driver_1').set({'firstName': 'Eric', 'carpoolReviewSum': 9, 'carpoolReviewCount': 2});
      await db.doc('carpool_rides/cpr_1').set(rideDoc('cpr_1'));
      await db.doc('carpool_bookings/cpb_1').set(bookingDoc('cpb_1', status: 'accepted'));
    });

    test('rate the driver once the ride is completed: the review and the rating in one write, once', () async {
      final CpBooking b = CpBooking.fromJson(await stored('carpool_bookings/cpb_1'), id: 'cpb_1');
      expect(await refusal(() => CarpoolService.submitReview(b, rating: 5)), 'not_allowed', reason: 'the ride is not completed');
      await db.doc('carpool_rides/cpr_1').update({'status': 'completed'});
      expect(await CarpoolService.hasReviewed('cpb_1'), isFalse);
      await CarpoolService.submitReview(b, rating: 4, comment: ' Smooth ');
      final r = await stored('carpool_reviews/cpb_1_alice');
      expect([r['fromId'], r['toId'], r['rating'], r['comment'], r['rideId'], r['bookingId']], ['alice', 'driver_1', 4, 'Smooth', 'cpr_1', 'cpb_1']);
      final d = await stored('users/driver_1');
      expect([d['carpoolReviewSum'], d['carpoolReviewCount'], d['carpoolReviewLast']], [13, 3, 'cpb_1_alice']);
      expect(await CarpoolService.hasReviewed('cpb_1'), isTrue);
      expect(await refusal(() => CarpoolService.submitReview(b, rating: 1)), 'not_allowed', reason: 'once per booking and person');
      // The driver rates the passenger.
      CarpoolService.uidSource = () => 'driver_1';
      await CarpoolService.submitReview(b, rating: 5);
      expect((await stored('users/alice'))['carpoolReviewCount'], 1);
      expect(await refusal(() => CarpoolService.submitReview(b, rating: 0)), "Choose from 1 to 5 stars.");
    });

    test('an SOS and a complaint carry the ride\'s id', () async {
      final CpRide ride = CpRide.fromJson(await stored('carpool_rides/cpr_1'), id: 'cpr_1');
      expect(await CarpoolService.sosSent('cpr_1'), isFalse);
      await CarpoolService.sendSos(ride, bookingId: 'cpb_1');
      final sos = (await db.collection('SOS').get()).docs.single.data();
      expect([sos['rideId'], sos['orderId'], sos['bookingId'], sos['userId'], sos['status'], sos['serviceType']], ['cpr_1', 'cpr_1', 'cpb_1', 'alice', 'Initiated', 'carpool-service']);
      expect(sos['latLong'], {'latitude': 3.9, 'longitude': 11.5});
      expect(await CarpoolService.sosSent('cpr_1'), isTrue);

      final CpBooking b = CpBooking.fromJson(await stored('carpool_bookings/cpb_1'), id: 'cpb_1');
      expect(await refusal(() => CarpoolService.sendComplaint(b, title: ' ', description: 'x')), "Give the complaint a title.");
      await CarpoolService.sendComplaint(b, title: 'Late', description: 'One hour late');
      final c = (await db.collection('complaints').get()).docs.single.data();
      expect(
        [c['rideId'], c['orderId'], c['bookingId'], c['customerId'], c['customerName'], c['driverId'], c['driverName'], c['status'], c['title']],
        ['cpr_1', 'cpr_1', 'cpb_1', 'alice', 'Alice', 'driver_1', 'Eric', 'Initiated', 'Late'],
      );
      expect(await CarpoolService.complaintSent('cpb_1'), isTrue);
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

  // The admin's item types (phase 5 2.1): documents per kg, phones per item
  // (limits per unit in cm), a TV type not published.
  Future<void> seedTypes() async {
    await db.doc('carpool_item_types/cpit_docs').set({
      'title': 'Documents',
      'icon': 'fa-file-text',
      'unit': 'kg',
      'maxWeightKg': 20,
      'publish': true,
      'order': 1,
      'priceLimits': {
        'cm': {'min': 500, 'max': 2000},
      },
    });
    await db.doc('carpool_item_types/cpit_phone').set({
      'title': 'Phones',
      'icon': 'fa-mobile',
      'unit': 'item',
      'publish': true,
      'order': 2,
      'priceLimits': {
        'cm': {'min': 1000, 'max': 5000},
        'qa_douala': {'min': 1000, 'max': 5000},
      },
    });
    await db.doc('carpool_item_types/cpit_tv').set({'title': 'TV', 'unit': 'item', 'publish': false});
  }

  group('parcels (phases 3 and 5)', () {
    const Map<String, dynamic> parcelOn = {'enabled': true, 'commissionType': 'percentage', 'commission': 10};
    Map<String, dynamic> parcelDoc(String id, {String status = 'accepted', String driver = 'driver_1', String sender = 'alice', String entered = '', int attempts = 0, bool locked = false}) => {
      ...bookingDoc(id, status: status, passenger: sender, driver: driver),
      'kind': 'parcel',
      'seats': null,
      'categoryId': 'cpit_docs',
      'categoryTitle': 'Documents',
      'unit': 'kg',
      'quantity': 4,
      'unitPrice': 1000,
      'total': 4000,
      'commission': 400,
      'contents': 'Two books',
      'receiver': {'name': 'Joseph', 'phone': '+237690000000'},
      'deliveryCodeEntered': entered,
      'deliveryCodeAttempts': attempts,
      'deliveryCodeLocked': locked,
    };

    test('the search: rides carrying the item type with the quantity left, within the type\'s limits, priced per unit', () async {
      await seedTypes();
      await db.doc('sections/sec_cp').set({
        'carpoolSettings': {'parcel': parcelOn},
      });
      await db.doc('carpool_rides/cpr_p').set({
        ...rideDoc('cpr_p'),
        'parcelOffers': [
          {'categoryId': 'cpit_docs', 'price': 1000, 'quantity': 30},
          {'categoryId': 'cpit_phone', 'price': 2000, 'quantity': 3},
        ],
        'parcelBooked': {'cpit_docs': 26},
      });
      await db.doc('carpool_rides/cpr_cheap').set({
        ...rideDoc('cpr_cheap'),
        'parcelOffers': [
          {'categoryId': 'cpit_docs', 'price': 100, 'quantity': 30},
        ],
      });
      await db.doc('carpool_rides/cpr_seats').set(rideDoc('cpr_seats'));
      final rides = await CarpoolService.rides('sec_cp');
      final CpSettings s = await CarpoolService.settings('sec_cp');
      final Map<String, CpItemType> types = await CarpoolService.itemTypes();
      List<String> found(CpSearch search, {CpSettings? settings}) =>
          CarpoolService.matches(rides, search, sectionId: 'sec_cp', settings: settings ?? s, itemTypes: types).map((m) => m.ride.id).toList();
      expect(found(const CpSearch(parcel: true, itemTypeId: 'cpit_docs', quantity: 4)), ['cpr_p'], reason: 'below 500 a kg: not offered');
      final CpMatch m = CarpoolService.matches(
        rides,
        const CpSearch(parcel: true, itemTypeId: 'cpit_docs', quantity: 4),
        sectionId: 'sec_cp',
        settings: s,
        itemTypes: types,
      ).single;
      expect(m.parcelPrice(m.ride.lineOf('cpit_docs')!, 4), 4000);
      expect(found(const CpSearch(parcel: true, itemTypeId: 'cpit_docs', quantity: 5)), isEmpty, reason: '4 kg left');
      expect(found(const CpSearch(parcel: true, itemTypeId: 'cpit_phone', quantity: 3)), ['cpr_p']);
      expect(found(const CpSearch(parcel: true)), ['cpr_p'], reason: 'any item type');
      expect(found(const CpSearch(parcel: true), settings: const CpSettings()), isEmpty, reason: 'parcels off in the section');
      expect(
        CarpoolService.matches(rides, const CpSearch(), sectionId: 'sec_cp', settings: s).length,
        3,
        reason: 'the seat search is unchanged',
      );
    });

    test('publish with item types: parcelOffers written, never parcelBooked; refused outside the type\'s limits or with parcels off', () async {
      CpRideDraft draft(List<CpParcelLine> lines) => CpRideDraft(
        from: CpPoint.fromJson(yaounde),
        to: CpPoint.fromJson(douala),
        legPrices: const [5000],
        legDistancesKm: const [240],
        durationMin: 230,
        departureAt: now.add(const Duration(days: 1)),
        totalSeats: 3,
        vehicle: corolla,
        parcelOffers: lines,
      );
      Future<CpRide> publish(CpRideDraft d) => CarpoolService.publishRide(draft: d, sectionId: 'sec_cp');
      await seedRideRegion();
      await seedTypes();
      await db.doc('users/driver_1').set({'firstName': 'Paul', 'carpoolDocumentVerify': true});
      await db.doc('vehicle_type/vt_car').set({'name': 'Car', 'sectionId': 'sec_cp', 'isActive': true, 'delivery_charges_per_km': 20});
      CarpoolService.uidSource = () => 'driver_1';
      await db.doc('sections/sec_cp').set({'carpoolSettings': <String, dynamic>{}});
      const CpParcelLine docs = CpParcelLine(categoryId: 'cpit_docs', price: 1000, quantity: 30);
      expect(await refusal(() => publish(draft(const [docs]))), "Parcels are not offered in this section.");
      await db.doc('sections/sec_cp').set({
        'carpoolSettings': {'parcel': parcelOn},
      });
      CarpoolService.clearCaches();
      expect(await refusal(() => publish(draft(const [CpParcelLine(categoryId: 'cpit_phone', price: 22000, quantity: 1)]))), "@name: the price must be between @min and @max.");
      expect(await refusal(() => publish(draft(const [CpParcelLine(categoryId: 'cpit_tv', price: 100, quantity: 1)]))), "An item type you chose is no longer offered.");
      final CpRide written = await publish(draft(const [docs, CpParcelLine(categoryId: 'cpit_phone', price: 2000, quantity: 3)]));
      final r = await stored('carpool_rides/${written.id}');
      expect(r['parcelOffers'], [
        {'categoryId': 'cpit_docs', 'price': 1000, 'quantity': 30},
        {'categoryId': 'cpit_phone', 'price': 2000, 'quantity': 3},
      ]);
      expect([r.containsKey('parcelBooked'), r.containsKey('parcelSpace'), r.containsKey('bookedKg')], [false, false, false]);
      expect([written.leftOf('cpit_docs'), written.leftOf('cpit_phone')], [30, 3]);
    });

    test('the traveller types the delivery code: 6 digits on an accepted parcel, then not while it is checked', () async {
      CarpoolService.uidSource = () => 'driver_1';
      await db.doc('carpool_bookings/cpb_p').set(parcelDoc('cpb_p'));
      expect(await refusal(() => CarpoolService.enterDeliveryCode('cpb_p', '48291')), "The delivery code has 6 digits.");
      expect(await refusal(() => CarpoolService.enterDeliveryCode('cpb_p', ' 482913 ')), isNull);
      final b = await stored('carpool_bookings/cpb_p');
      expect(b['deliveryCodeEntered'], '482913');
      expect(b['updatedAt'], isNotNull);
      expect([b['status'], b['paymentStatus'], b['total'], b['deliveryCodeAttempts'], b['deliveryCodeLocked']], ['accepted', 'paid', 4000, 0, false]);
      expect(await refusal(() => CarpoolService.enterDeliveryCode('cpb_p', '111111')), 'not_allowed', reason: 'the server checks the first one');
      // The server found it wrong: it clears it and counts the try.
      await db.doc('carpool_bookings/cpb_p').update({'deliveryCodeEntered': '', 'deliveryCodeAttempts': 1});
      expect(await refusal(() => CarpoolService.enterDeliveryCode('cpb_p', '111111')), isNull);
    });

    test('never on a locked, requested or seat booking, nor someone else\'s', () async {
      await db.doc('carpool_bookings/cpb_locked').set(parcelDoc('cpb_locked', attempts: 5, locked: true));
      await db.doc('carpool_bookings/cpb_req').set(parcelDoc('cpb_req', status: 'requested'));
      await db.doc('carpool_bookings/cpb_seat').set(bookingDoc('cpb_seat', status: 'accepted'));
      await db.doc('carpool_bookings/cpb_other').set(parcelDoc('cpb_other', driver: 'driver_2'));
      CarpoolService.uidSource = () => 'driver_1';
      for (final String id in ['cpb_locked', 'cpb_req', 'cpb_seat', 'cpb_other']) {
        expect(await refusal(() => CarpoolService.enterDeliveryCode(id, '482913')), 'not_allowed', reason: id);
      }
      CarpoolService.uidSource = () => 'alice';
      await db.doc('carpool_bookings/cpb_mine').set(parcelDoc('cpb_mine'));
      expect(await refusal(() => CarpoolService.enterDeliveryCode('cpb_mine', '482913')), 'not_allowed', reason: 'the sender never types it');
      expect((await stored('carpool_bookings/cpb_mine'))['deliveryCodeEntered'], '');
    });

    test('accept and refuse a parcel write its status only', () async {
      CarpoolService.uidSource = () => 'driver_1';
      await db.doc('carpool_rides/cpr_1').set({
        ...rideDoc('cpr_1'),
        'parcelOffers': [
          {'categoryId': 'cpit_docs', 'price': 1000, 'quantity': 30},
        ],
        'parcelBooked': {'cpit_docs': 8},
      });
      await db.doc('carpool_bookings/cpb_p1').set(parcelDoc('cpb_p1', status: 'requested'));
      await db.doc('carpool_bookings/cpb_p2').set(parcelDoc('cpb_p2', status: 'requested'));
      await CarpoolService.answer('cpb_p1', accept: true);
      await CarpoolService.answer('cpb_p2', accept: false);
      expect([(await stored('carpool_bookings/cpb_p1'))['status'], (await stored('carpool_bookings/cpb_p2'))['status']], ['accepted', 'refused']);
      expect((await stored('carpool_rides/cpr_1'))['parcelBooked'], {'cpit_docs': 8}, reason: 'the server gives the room back');
    });

    test('the sender reads the delivery code; nothing while there is none', () async {
      expect(await CarpoolService.watchParcelCode('cpb_p').first, isNull);
      await db.doc('carpool_parcel_codes/cpb_p').set({'code': '482913', 'bookingId': 'cpb_p', 'senderId': 'alice', 'rideId': 'cpr_1'});
      expect(await CarpoolService.watchParcelCode('cpb_p').first, '482913');
      CarpoolService.uidSource = () => '';
      expect(await CarpoolService.watchParcelCode('cpb_p').first, isNull, reason: 'signed out');
    });
  });
  group('item types, shipping requests and offers (phase 5)', () {
    // Douala's region in Cameroon with its currency; Abidjan's without one.
    Future<void> seedRegions() async {
      await db.doc('regions/qa_douala').set({'name': 'Douala', 'countryCode': 'CM', 'currencyId': 'xaf', 'publish': true});
      await db.doc('regions/qa_abidjan').set({'name': 'Abidjan', 'countryCode': 'CI', 'publish': true});
      await db.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'symbol': 'FCFA', 'decimal_degits': 0, 'isActive': true});
      await RegionService.ensureLoaded(force: true);
    }

    Future<void> seedSection({bool parcels = true}) => db.doc('sections/sec_cp').set({
      'regionIds': ['qa_douala', 'qa_abidjan'],
      'carpoolSettings': {
        'parcel': {'enabled': parcels},
      },
    });

    CpRequestDraft draft({String typeId = 'cpit_phone', num quantity = 3}) => CpRequestDraft(
      from: CpPoint.fromJson(yaounde),
      to: CpPoint.fromJson(douala),
      dateFrom: DateTime(2026, 12, 11),
      dateTo: DateTime(2026, 12, 15),
      // As the form had it: the service reads the type again.
      type: CpItemType(id: typeId, publish: true),
      quantity: quantity,
      contents: 'Three phones',
      receiverName: 'Joseph',
      receiverDigits: '690 00 00 00',
    );

    // A request as stored (phase 5 2.5).
    Map<String, dynamic> req(String id, {String sender = 'bob', String region = 'qa_douala', String status = 'open', DateTime? created, DateTime? dateTo}) => {
      'id': id,
      'senderId': sender,
      'sectionId': 'sec_cp',
      'regionId': region,
      'currency': 'XAF',
      'from': yaounde,
      'to': douala,
      'dateFrom': Timestamp.fromDate(DateTime(2026, 12, 10)),
      'dateTo': Timestamp.fromDate(dateTo ?? DateTime(2026, 12, 15, 23, 59, 59)),
      'categoryId': 'cpit_phone',
      'categoryTitle': 'Phones',
      'categoryIcon': 'fa-mobile',
      'unit': 'item',
      'quantity': 3,
      'contents': 'Three phones',
      'receiver': {'name': 'Joseph', 'phone': '+237 690000000'},
      'status': status,
      'source': 'app',
      'createdAt': Timestamp.fromDate(created ?? now.subtract(const Duration(hours: 1))),
    };

    test('the item types: read once per run, again when fresh', () async {
      await seedTypes();
      final Map<String, CpItemType> types = await CarpoolService.itemTypes();
      expect(types.keys, unorderedEquals(['cpit_docs', 'cpit_phone', 'cpit_tv']));
      expect([types['cpit_phone']!.limitsFor('cm'), types['cpit_docs']!.maxWeightKg, types['cpit_tv']!.publish], [(min: 1000, max: 5000), 20, false]);
      await db.doc('carpool_item_types/cpit_rice').set({'title': 'Rice', 'unit': 'bag', 'bagKg': 25, 'publish': true});
      expect((await CarpoolService.itemTypes()).containsKey('cpit_rice'), isFalse, reason: 'read once per run');
      expect((await CarpoolService.itemTypes(fresh: true))['cpit_rice']?.bagKg, 25);
    });

    test('the region of a request: the customer\'s own in the section, else by their country; with its currency, name and dial code', () async {
      await seedRegions();
      await seedSection();
      final CpSettings s = await CarpoolService.settings('sec_cp');
      expect(s.regionIds, ['qa_douala', 'qa_abidjan']);
      await db.doc('users/alice').set({
        'regionIds': ['qa_douala'],
      });
      expect(await CarpoolService.requestRegion(s), (regionId: 'qa_douala', currency: 'XAF', name: 'Douala', dialCode: '+237'));
      await db.doc('users/alice').set({'regionIds': <String>[], 'countryISOCode': 'cm'});
      expect((await CarpoolService.requestRegion(s))?.regionId, 'qa_douala', reason: 'by the country');
      await db.doc('users/alice').set({
        'regionIds': ['qa_abidjan'],
      });
      expect(await CarpoolService.requestRegion(s), isNull, reason: 'a region without a currency: not offered');
      await db.doc('users/alice').set({
        'regionIds': ['qa_lagos'],
      });
      expect(await CarpoolService.requestRegion(s), isNull);
      CarpoolService.uidSource = () => '';
      expect(await CarpoolService.requestRegion(s), isNull, reason: 'signed out');
    });

    test('posting a request: checked against the section, the region and the item type as the server has them; written whole and open', () async {
      await seedRegions();
      await seedTypes();
      await db.doc('users/alice').set({
        'regionIds': ['qa_douala'],
      });
      await seedSection(parcels: false);
      expect(await refusal(() => CarpoolService.postRequest(draft: draft(), sectionId: 'sec_cp')), "Parcels are not offered in this section.");
      await seedSection();
      expect(
        await refusal(
          () => CarpoolService.postRequest(
            draft: draft(typeId: 'cpit_tv'),
            sectionId: 'sec_cp',
          ),
        ),
        "Choose the item type.",
        reason: 'no longer published',
      );
      expect(await refusal(() => CarpoolService.postRequest(draft: draft(quantity: 51), sectionId: 'sec_cp')), "Enter a whole number from 1 to 50.");
      final CpParcelRequest r = await CarpoolService.postRequest(draft: draft(), sectionId: 'sec_cp');
      expect(r.id, startsWith('cpr_'));
      final Map<String, dynamic> w = await stored('carpool_parcel_requests/${r.id}');
      expect(
        [w['senderId'], w['sectionId'], w['regionId'], w['currency'], w['categoryId'], w['categoryTitle'], w['categoryIcon'], w['unit'], w['quantity'], w['status'], w['source']],
        ['alice', 'sec_cp', 'qa_douala', 'XAF', 'cpit_phone', 'Phones', 'fa-mobile', 'item', 3, 'open', 'app'],
      );
      expect(w['receiver'], {'name': 'Joseph', 'phone': '+237 690000000'});
      expect([w['createdAt'], w['updatedAt']], everyElement(isNotNull));
      await db.doc('users/alice').set({
        'regionIds': ['qa_lagos'],
      });
      expect(await refusal(() => CarpoolService.postRequest(draft: draft(), sectionId: 'sec_cp')), CpRules.noRegionKey);
    });

    test('the lists: the region\'s open requests live, newest first; the sender\'s own; one request live', () async {
      await db.doc('carpool_parcel_requests/cpr_a').set(req('cpr_a', created: now.subtract(const Duration(days: 2))));
      await db.doc('carpool_parcel_requests/cpr_b').set(req('cpr_b'));
      await db.doc('carpool_parcel_requests/cpr_closed').set(req('cpr_closed', status: 'cancelled'));
      await db.doc('carpool_parcel_requests/cpr_old').set(req('cpr_old', dateTo: DateTime(2026, 12, 9, 23, 59, 59)));
      await db.doc('carpool_parcel_requests/cpr_ci').set(req('cpr_ci', region: 'qa_abidjan'));
      await db.doc('carpool_parcel_requests/cpr_mine').set(req('cpr_mine', sender: 'alice', status: 'accepted'));
      expect([for (final CpParcelRequest r in await CarpoolService.watchOpenRequests('sec_cp', 'qa_douala').first) r.id], ['cpr_b', 'cpr_a'], reason: 'not closed, not expired, in the region');
      expect([for (final CpParcelRequest r in await CarpoolService.myRequests().first) r.id], ['cpr_mine']);
      expect((await CarpoolService.watchRequest('cpr_a').first)?.senderId, 'bob');
      expect(await CarpoolService.watchRequest('cpr_none').first, isNull);
      CarpoolService.uidSource = () => '';
      expect(await CarpoolService.watchOpenRequests('sec_cp', 'qa_douala').first, isEmpty, reason: 'signed out');
    });

    test('the sender closes their open request; not someone else\'s, nor once closed or expired', () async {
      await db.doc('carpool_parcel_requests/cpr_1').set(req('cpr_1', sender: 'alice'));
      await CarpoolService.closeRequest('cpr_1');
      final Map<String, dynamic> w = await stored('carpool_parcel_requests/cpr_1');
      expect([w['status'], w['cancelledBy'], w['updatedAt'] != null, w['quantity']], ['cancelled', 'sender', true, 3]);
      expect(await refusal(() => CarpoolService.closeRequest('cpr_1')), 'not_allowed');
      await db.doc('carpool_parcel_requests/cpr_2').set(req('cpr_2'));
      expect(await refusal(() => CarpoolService.closeRequest('cpr_2')), 'not_allowed', reason: 'bob\'s');
      await db.doc('carpool_parcel_requests/cpr_3').set(req('cpr_3', sender: 'alice', dateTo: DateTime(2026, 12, 9, 23, 59, 59)));
      expect(await refusal(() => CarpoolService.closeRequest('cpr_3')), 'not_allowed', reason: 'expired');
      expect(await refusal(() => CarpoolService.closeRequest('cpr_none')), 'not_allowed');
    });

    test('an offer: on one\'s own published ride, within the type\'s limits × the quantity; a new one withdraws the pending one; withdrawing', () async {
      await seedTypes();
      await seedSection();
      await db.doc('carpool_parcel_requests/cpr_req').set(req('cpr_req', sender: 'alice'));
      await db.doc('carpool_rides/cpr_bob').set(rideDoc('cpr_bob', driver: 'bob'));
      await db.doc('carpool_rides/cpr_carol').set(rideDoc('cpr_carol', driver: 'carol'));
      await db.doc('users/bob').set({'firstName': 'Bob', 'carpoolDocumentVerify': true});
      CarpoolService.uidSource = () => 'bob';
      final CpRide mine = (await CarpoolService.ride('cpr_bob'))!;
      final CpRide carols = (await CarpoolService.ride('cpr_carol'))!;
      expect(await refusal(() => CarpoolService.makeOffer('cpr_req', ride: mine, price: 22000, note: '')), "For this parcel, your price must be between @min and @max.");
      expect(await refusal(() => CarpoolService.makeOffer('cpr_req', ride: carols, price: 9000, note: '')), "Choose one of your published rides that has not left.");
      await CarpoolService.makeOffer('cpr_req', ride: mine, price: 9000, note: ' At the station ');
      final first = (await db.collection('carpool_parcel_offers').get()).docs.single;
      expect(first.id, startsWith('cpo_'));
      expect(
        [first['requestId'], first['travellerId'], first['rideId'], first['price'], first['currency'], first['note'], first['status'], first['source']],
        ['cpr_req', 'bob', 'cpr_bob', 9000, 'XAF', 'At the station', 'pending', 'app'],
      );
      await CarpoolService.makeOffer('cpr_req', ride: mine, price: 8000, note: '');
      final Map<String, Map<String, dynamic>> offers = {for (final d in (await db.collection('carpool_parcel_offers').get()).docs) d.id: d.data()};
      expect(offers, hasLength(2));
      expect(offers[first.id]!['status'], 'withdrawn', reason: 'one pending offer per traveller and request');
      final String second = offers.keys.firstWhere((k) => k != first.id);
      expect(offers[second]!['status'], 'pending');
      expect([for (final CpParcelOffer o in await CarpoolService.watchOffers('cpr_req', sender: false).first) o.price], [8000, 9000], reason: 'pending first');
      expect([for (final CpParcelOffer o in await CarpoolService.myOffers().first) o.id], [second, first.id]);

      await db.doc('users/bob').set({'firstName': 'Bob', 'carpoolDocumentVerify': false});
      expect(await refusal(() => CarpoolService.makeOffer('cpr_req', ride: mine, price: 9000, note: '')), CpRules.notApprovedKey);

      await CarpoolService.withdrawOffer(second);
      expect((await stored('carpool_parcel_offers/$second'))['status'], 'withdrawn');
      expect(await refusal(() => CarpoolService.withdrawOffer(second)), 'not_allowed', reason: 'no longer pending');

      CarpoolService.uidSource = () => 'alice';
      expect(await refusal(() => CarpoolService.makeOffer('cpr_req', ride: mine, price: 9000, note: '')), "This is your own request.");
      expect(await refusal(() => CarpoolService.withdrawOffer(first.id)), 'not_allowed', reason: 'bob\'s');
      expect(await CarpoolService.watchOffers('cpr_req', sender: true).first, hasLength(2), reason: 'the sender reads every offer');
      await db.doc('carpool_parcel_requests/cpr_req').update({'status': 'cancelled', 'cancelledBy': 'sender'});
      CarpoolService.uidSource = () => 'bob';
      await db.doc('users/bob').set({'firstName': 'Bob', 'carpoolDocumentVerify': true});
      expect(await refusal(() => CarpoolService.makeOffer('cpr_req', ride: mine, price: 9000, note: '')), "This request no longer takes offers.");
      expect(await refusal(() => CarpoolService.makeOffer('cpr_none', ride: mine, price: 9000, note: '')), "This request no longer takes offers.");
    });

    test('what became of a request while its sender pays: nothing while open, then the booking once the server accepted the offer', () async {
      await db.doc('carpool_parcel_requests/cpr_req').set(req('cpr_req', sender: 'alice'));
      expect(await CarpoolService.readRequestOutcome('cpr_req'), isNull);
      expect(await CarpoolService.watchRequestOutcome('cpr_req').first, isNull);
      await db.doc('carpool_parcel_requests/cpr_req').update({'status': 'accepted', 'acceptedOfferId': 'cpo_1', 'bookingId': 'cpb_9'});
      const Map<String, dynamic> accepted = {'status': 'accepted', 'bookingId': 'cpb_9', 'offerId': 'cpo_1'};
      expect(await CarpoolService.readRequestOutcome('cpr_req'), accepted);
      expect(await CarpoolService.watchRequestOutcome('cpr_req').first, accepted);
      expect(await CarpoolService.readRequestOutcome('cpr_none'), isNull);
    });
  });

  group('a new ride\'s region (client point 68)', () {
    // The live shape: Cameroon's three regions in XAF; the Yaoundé and Douala
    // zones each serve Cameroun AND the city's region. The customer stands in
    // Douala's zone, so their own region is none (as the client).
    const Map<String, dynamic> edea = {'name': 'Edéa', 'address': 'Edéa, Cameroon', 'latitude': 3.8, 'longitude': 10.1333};
    setUp(() async {
      for (final (String id, String name) in const [('cm', 'Cameroun'), ('cm_yde', 'Yaounde-Cameroun'), ('cm_dla', 'Douala-Cameroun')]) {
        await db.doc('regions/$id').set({'name': name, 'countryCode': 'CM', 'currencyId': 'xaf', 'publish': true});
      }
      await db.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'symbol': 'FCFA', 'decimal_degits': 0, 'isActive': true});
      await db.doc('zone/z_yde').set(zoneDoc('Yaounde', 3.848, 11.5021, ['cm', 'cm_yde']));
      await db.doc('zone/z_dla').set(zoneDoc('Douala', 4.0511, 9.7679, ['cm', 'cm_dla']));
      Constant.selectedLocation = ShippingAddress(location: UserLocation(latitude: 4.0483, longitude: 9.7043));
      addTearDown(() {
        Constant.selectedLocation = ShippingAddress();
        Constant.userModel = null;
      });
      await loadRegions();
    });

    ({String regionId, String currency})? at(Map<String, dynamic> place, [List<String> section = const []]) => CarpoolService.regionOf(CpPoint.fromJson(place), sectionRegionIds: section);

    test('a ride from Yaoundé or Douala: the city\'s region, in XAF; the section\'s regions only; elsewhere refused', () {
      expect(RegionService.customerRegionId, isNull);
      expect(at(yaounde), (regionId: 'cm_yde', currency: 'XAF'));
      expect(at(douala), (regionId: 'cm_dla', currency: 'XAF'));
      expect(at(yaounde, const ['cm']), (regionId: 'cm', currency: 'XAF'));
      expect(at(yaounde, const ['cm', 'cm_yde', 'cm_dla']), (regionId: 'cm_yde', currency: 'XAF'));
      expect(at(yaounde, const ['cm_dla']), isNull);
      expect(at(edea), isNull, reason: 'outside every zone, and the customer has no region');
      expect(at(const {'name': 'Paris', 'latitude': 48.8566, 'longitude': 2.3522}), isNull);
      // Outside every zone, not served (F68 3, 23 Dec 2026): 16-21 Dec took
      // the shipping requests' rule (the customer's regions in the section,
      // else the section's region of their country).
      Constant.userModel = UserModel(regionIds: const ['cm_dla'], countryISOCode: 'CM');
      expect(at(edea, const ['cm', 'cm_dla']), isNull);
      expect(at(edea, const ['cm_yde']), isNull);
      expect(at(edea), isNull);
    });

    test('a customer who has a region: theirs first when the start\'s zone serves it, never theirs from elsewhere', () async {
      // Outside every zone (Edéa), the admin's default region: Douala-Cameroun.
      Constant.selectedLocation = ShippingAddress(location: UserLocation(latitude: 3.8, longitude: 10.1333));
      await db.doc('settings/RegionDefaults').set({'defaultRegionId': 'cm_dla'});
      await loadRegions();
      expect(RegionService.customerRegionId, 'cm_dla');
      expect(at(douala), (regionId: 'cm_dla', currency: 'XAF'));
      expect(at(yaounde), (regionId: 'cm_yde', currency: 'XAF'));
      expect(at(yaounde, const ['cm_dla']), isNull, reason: 'Yaoundé is not served by the section: not filed under Douala');
      expect(at(edea, const ['cm_dla']), isNull, reason: 'outside every zone: not served, not theirs (F68; 16-21 Dec: theirs)');
      await db.doc('settings/RegionDefaults').set({'defaultRegionId': 'cm'});
      await loadRegions();
      expect(at(yaounde), (regionId: 'cm', currency: 'XAF'), reason: 'Cameroun is theirs and served in Yaoundé');
    });

    test('a ride filed under Yaounde-Cameroun is found by passengers in Yaoundé and in Douala (the same-country regions)', () async {
      CarpoolService.regionsSource = () => RegionService.customerRegionIds;
      await db.doc('carpool_rides/cpr_y').set({...rideDoc('cpr_y'), 'regionId': 'cm_yde'});
      await db.doc('carpool_rides/cpr_d').set({...rideDoc('cpr_d', at: now.add(const Duration(days: 3))), 'regionId': 'cm_dla', 'from': douala, 'to': yaounde});
      final List<CpRide> rides = await CarpoolService.rides('sec_cp');
      List<String> found() => [for (final CpMatch m in CarpoolService.matches(rides, const CpSearch(), sectionId: 'sec_cp')) m.ride.id];
      expect(found(), ['cpr_y', 'cpr_d'], reason: 'a passenger in Douala');
      Constant.selectedLocation = ShippingAddress(location: UserLocation(latitude: 3.86, longitude: 11.52));
      expect(RegionService.customerRegionIds, unorderedEquals(['cm', 'cm_yde', 'cm_dla']));
      expect(found(), ['cpr_y', 'cpr_d'], reason: 'a passenger in Yaoundé');
    });

    test('a region without a currency: refused, as before', () async {
      await db.doc('regions/cm_yde').update({'currencyId': 'none'});
      await loadRegions();
      expect(at(yaounde), isNull);
      expect(at(yaounde, const ['cm']), (regionId: 'cm', currency: 'XAF'));
    });

    test('publishing: the ride in the region the rule finds with the section as the server has it; refused, and nothing written, when none', () async {
      CarpoolService.uidSource = () => 'driver_1';
      await db.doc('users/driver_1').set({'firstName': 'Paul', 'carpoolDocumentVerify': true});
      await db.doc('carpool_vehicle_types/vt_car').set({'name': 'Car', 'active': true, 'pricePerKm': 20});
      Future<void> section(List<String> regionIds) => db.doc('sections/sec_cp').set({
        'serviceTypeFlag': 'carpool-service',
        'regionIds': regionIds,
        'carpoolSettings': {'publishNeedsVerification': false},
      });
      Future<Map<String, dynamic>> publish(Map<String, dynamic> from, Map<String, dynamic> to, int days) async {
        final CpRide r = await CarpoolService.publishRide(
          draft: CpRideDraft(
            from: CpPoint.fromJson(from),
            to: CpPoint.fromJson(to),
            legPrices: const [5000],
            legDistancesKm: const [240],
            durationMin: 230,
            departureAt: now.add(Duration(days: days)),
            totalSeats: 3,
            vehicle: corolla,
          ),
          sectionId: 'sec_cp',
        );
        expect([r.regionId, r.currency], [(await stored('carpool_rides/${r.id}'))['regionId'], 'XAF']);
        return stored('carpool_rides/${r.id}');
      }

      await section(const []);
      expect((await publish(yaounde, douala, 1))['regionId'], 'cm_yde');
      expect((await publish(douala, yaounde, 2))['regionId'], 'cm_dla');
      await section(const ['cm']);
      expect((await publish(yaounde, douala, 3))['regionId'], 'cm');
      // The admin took Yaoundé out of the section after the form opened.
      await section(const ['cm_dla']);
      expect(await refusal(() => publish(yaounde, douala, 4)), CpRules.noStartRegionKey);
      expect(await refusal(() => publish(edea, douala, 4)), CpRules.noStartRegionKey);
      expect((await db.collection('carpool_rides').get()).size, 3);
    });

    // Live: India in INR, its city zone, and "Worldwide" (a deleted region +
    // India) over West Africa and India; the test's geocoder places Cameroon
    // west of 40° E.
    const Map<String, dynamic> ahmedabad = {'name': 'Ahmedabad', 'address': 'Ahmedabad, India', 'latitude': 23.0225, 'longitude': 72.5714};
    Future<void> seedIndia({bool worldwide = true}) async {
      await db.doc('regions/in').set({'name': 'India', 'countryCode': 'IN', 'currencyId': 'inr', 'publish': true});
      await db.doc('currencies/inr').set({'id': 'inr', 'code': 'INR', 'symbol': '₹', 'decimal_degits': 2, 'isActive': true});
      if (worldwide) {
        await db.doc('zone/z_ahmedabad').set(zoneDoc('Ahmedabad', 23.0225, 72.5714, ['in']));
        await db.doc('zone/z_world').set(zoneDoc('Worldwide', 15, 40, ['gone', 'in'], d: 40));
      }
      await loadRegions();
    }

    /// The region of a ride from [place], found as the form finds it.
    Future<({String regionId, String currency})?> from(Map<String, dynamic> place) async => CarpoolService.regionOf(await CarpoolService.withCountry(CpPoint.fromJson(place)));

    test('the country where the ride starts decides, not the phone number\'s: Yaoundé for a +91 number, Edéa refused, India for a Cameroonian', () async {
      await seedIndia();
      final List<(double, double)> asked = [];
      CarpoolService.countrySource = (lat, lng) async {
        asked.add((lat, lng));
        return lng < 40 ? 'cm' : 'IN';
      };
      // An Indian number (17 Dec 2026: India in INR, as "Worldwide" overlaps Yaoundé's zone).
      Constant.userModel = UserModel(countryISOCode: 'IN');
      expect(await from(yaounde), (regionId: 'cm_yde', currency: 'XAF'));
      expect(await from(douala), (regionId: 'cm_dla', currency: 'XAF'));
      expect(await from(edea), isNull, reason: 'inside "Worldwide" only: India is not of Cameroon');
      expect(await from(ahmedabad), (regionId: 'in', currency: 'INR'));
      // A Gabonese number (no region in Gabon): the same.
      Constant.userModel = UserModel(countryISOCode: 'GA');
      expect(await from(yaounde), (regionId: 'cm_yde', currency: 'XAF'));
      expect(await from(edea), isNull, reason: '17 Dec 2026: India in INR');
      // A Cameroonian number: a ride starting in India is India's (17 Dec 2026: refused).
      Constant.userModel = UserModel(countryISOCode: 'CM');
      expect(await from(ahmedabad), (regionId: 'in', currency: 'INR'));
      expect(await from(edea), isNull);
      // Each position geocoded once.
      expect(asked, [(3.848, 11.5021), (4.0511, 9.7679), (3.8, 10.1333), (23.0225, 72.5714)]);
      // A start in a country where Spideli has no region (inside "Worldwide"):
      // refused, never India (17 Dec 2026, for a Nigerian number: India in INR).
      CarpoolService.countrySource = (_, _) async => 'NG';
      Constant.userModel = UserModel(countryISOCode: 'NG');
      expect(await from(const {'name': 'Lagos', 'latitude': 6.5244, 'longitude': 3.3792}), isNull);
      // No region names its country: nothing to compare, no limit (as before 17 Dec 2026).
      for (final String id in const ['cm', 'cm_yde', 'cm_dla', 'in']) {
        await db.doc('regions/$id').update({'countryCode': FieldValue.delete()});
      }
      await loadRegions();
      expect(await from(edea), (regionId: 'in', currency: 'INR'));
    });

    test('the start\'s country: the place\'s own, else its position geocoded (tried again when it fails); never the customer\'s location\'s nor their phone number\'s', () async {
      await seedIndia();
      int asked = 0;
      String? answer;
      CarpoolService.countrySource = (_, _) async {
        asked++;
        if (answer == null) throw Exception('no geocoder');
        return answer;
      };
      // Google's place details or the map's address gave the country: not geocoded.
      final CpPoint mvan = CpPoint.fromJson(yaounde).withCountry('CM');
      expect(identical(await CarpoolService.withCountry(mvan), mvan), isTrue);
      expect(asked, 0);
      Constant.userModel = UserModel(countryISOCode: 'IN');
      expect(CarpoolService.regionOf(mvan), (regionId: 'cm_yde', currency: 'XAF'));
      // Not found: the place as it was, and no guard, whatever the phone
      // number (F68, 23 Dec 2026). 16-21 Dec guessed the country from the
      // customer's location, then their phone number: Edéa was refused for a
      // +237 number and filed under India for a +91 one. Inside "Worldwide"
      // only, the spec's rule finds India; the form and the service geocode
      // the start first.
      final CpPoint edeaPoint = await CarpoolService.withCountry(CpPoint.fromJson(edea));
      expect([edeaPoint.countryCode, asked], ['', 1]);
      for (final String? phone in const ['CM', 'IN', 'GA', null]) {
        Constant.userModel = phone == null ? null : UserModel(countryISOCode: phone);
        expect(CarpoolService.regionOf(edeaPoint), (regionId: 'in', currency: 'INR'), reason: 'a $phone number');
      }
      // Yaoundé, its country not found, for a +91 number: its city's region
      // (16-21 Dec: India in INR, the phone number's country).
      Constant.userModel = UserModel(countryISOCode: 'IN');
      final CpPoint mvanNoCountry = await CarpoolService.withCountry(CpPoint.fromJson(yaounde));
      expect([mvanNoCountry.countryCode, asked], ['', 2]);
      expect(CarpoolService.regionOf(mvanNoCountry), (regionId: 'cm_yde', currency: 'XAF'));
      // Found the next time, then kept.
      answer = 'CM';
      expect((await CarpoolService.withCountry(CpPoint.fromJson(edea))).countryCode, 'CM');
      expect(CarpoolService.regionOf(await CarpoolService.withCountry(CpPoint.fromJson(edea))), isNull);
      expect(asked, 3);
    });

    test('publishing for a +91 number from Yaoundé: in Yaounde-Cameroun, in XAF, with the start\'s country the form found', () async {
      await seedIndia(worldwide: false);
      CarpoolService.uidSource = () => 'driver_1';
      Constant.userModel = UserModel(countryISOCode: 'IN');
      int asked = 0;
      CarpoolService.countrySource = (_, _) async {
        asked++;
        return 'CM';
      };
      await db.doc('users/driver_1').set({'firstName': 'Paul', 'carpoolDocumentVerify': true});
      await db.doc('carpool_vehicle_types/vt_car').set({'name': 'Car', 'active': true, 'pricePerKm': 20});
      await db.doc('sections/sec_cp').set({
        'serviceTypeFlag': 'carpool-service',
        'carpoolSettings': {'publishNeedsVerification': false},
      });
      CpRideDraft draft(CpPoint start, int days) => CpRideDraft(
        from: start,
        to: CpPoint.fromJson(douala),
        legPrices: const [5000],
        legDistancesKm: const [240],
        durationMin: 230,
        departureAt: now.add(Duration(days: days)),
        totalSeats: 3,
        vehicle: corolla,
      );
      // A published ride's place (no country): geocoded. 17 Dec 2026: refused.
      final CpRide r = await CarpoolService.publishRide(draft: draft(CpPoint.fromJson(yaounde), 1), sectionId: 'sec_cp');
      final Map<String, dynamic> w = await stored('carpool_rides/${r.id}');
      expect([w['regionId'], w['currency']], ['cm_yde', 'XAF']);
      expect(w['from'], yaounde, reason: 'the country is never written');
      expect(asked, 1);
      // The country the form found (carried by the draft) is the one checked: never found again differently.
      final CpRide r2 = await CarpoolService.publishRide(draft: draft(CpPoint.fromJson(yaounde).withCountry('CM'), 2), sectionId: 'sec_cp');
      expect([r2.regionId, r2.currency, asked], ['cm_yde', 'XAF', 1]);
      expect(await refusal(() => CarpoolService.publishRide(draft: draft(CpPoint.fromJson(yaounde).withCountry('IN'), 3), sectionId: 'sec_cp')), CpRules.noStartRegionKey);
      expect(asked, 1);
    });

    test('outside every published zone: not served, whatever the phone number or the customer\'s region (16-21 Dec: the section\'s region of the start\'s country); publishing from there is refused and writes nothing', () async {
      await seedIndia(worldwide: false);
      CarpoolService.countrySource = (_, _) async => 'CM';
      final CpPoint start = await CarpoolService.withCountry(CpPoint.fromJson(edea));
      expect([start.countryCode, RegionService.zoneRegionListsAt(start.latitude, start.longitude), RegionService.customerRegionId], ['CM', isEmpty, isNull]);
      for (final String phone in const ['CM', 'IN', 'GA']) {
        Constant.userModel = UserModel(countryISOCode: phone, regionIds: const ['cm_dla']);
        for (final List<String> section in const [<String>[], ['in', 'cm'], ['in', 'cm_yde'], ['cm_dla']]) {
          expect(CarpoolService.regionOf(start, sectionRegionIds: section), isNull, reason: 'a $phone number, the section $section');
        }
      }
      // The customer's own region (the admin's default, as they stand in Edéa): not used either.
      Constant.selectedLocation = ShippingAddress(location: UserLocation(latitude: 3.8, longitude: 10.1333));
      await db.doc('settings/RegionDefaults').set({'defaultRegionId': 'cm_dla'});
      await loadRegions();
      expect(RegionService.customerRegionId, 'cm_dla');
      expect(CarpoolService.regionOf(start, sectionRegionIds: const ['cm_dla']), isNull);

      // Publishing from Edéa: refused, nothing written.
      CarpoolService.uidSource = () => 'driver_1';
      await db.doc('users/driver_1').set({'firstName': 'Paul', 'carpoolDocumentVerify': true});
      await db.doc('carpool_vehicle_types/vt_car').set({'name': 'Car', 'active': true, 'pricePerKm': 20});
      await db.doc('sections/sec_cp').set({
        'serviceTypeFlag': 'carpool-service',
        'regionIds': ['in', 'cm', 'cm_dla'],
        'carpoolSettings': {'publishNeedsVerification': false},
      });
      Constant.userModel = UserModel(countryISOCode: 'IN', regionIds: const ['cm_dla']);
      final String? why = await refusal(
        () => CarpoolService.publishRide(
          draft: CpRideDraft(
            from: CpPoint.fromJson(edea),
            to: CpPoint.fromJson(douala),
            legPrices: const [5000],
            legDistancesKm: const [240],
            durationMin: 230,
            departureAt: now.add(const Duration(days: 1)),
            totalSeats: 3,
            vehicle: corolla,
          ),
          sectionId: 'sec_cp',
        ),
      );
      expect(why, CpRules.noStartRegionKey);
      expect((await db.collection('carpool_rides').get()).size, 0);
    });

    test('a carpool place is served (F68): the spec\'s tests 1-4 on the live shapes, a +91 number, a region linked by its zoneIds, the section active, any destination', () async {
      // Live (23 Dec 2026): Cameroun unpublished; Yaounde (regionId
      // Yaounde-Cameroun, regionIds [Yaounde-Cameroun, Cameroun]); Douala
      // (regionId Cameroun, regionIds [Cameroun, Douala-Cameroun]);
      // "Worldwide" over nearly the whole map (a deleted region + India); the
      // section "Spideli Covoiturage": Douala-Cameroun, India,
      // Yaounde-Cameroun. Bafoussam's zone names no region; its region names
      // the zone.
      await db.doc('regions/cm').update({'publish': false});
      await db.doc('regions/in').set({'name': 'India', 'countryCode': 'IN', 'currencyId': 'inr', 'publish': true});
      await db.doc('regions/cm_bfs').set({'name': 'Bafoussam-Cameroun', 'countryCode': 'CM', 'currencyId': 'xaf', 'publish': true, 'zoneIds': ['z_bfs']});
      await db.doc('currencies/inr').set({'id': 'inr', 'code': 'INR', 'symbol': '₹', 'decimal_degits': 2, 'isActive': true});
      await db.doc('zone/z_yde').set({...zoneDoc('Yaounde', 3.848, 11.5021, ['cm_yde', 'cm']), 'regionId': 'cm_yde'});
      await db.doc('zone/z_dla').set({...zoneDoc('Douala', 4.0511, 9.7679, ['cm', 'cm_dla']), 'regionId': 'cm'});
      // Read before the city zones (its id sorts first).
      await db.doc('zone/a_world').set({
        ...zoneDoc('Worldwide', 0, 0, ['gone', 'in']),
        'regionId': 'gone',
        'area': const [GeoPoint(-60, -170), GeoPoint(-60, 170), GeoPoint(75, 170), GeoPoint(75, -170)],
      });
      await db.doc('zone/z_bfs').set(Map.of(zoneDoc('Bafoussam', 5.4781, 10.4176, const []))..remove('regionIds'));
      await loadRegions();
      expect(RegionService.customerRegionId, isNull, reason: 'the customer stands in Douala, in two zones');
      CarpoolService.uidSource = () => 'driver_1';
      Constant.userModel = UserModel(countryISOCode: 'IN');
      // Gabon south of 2° N; else Cameroon.
      bool geocoder = true;
      CarpoolService.countrySource = (latitude, _) async {
        if (!geocoder) throw Exception('no geocoder');
        return latitude < 2 ? 'GA' : 'CM';
      };
      await db.doc('users/driver_1').set({'firstName': 'Paul', 'carpoolDocumentVerify': true});
      await db.doc('carpool_vehicle_types/vt_car').set({'name': 'Car', 'active': true, 'pricePerKm': 20});
      Future<void> section({bool? active}) => db.doc('sections/sec_cp').set({
        'serviceTypeFlag': 'carpool-service',
        'isActive': ?active,
        'regionIds': ['cm_dla', 'in', 'cm_yde', 'cm_bfs'],
        'carpoolSettings': {'publishNeedsVerification': false},
      });
      await section(active: true);
      const Map<String, dynamic> libreville = {'name': 'Libreville', 'address': 'Libreville, Gabon', 'latitude': 0.4162, 'longitude': 9.4673};
      const Map<String, dynamic> bafoussam = {'name': 'Bafoussam', 'address': 'Bafoussam, Cameroon', 'latitude': 5.4781, 'longitude': 10.4176};
      int day = 0;
      Future<Map<String, dynamic>> publish(Map<String, dynamic> from, Map<String, dynamic> to) async {
        day++;
        final CpRide r = await CarpoolService.publishRide(
          draft: CpRideDraft(
            from: CpPoint.fromJson(from),
            to: CpPoint.fromJson(to),
            legPrices: const [5000],
            legDistancesKm: const [240],
            durationMin: 230,
            departureAt: now.add(Duration(days: day)),
            totalSeats: 3,
            vehicle: corolla,
          ),
          sectionId: 'sec_cp',
        );
        return stored('carpool_rides/${r.id}');
      }

      List<Object?> regionAndCurrency(Map<String, dynamic> ride) => [ride['regionId'], ride['currency']];
      // 1. Yaoundé -> Douala; 2. Douala -> Yaoundé.
      expect(regionAndCurrency(await publish(yaounde, douala)), ['cm_yde', 'XAF']);
      expect(regionAndCurrency(await publish(douala, yaounde)), ['cm_dla', 'XAF']);
      // 3. Libreville (Gabon): refused, nothing written.
      expect(await refusal(() => publish(libreville, douala)), CpRules.noStartRegionKey);
      expect((await db.collection('carpool_rides').get()).size, 2);
      // Bafoussam, through Bafoussam-Cameroun's zoneIds.
      expect(regionAndCurrency(await publish(bafoussam, douala)), ['cm_bfs', 'XAF']);
      // The destination need not be served (Q2): Douala -> Libreville.
      expect(regionAndCurrency(await publish(douala, libreville)), ['cm_dla', 'XAF']);
      // The form's answer is the service's.
      for (final Map<String, dynamic> place in [yaounde, douala, libreville, bafoussam]) {
        final CpPoint p = await CarpoolService.withCountry(CpPoint.fromJson(place));
        expect(CarpoolService.regionOf(p, sectionRegionIds: const ['cm_dla', 'in', 'cm_yde', 'cm_bfs']), place == libreville ? isNull : isNotNull, reason: place['name']);
      }

      // 4. "Worldwide" unpublished: the same.
      await db.doc('zone/a_world').update({'publish': false});
      await loadRegions();
      expect(regionAndCurrency(await publish(yaounde, douala)), ['cm_yde', 'XAF']);
      expect(regionAndCurrency(await publish(douala, yaounde)), ['cm_dla', 'XAF']);
      expect(await refusal(() => publish(libreville, douala)), CpRules.noStartRegionKey);
      // "Worldwide" published again, the places' countries not found: the
      // city zones still decide for a +91 number (16-21 Dec: India in INR).
      await db.doc('zone/a_world').update({'publish': true});
      await loadRegions();
      CarpoolService.clearCaches();
      geocoder = false;
      expect(CarpoolService.regionOf(CpPoint.fromJson(yaounde), sectionRegionIds: const ['cm_dla', 'in', 'cm_yde']), (regionId: 'cm_yde', currency: 'XAF'));
      expect(CarpoolService.regionOf(CpPoint.fromJson(douala), sectionRegionIds: const ['cm_dla', 'in', 'cm_yde']), (regionId: 'cm_dla', currency: 'XAF'));
      geocoder = true;

      // The section turned off after the form opened: refused.
      await section(active: false);
      expect(await refusal(() => publish(yaounde, douala)), CpRules.noStartRegionKey);
      // isActive missing: active.
      await section();
      expect(regionAndCurrency(await publish(yaounde, douala)), ['cm_yde', 'XAF']);
    });
  });
}
