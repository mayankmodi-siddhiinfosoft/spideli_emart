import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/collection_name.dart';
import 'package:customer/models/carpool_model.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/carpool_rules.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/foundation.dart';

// Spideli Carpool for people (APP-SPEC-CARPOOL-PEOPLE-2-BOOKING-AND-MONEY):
// what the Customer app reads and writes. It publishes a driver's ride and
// changes statuses only (spec 3.2, 3.3): a booking is created and paid by the
// website's server, and the money is moved by the server's job (spec 2, 4).
// Every write is a transaction, online only, checked against the server's
// data; when its answer is lost, the result is read back.

/// A ride the driver cannot publish: [key] is the problem's translation key.
class CpRideException implements Exception {
  final String key;

  const CpRideException(this.key);

  @override
  String toString() => 'CpRideException($key)';
}

/// A person of a ride (the driver for a passenger, a passenger for the
/// driver): their first name and photo.
class CpPerson {
  final String name;
  final String photo;

  const CpPerson({this.name = '', this.photo = ''});
}

abstract final class CarpoolService {
  static FirebaseFirestore get _db => FireStoreUtils.fireStore;

  /// Why a customer the admin has not approved cannot publish.
  static const String notApprovedKey = "Spideli must approve your account for Carpool before you publish a ride.";

  @visibleForTesting
  static String Function() uidSource = FireStoreUtils.getCurrentUid;

  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  @visibleForTesting
  static List<String> Function() regionsSource = () => RegionService.customerRegionIds;

  /// The signed-in customer's id ('' for a guest).
  static String get uid => uidSource();

  /// The time the screens compare with departures.
  static DateTime clock() => now();

  static CollectionReference<Map<String, dynamic>> get _rides => _db.collection(CpCollections.rides);

  static CollectionReference<Map<String, dynamic>> get _bookings => _db.collection(CpCollections.bookings);

  // ---------------------------------------------------------------------------
  // Reads
  // ---------------------------------------------------------------------------

  static final Map<String, Future<CpSettings>> _settings = {};

  /// The Carpool section's settings (spec 2.1), read once per section; the
  /// defaults when the section cannot be read (read again next time).
  static Future<CpSettings> settings(String sectionId) {
    if (sectionId.isEmpty) return Future.value(const CpSettings());
    return _settings.putIfAbsent(sectionId, () async {
      try {
        final snap = await _db.collection(CpCollections.sections).doc(sectionId).get().timeout(TransactionGuard.readLimit);
        return CpSettings.fromSection(snap.data());
      } catch (e) {
        debugPrint('carpool: section settings not read (${e.runtimeType})');
        unawaited(Future<void>.delayed(Duration.zero, () => _settings.remove(sectionId)));
        return const CpSettings();
      }
    });
  }

  @visibleForTesting
  static void clearCaches() {
    _settings.clear();
    _people.clear();
  }

  /// The published rides of the Carpool section [sectionId] (spec 1, Find a
  /// ride): the screen matches them with the passenger's search ([matches]).
  static Future<List<CpRide>> rides(String sectionId) async {
    await RegionService.ensureLoaded();
    final snap = await _rides.where('sectionId', isEqualTo: sectionId).where('status', isEqualTo: CpRideStatus.published).get();
    return [for (final d in snap.docs) CpRide.fromJson(d.data(), id: d.id)];
  }

  /// [rides] that match [search] for the signed-in passenger, soonest first.
  static List<CpMatch> matches(Iterable<CpRide> rides, CpSearch search, {required String sectionId}) {
    final String uid = uidSource();
    final List<String> regions = regionsSource();
    final DateTime at = now();
    return rides.map((r) => CpRules.match(r, search, sectionId: sectionId, customerRegions: regions, now: at, uid: uid)).whereType<CpMatch>().toList()..sort(CpRules.bySoonest);
  }

  /// The ride [id]; null when it is missing or not readable.
  static Future<CpRide?> ride(String id, {bool fromServer = false}) async {
    try {
      final snap = await _rides.doc(id).get(fromServer ? const GetOptions(source: Source.server) : null);
      final Map<String, dynamic>? data = snap.data();
      return data == null ? null : CpRide.fromJson(data, id: snap.id);
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') return null;
      rethrow;
    }
  }

  /// The ride [id], live (null: missing).
  static Stream<CpRide?> watchRide(String id) => _rides.doc(id).snapshots().map((s) {
    final Map<String, dynamic>? data = s.data();
    return data == null ? null : CpRide.fromJson(data, id: s.id);
  });

  /// The signed-in driver's rides, live: the coming ones first.
  static Stream<List<CpRide>> myRides() {
    final String uid = uidSource();
    if (uid.isEmpty) return Stream.value(const <CpRide>[]);
    return _rides.where('driverId', isEqualTo: uid).snapshots().map((s) => [for (final d in s.docs) CpRide.fromJson(d.data(), id: d.id)]..sort(CpRules.rideOrder));
  }

  /// The signed-in passenger's bookings, live: the coming ones first.
  static Stream<List<CpBooking>> myTrips() {
    final String uid = uidSource();
    if (uid.isEmpty) return Stream.value(const <CpBooking>[]);
    return _bookings.where('passengerId', isEqualTo: uid).snapshots().map((s) {
      final DateTime at = now();
      return [for (final d in s.docs) CpBooking.fromJson(d.data(), id: d.id)]..sort((a, b) => CpRules.tripOrder(a, b, at));
    });
  }

  /// Every booking of the signed-in driver's rides, live.
  static Stream<List<CpBooking>> driverBookings() {
    final String uid = uidSource();
    if (uid.isEmpty) return Stream.value(const <CpBooking>[]);
    return _bookings.where('driverId', isEqualTo: uid).snapshots().map((s) => [for (final d in s.docs) CpBooking.fromJson(d.data(), id: d.id)]);
  }

  /// The bookings of the driver's ride [rideId], live: requested first.
  static Stream<List<CpBooking>> rideBookings(String rideId) {
    final String uid = uidSource();
    if (uid.isEmpty) return Stream.value(const <CpBooking>[]);
    return _bookings
        .where('driverId', isEqualTo: uid)
        .where('rideId', isEqualTo: rideId)
        .snapshots()
        .map((s) => [for (final d in s.docs) CpBooking.fromJson(d.data(), id: d.id)]..sort(CpRules.bookingOrder));
  }

  /// The signed-in passenger's bookings of the ride [rideId], live.
  static Stream<List<CpBooking>> myBookingsOn(String rideId) {
    final String uid = uidSource();
    if (uid.isEmpty) return Stream.value(const <CpBooking>[]);
    return _bookings.where('passengerId', isEqualTo: uid).where('rideId', isEqualTo: rideId).snapshots().map((s) => [for (final d in s.docs) CpBooking.fromJson(d.data(), id: d.id)]);
  }

  /// The ids of the passenger's bookings of [rideId] as the server has them
  /// now (before the website's page is opened).
  static Future<Set<String>> myBookingIdsOn(String rideId) async {
    final String uid = uidSource();
    if (uid.isEmpty) return const <String>{};
    final snap = await _bookings.where('passengerId', isEqualTo: uid).where('rideId', isEqualTo: rideId).get(const GetOptions(source: Source.server)).timeout(TransactionGuard.firestoreLimit);
    return {for (final d in snap.docs) d.id};
  }

  /// The booking the website made for the passenger on [rideId] since the
  /// page was opened (one not in [before]) as the in-app browser follows it:
  /// `{id, status}`, null while there is none.
  static Stream<Map<String, dynamic>?> watchNewBooking(String rideId, Set<String> before) => myBookingsOn(rideId).map((list) => _newOne(list, before));

  /// [watchNewBooking] once, from the server (the passenger leaves the page).
  static Future<Map<String, dynamic>?> readNewBooking(String rideId, Set<String> before) async {
    final String uid = uidSource();
    if (uid.isEmpty) return null;
    final snap = await _bookings.where('passengerId', isEqualTo: uid).where('rideId', isEqualTo: rideId).get(const GetOptions(source: Source.server));
    return _newOne([for (final d in snap.docs) CpBooking.fromJson(d.data(), id: d.id)], before);
  }

  static Map<String, dynamic>? _newOne(List<CpBooking> list, Set<String> before) {
    for (final CpBooking b in list) {
      if (!before.contains(b.id)) return {'id': b.id, 'status': b.status};
    }
    return null;
  }

  /// The passenger's carpool lines in the wallet (the rules let them list
  /// their own only).
  static Query<Map<String, dynamic>> _myCarpoolLines(String uid) => _db.collection(CollectionName.wallet).where('user_id', isEqualTo: uid).where('serviceType', isEqualTo: carpoolFlag);

  /// The payments the website gave back to the passenger's wallet so far,
  /// because the seats went while they paid (spec 2.3, the
  /// `{checkoutId}_r` lines): their ids, read before the booking page opens.
  static Future<Set<String>> myReturnedPaymentIds() async {
    final String uid = uidSource();
    if (uid.isEmpty) return const <String>{};
    final snap = await _myCarpoolLines(uid).get(const GetOptions(source: Source.server)).timeout(TransactionGuard.firestoreLimit);
    return {
      for (final d in snap.docs)
        if (CpWalletLine.isReturned(WalletTransactionModel.fromJson({...d.data(), 'id': d.id}))) d.id,
    };
  }

  static Map<String, dynamic>? _returnedOne(Iterable<QueryDocumentSnapshot<Map<String, dynamic>>> docs, Set<String> before) {
    for (final d in docs) {
      if (before.contains(d.id)) continue;
      final WalletTransactionModel line = WalletTransactionModel.fromJson({...d.data(), 'id': d.id});
      if (CpWalletLine.isReturned(line)) return {'returned': line.amount ?? 0};
    }
    return null;
  }

  /// What the website did with the passenger's payment since the booking
  /// page opened, as the in-app browser follows it: the new booking on
  /// [rideId] (`{id, status}`), else the payment it gave back because the
  /// seats went meanwhile (`{returned: amount}`; no booking then); null
  /// while neither. [bookings] and [returned] were there before
  /// ([myBookingIdsOn], [myReturnedPaymentIds]). The wallet's side only
  /// adds: its errors are left out, the booking's are the page's.
  static Stream<Map<String, dynamic>?> watchBookingOutcome(String rideId, {required Set<String> bookings, required Set<String> returned}) {
    final String uid = uidSource();
    final Stream<Map<String, dynamic>?> gaveBack = uid.isEmpty ? const Stream<Map<String, dynamic>?>.empty() : _myCarpoolLines(uid).snapshots().map((s) => _returnedOne(s.docs, returned));
    Map<String, dynamic>? booking;
    Map<String, dynamic>? back;
    final List<StreamSubscription<Map<String, dynamic>?>> subs = [];
    late final StreamController<Map<String, dynamic>?> out;
    out = StreamController<Map<String, dynamic>?>(
      onListen: () {
        subs
          ..add(
            watchNewBooking(rideId, bookings).listen((v) {
              booking = v;
              out.add(booking ?? back);
            }, onError: out.addError),
          )
          ..add(
            gaveBack.listen((v) {
              back = v;
              out.add(booking ?? back);
            }, onError: (Object e) => debugPrint('carpool: wallet lines not followed (${e.runtimeType})')),
          );
      },
      onCancel: () => Future.wait([for (final s in subs) s.cancel()]),
    );
    return out.stream;
  }

  /// [watchBookingOutcome] once, from the server (the passenger leaves the
  /// page).
  static Future<Map<String, dynamic>?> readBookingOutcome(String rideId, {required Set<String> bookings, required Set<String> returned}) async {
    final Map<String, dynamic>? booking = await readNewBooking(rideId, bookings);
    if (booking != null) return booking;
    final String uid = uidSource();
    if (uid.isEmpty) return null;
    final snap = await _myCarpoolLines(uid).get(const GetOptions(source: Source.server));
    return _returnedOne(snap.docs, returned);
  }

  static final Map<String, Future<CpPerson>> _people = {};

  /// The first name and photo of the user [uid] (read once).
  static Future<CpPerson> person(String uid) {
    if (uid.isEmpty) return Future.value(const CpPerson());
    return _people.putIfAbsent(uid, () async {
      try {
        final snap = await _db.collection(CollectionName.users).doc(uid).get().timeout(TransactionGuard.readLimit);
        final Map<String, dynamic> d = snap.data() ?? const {};
        return CpPerson(name: (d['firstName'] ?? '').toString().trim(), photo: (d['profilePictureURL'] ?? '').toString().trim());
      } catch (e) {
        debugPrint('carpool: person not read (${e.runtimeType})');
        unawaited(Future<void>.delayed(Duration.zero, () => _people.remove(uid)));
        return const CpPerson();
      }
    });
  }

  /// The car of the driver's latest ride, to fill in the next one.
  static Future<CpCar?> lastCar() async {
    final String uid = uidSource();
    if (uid.isEmpty) return null;
    try {
      final snap = await _rides.where('driverId', isEqualTo: uid).get().timeout(TransactionGuard.readLimit);
      final List<CpRide> rides = [for (final d in snap.docs) CpRide.fromJson(d.data(), id: d.id)];
      rides.sort((a, b) => (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)));
      for (final CpRide r in rides) {
        if (r.car.model.isNotEmpty || r.car.plate.isNotEmpty) return r.car;
      }
    } catch (e) {
      debugPrint('carpool: last car not read (${e.runtimeType})');
    }
    return null;
  }

  /// orderId -> regionId of the carpool wallet lines in [lines] without a
  /// `regionId` (spec 2.5: their `order_id` is the booking's id): the
  /// booking's region, whose currency it was paid in. A returned payment's
  /// checkout is never read (server only, spec 2.2).
  static Future<Map<String, String>> walletOrderRegions(Iterable<WalletTransactionModel> lines) async {
    final Set<String> ids = {
      for (final WalletTransactionModel l in lines)
        if ((l.regionId ?? '').trim().isEmpty && CpWalletLine.bookingId(l).isNotEmpty) CpWalletLine.bookingId(l),
    };
    final Map<String, String> out = {};
    await Future.wait([
      for (final String id in ids)
        _bookings
            .doc(id)
            .get()
            .then((snap) {
              final String region = (snap.data()?['regionId'] ?? '').toString().trim();
              if (region.isNotEmpty) out[id] = region;
            })
            .catchError((Object e) => debugPrint('CarpoolService.walletOrderRegions $id: $e')),
    ]);
    return out;
  }

  // ---------------------------------------------------------------------------
  // The driver
  // ---------------------------------------------------------------------------

  /// The region and currency of a ride starting at [from]: the delivery
  /// zone's region there, else the customer's; null when Spideli has none.
  static ({String regionId, String currency})? regionOf(CpPoint from) {
    final String? region = RegionService.regionAt(from.latitude, from.longitude) ?? RegionService.customerRegionId;
    if (region == null || region.isEmpty) return null;
    final String currency = (RegionService.currencyForRegion(region)?.code ?? '').trim().toUpperCase();
    if (currency.isEmpty) return null;
    return (regionId: region, currency: currency);
  }

  /// Whether the signed-in customer may publish rides (the admin approved
  /// them for Carpool), as the server has it now.
  static Future<bool> isApprovedDriver() async {
    final String uid = uidSource();
    if (uid.isEmpty) return false;
    final snap = await _db.collection(CollectionName.users).doc(uid).get(const GetOptions(source: Source.server)).timeout(TransactionGuard.firestoreLimit);
    return CpRules.approvedDriver(snap.data());
  }

  /// Publishes the signed-in driver's ride [draft] in the Carpool section
  /// [sectionId], priced in [currency] of [regionId]. Returns the ride as
  /// written, so its page shows at once (the first read of a ride written by
  /// a transaction waits for the server; its dates come with it). Throws
  /// [CpRideException] when the ride is not complete.
  static Future<CpRide> publishRide({required CpRideDraft draft, required String sectionId, required String regionId, required String currency}) async {
    final String uid = uidSource();
    if (uid.isEmpty) throw StateError('sign_in_required');
    final String? problem = CpRules.rideProblem(draft, now: now(), currency: currency);
    if (problem != null) throw CpRideException(problem);
    await TransactionGuard.requireOnline();
    if (!await isApprovedDriver()) throw const CpRideException(notApprovedKey);
    final String id = CpRules.newRideId(now());
    final DocumentReference<Map<String, dynamic>> ref = _rides.doc(id);
    final Map<String, dynamic> data = CpRules.newRide(id: id, d: draft, driverId: uid, sectionId: sectionId, regionId: regionId, currency: currency);
    try {
      await _db
          .runTransaction<void>(
            (t) async {
              t.set(ref, data);
            },
            timeout: TransactionGuard.firestoreLimit,
            maxAttempts: 1,
          )
          .timeout(TransactionGuard.firestoreLimit);
    } catch (e) {
      // The answer was lost: the ride may be there.
      if (!await _isNow(ref, (d) => d['driverId'] == uid)) rethrow;
    }
    return CpRide.fromJson(data, id: id);
  }

  /// The driver accepts ([accept]) or refuses the booking [bookingId]
  /// (spec 3.2): accept only while requested and before departure, refuse
  /// while requested. Throws a StateError('not_allowed') once it moved.
  static Future<void> answer(String bookingId, {required bool accept}) async {
    final String uid = uidSource();
    if (uid.isEmpty) throw StateError('sign_in_required');
    await TransactionGuard.requireOnline();
    final DocumentReference<Map<String, dynamic>> ref = _bookings.doc(bookingId);
    final String target = accept ? CpBookingStatus.accepted : CpBookingStatus.refused;
    try {
      await _db
          .runTransaction<void>(
            (t) async {
              final snap = await t.get(ref);
              final Map<String, dynamic>? data = snap.data();
              if (data == null) throw StateError('not_allowed');
              final CpBooking b = CpBooking.fromJson(data, id: snap.id);
              bool ok;
              if (accept) {
                final rideSnap = await t.get(_rides.doc(b.rideId));
                final Map<String, dynamic>? ride = rideSnap.data();
                ok =
                    ride != null &&
                    CpRules.canAccept(
                      b,
                      ride: CpRide.fromJson(ride, id: rideSnap.id),
                      uid: uid,
                      now: now(),
                    );
              } else {
                ok = CpRules.canRefuse(b, uid: uid);
              }
              if (!ok) throw StateError('not_allowed');
              t.update(ref, CpRules.answerWrite(accept: accept));
            },
            timeout: TransactionGuard.firestoreLimit,
            maxAttempts: 1,
          )
          .timeout(TransactionGuard.firestoreLimit);
    } on StateError {
      rethrow;
    } catch (e) {
      if (!await _isNow(ref, (d) => d['status'] == target)) rethrow;
    }
  }

  /// The driver starts their ride [rideId] (spec 3.2).
  static Future<void> startRide(String rideId) => _rideStep(rideId, CpRideStatus.ongoing, (r, uid) => CpRules.canStart(r, uid: uid, now: now()), CpRules.rideStatusWrite(CpRideStatus.ongoing));

  /// The driver finishes their ride [rideId] (spec 3.2): the job then pays
  /// them for the accepted bookings and refunds the unanswered ones.
  static Future<void> finishRide(String rideId) => _rideStep(rideId, CpRideStatus.completed, (r, uid) => CpRules.canFinish(r, uid: uid), CpRules.rideStatusWrite(CpRideStatus.completed));

  /// The driver cancels their ride [rideId] for [reason] (spec 3.2): every
  /// paid booking is refunded by the job.
  static Future<void> cancelRide(String rideId, String reason) async {
    final String text = reason.trim();
    if (text.isEmpty || text.length > CpRules.maxCancelReason) throw const CpRideException("Say why you cancel the ride.");
    return _rideStep(rideId, CpRideStatus.cancelled, (r, uid) => CpRules.canCancelRide(r, uid: uid), CpRules.rideCancelWrite(text));
  }

  static Future<void> _rideStep(String rideId, String target, bool Function(CpRide ride, String uid) allowed, Map<String, dynamic> write) async {
    final String uid = uidSource();
    if (uid.isEmpty) throw StateError('sign_in_required');
    await TransactionGuard.requireOnline();
    final DocumentReference<Map<String, dynamic>> ref = _rides.doc(rideId);
    try {
      await _db
          .runTransaction<void>(
            (t) async {
              final snap = await t.get(ref);
              final Map<String, dynamic>? data = snap.data();
              if (data == null || !allowed(CpRide.fromJson(data, id: snap.id), uid)) throw StateError('not_allowed');
              t.update(ref, write);
            },
            timeout: TransactionGuard.firestoreLimit,
            maxAttempts: 1,
          )
          .timeout(TransactionGuard.firestoreLimit);
    } on StateError {
      rethrow;
    } catch (e) {
      if (!await _isNow(ref, (d) => d['status'] == target && d['driverId'] == uid)) rethrow;
    }
  }

  // ---------------------------------------------------------------------------
  // The passenger
  // ---------------------------------------------------------------------------

  /// The passenger cancels their booking [bookingId] (spec 3.3): open, its
  /// ride published and not departed. The server's job refunds it when the
  /// server's time of the cancel is early enough. Throws a
  /// StateError('not_allowed') once that is no longer possible.
  static Future<void> cancelBooking(String bookingId) async {
    final String uid = uidSource();
    if (uid.isEmpty) throw StateError('sign_in_required');
    await TransactionGuard.requireOnline();
    final DocumentReference<Map<String, dynamic>> ref = _bookings.doc(bookingId);
    try {
      await _db
          .runTransaction<void>(
            (t) async {
              final snap = await t.get(ref);
              final Map<String, dynamic>? data = snap.data();
              if (data == null) throw StateError('not_allowed');
              final CpBooking b = CpBooking.fromJson(data, id: snap.id);
              final rideSnap = await t.get(_rides.doc(b.rideId));
              final Map<String, dynamic>? ride = rideSnap.data();
              if (ride == null ||
                  !CpRules.canCancelBooking(
                    b,
                    ride: CpRide.fromJson(ride, id: rideSnap.id),
                    uid: uid,
                    now: now(),
                  )) {
                throw StateError('not_allowed');
              }
              t.update(ref, CpRules.passengerCancelWrite());
            },
            timeout: TransactionGuard.firestoreLimit,
            maxAttempts: 1,
          )
          .timeout(TransactionGuard.firestoreLimit);
    } on StateError {
      rethrow;
    } catch (e) {
      if (!await _isNow(ref, (d) => d['status'] == CpBookingStatus.cancelled && d['cancelledBy'] == 'passenger')) rethrow;
    }
  }

  /// Whether [ref], read from the server, now satisfies [done] (after a lost
  /// answer).
  static Future<bool> _isNow(DocumentReference<Map<String, dynamic>> ref, bool Function(Map<String, dynamic> data) done) async {
    try {
      final snap = await ref.get(const GetOptions(source: Source.server)).timeout(TransactionGuard.readLimit);
      final Map<String, dynamic>? data = snap.data();
      return data != null && done(data);
    } catch (_) {
      return false;
    }
  }
}
