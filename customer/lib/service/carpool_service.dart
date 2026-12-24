import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/collection_name.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/models/carpool_model.dart';
import 'package:customer/models/region_model.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/models/zone_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/carpool_rules.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:customer/utils/utils.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_polyline_points/flutter_polyline_points.dart';
import 'package:geocoding/geocoding.dart' show Geocoding, Placemark;
import 'package:http/http.dart' as http;

// Spideli Carpool for people (APP-SPEC-CARPOOL-PEOPLE.md, phase 1, and
// APP-SPEC-CARPOOL-PEOPLE-2-BOOKING-AND-MONEY.md, phase 2): what the Customer
// app reads and writes. It publishes a customer's ride, keeps their carpool
// profile, documents and cars, rates the other person after a ride, sends an
// SOS or a complaint, and changes statuses only (phase 2 3.2, 3.3): a booking
// is created and paid by the website's server, and the money is moved by the
// server's job (phase 2 2, 4). Every write is online only, and the writes the
// server's data decide on are transactions; when an answer is lost, the
// result is read back. Phase 5 (APP-SPEC-CARPOOL-PARCELS-QUISHIBA-5.md): the
// admin's parcel item types, and senders' shipping requests and travellers'
// offers, written directly under the rules (phase 5 question 1); accepting
// an offer is paying it on the website (the server's).

/// An action the rules of Carpool refuse: [problem] says why.
class CpRideException implements Exception {
  final CpProblem? _problem;
  final String _key;

  const CpRideException(CpProblem problem) : _problem = problem, _key = '';

  /// A problem without parameters.
  const CpRideException.key(String key) : _problem = null, _key = key;

  CpProblem get problem => _problem ?? CpProblem(_key);

  String get key => problem.key;

  @override
  String toString() => 'CpRideException($problem)';
}

/// The route through a ride's places: each leg's length (km), the whole
/// duration (minutes) and the road for the map ([path], empty: straight
/// lines). [measured] when Google measured it; otherwise estimated from the
/// straight lines (no key, offline).
class CpRouteInfo {
  final List<num?> legKm;
  final num? durationMin;
  final List<CpPoint> path;
  final bool measured;

  const CpRouteInfo({this.legKm = const [], this.durationMin, this.path = const [], this.measured = false});
}

abstract final class CarpoolService {
  static FirebaseFirestore get _db => FireStoreUtils.fireStore;

  /// Why a customer whose documents the admin has not approved cannot
  /// publish (Verify Publish) or book (Verify Booking).
  static const String notApprovedKey = "Spideli must approve your carpool documents first.";

  @visibleForTesting
  static String Function() uidSource = FireStoreUtils.getCurrentUid;

  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  @visibleForTesting
  static List<String> Function() regionsSource = () => RegionService.customerRegionIds;

  /// Measures a route (Google Directions); null when it cannot.
  @visibleForTesting
  static Future<CpRouteInfo?> Function(List<CpPoint> points) routeSource = _googleRoute;

  /// Uploads [file] to Storage at [path]; its download link.
  @visibleForTesting
  static Future<String> Function(File file, String path) uploader = _upload;

  /// The phone's position for an SOS; null when it cannot be had.
  @visibleForTesting
  static Future<({double latitude, double longitude})?> Function() positionSource = _position;

  /// The country of a position (ISO code), null when the geocoder does not
  /// say: the phone's geocoder, as RegionService finds the customer's
  /// country ([withCountry]).
  @visibleForTesting
  static Future<String?> Function(double latitude, double longitude) countrySource = _geocodedCountry;

  /// The signed-in customer's id ('' for a guest).
  static String get uid => uidSource();

  /// The time the screens compare with departures.
  static DateTime clock() => now();

  static CollectionReference<Map<String, dynamic>> get _rides => _db.collection(CpCollections.rides);

  static CollectionReference<Map<String, dynamic>> get _bookings => _db.collection(CpCollections.bookings);

  static CollectionReference<Map<String, dynamic>> get _vehicles => _db.collection(CpCollections.vehicles);

  static CollectionReference<Map<String, dynamic>> get _reviews => _db.collection(CpCollections.reviews);

  static CollectionReference<Map<String, dynamic>> get _users => _db.collection(CollectionName.users);

  static CollectionReference<Map<String, dynamic>> get _itemTypes => _db.collection(CpCollections.itemTypes);

  static CollectionReference<Map<String, dynamic>> get _requests => _db.collection(CpCollections.parcelRequests);

  static CollectionReference<Map<String, dynamic>> get _offers => _db.collection(CpCollections.parcelOffers);

  // ---------------------------------------------------------------------------
  // The section, the rides, the bookings
  // ---------------------------------------------------------------------------

  static final Map<String, Future<CpSettings>> _settings = {};

  /// The Carpool section's ride settings (phase 1 2.2, phase 2 2.1), read
  /// once per section ([fresh]: read again, for a publish or a booking); the
  /// defaults when the section cannot be read (read again next time).
  static Future<CpSettings> settings(String sectionId, {bool fresh = false}) {
    if (sectionId.isEmpty) return Future.value(const CpSettings());
    if (fresh) _settings.remove(sectionId);
    return _settings.putIfAbsent(sectionId, () async {
      try {
        final snap = await _db
            .collection(CpCollections.sections)
            .doc(sectionId)
            .get(fresh ? const GetOptions(source: Source.server) : null)
            .timeout(fresh ? TransactionGuard.firestoreLimit : TransactionGuard.readLimit);
        return CpSettings.fromSection(snap.data());
      } catch (e) {
        debugPrint('carpool: section settings not read (${e.runtimeType})');
        unawaited(Future<void>.delayed(Duration.zero, () => _settings.remove(sectionId)));
        return const CpSettings();
      }
    });
  }

  /// Forgets the settings read for [sectionId]: the next [settings] call
  /// reads them again (the server's when online, else the device's copy).
  static void forgetSettings(String sectionId) => _settings.remove(sectionId);

  @visibleForTesting
  static void clearCaches() {
    _settings.clear();
    _profiles.clear();
    _routes.clear();
    _types = null;
    _countries.clear();
  }

  /// The published rides of the Carpool section [sectionId] (phase 1 3.3):
  /// all of them, as Poolmate reads the day's rides; the screen matches them
  /// with the passenger's search ([matches]).
  static Future<List<CpRide>> rides(String sectionId) async {
    await RegionService.ensureLoaded();
    final snap = await _rides.where('sectionId', isEqualTo: sectionId).where('status', isEqualTo: CpRideStatus.published).get();
    return [for (final d in snap.docs) CpRide.fromJson(d.data(), id: d.id)];
  }

  /// [rides] that match [search] for the signed-in passenger ([gender]:
  /// theirs), within the section's search radius, soonest first.
  static List<CpMatch> matches(
    Iterable<CpRide> rides,
    CpSearch search, {
    required String sectionId,
    CpSettings settings = const CpSettings(),
    String gender = '',
    Map<String, CpItemType> itemTypes = const {},
  }) {
    final String uid = uidSource();
    final List<String> regions = regionsSource();
    final DateTime at = now();
    return rides
        .map(
          (r) => CpRules.match(
            r,
            search,
            sectionId: sectionId,
            customerRegions: regions,
            now: at,
            uid: uid,
            radiusKm: settings.searchRadiusKm,
            gender: gender,
            parcel: settings.parcel,
            itemTypes: itemTypes,
          ),
        )
        .whereType<CpMatch>()
        .toList()
      ..sort(CpRules.bySoonest);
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
  /// because the seats went while they paid (phase 2 2.5, the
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

  /// orderId -> regionId of the carpool wallet lines in [lines] without a
  /// `regionId` (phase 2 2.5: their `order_id` is the booking's id): the
  /// booking's region, whose currency it was paid in. A returned payment's
  /// checkout is never read (server only, phase 2 2.2).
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
  // People: the carpool profile (phase 1 2.3, 3.2)
  // ---------------------------------------------------------------------------

  static final Map<String, Future<CpProfile>> _profiles = {};

  /// The carpool profile of the user [uid] (read once): first name, photo,
  /// bio, preferences, rating.
  static Future<CpProfile> profile(String uid) {
    if (uid.isEmpty) return Future.value(const CpProfile());
    return _profiles.putIfAbsent(uid, () async {
      try {
        final snap = await _users.doc(uid).get().timeout(TransactionGuard.readLimit);
        return CpProfile.fromJson(snap.data(), uid: uid);
      } catch (e) {
        debugPrint('carpool: profile not read (${e.runtimeType})');
        unawaited(Future<void>.delayed(Duration.zero, () => _profiles.remove(uid)));
        return CpProfile(uid: uid);
      }
    });
  }

  /// The signed-in customer's carpool profile, live.
  static Stream<CpProfile> watchMyProfile() {
    final String uid = uidSource();
    if (uid.isEmpty) return Stream.value(const CpProfile());
    return _users.doc(uid).snapshots().map((s) => CpProfile.fromJson(s.data(), uid: uid));
  }

  /// The signed-in customer's carpool profile as the server has it now.
  static Future<CpProfile> myProfileFromServer() async {
    final String uid = uidSource();
    if (uid.isEmpty) return const CpProfile();
    final snap = await _users.doc(uid).get(const GetOptions(source: Source.server)).timeout(TransactionGuard.firestoreLimit);
    return CpProfile.fromJson(snap.data(), uid: uid);
  }

  /// Saves the signed-in customer's bio, travel preferences (codes) and
  /// gender.
  static Future<void> saveProfile({required String bio, required Map<String, String> preferences, required String gender}) async {
    final String uid = uidSource();
    if (uid.isEmpty) throw StateError('sign_in_required');
    if (bio.trim().length > CpRules.maxBio) throw const CpRideException.key("The bio is too long.");
    await TransactionGuard.requireOnline();
    await _users.doc(uid).update(CpRules.profileWrite(bio: bio, preferences: preferences, gender: gender)).timeout(TransactionGuard.firestoreLimit);
    _profiles.remove(uid);
  }

  // ---------------------------------------------------------------------------
  // The carpool documents (phase 1 2.3)
  // ---------------------------------------------------------------------------

  /// The documents Spideli asks carpool users for (Document Management,
  /// "Carpool users"), enabled ones only, by title.
  static Future<List<CpDocType>> docTypes() async {
    final snap = await _db.collection(CollectionName.documents).where('type', isEqualTo: carpoolDocumentType).get().timeout(TransactionGuard.firestoreLimit);
    return [
      for (final d in snap.docs)
        if (d.data()['enable'] == true) CpDocType.fromJson(d.data(), id: d.id),
    ]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  }

  /// The signed-in customer's uploads, by document id, live.
  static Stream<Map<String, CpDocUpload>> watchMyDocs() {
    final String uid = uidSource();
    if (uid.isEmpty) return Stream.value(const <String, CpDocUpload>{});
    return _db.collection(CollectionName.documentsVerify).doc(uid).snapshots().map((s) {
      final List<Object?> list = (s.data()?['documents'] as List?) ?? const [];
      return {
        for (final Object? e in list)
          if (CpDocUpload.fromJson(e).documentId.isNotEmpty) CpDocUpload.fromJson(e).documentId: CpDocUpload.fromJson(e),
      };
    });
  }

  /// Sends the document [type] ([front], and [back] when it has a back side)
  /// for review: the images go to Storage under the customer's own folder,
  /// the entry to `documents_verify/{uid}` (status `uploaded`), and the
  /// customer is pending again (`carpoolDocumentVerify: false`, phase 1 2.3).
  static Future<void> sendDocument(CpDocType type, {required File front, File? back}) async {
    final String uid = uidSource();
    if (uid.isEmpty) throw StateError('sign_in_required');
    if (type.backSide && back == null) throw const CpRideException.key("Add the back of the document.");
    await TransactionGuard.requireOnline();
    final int ms = now().millisecondsSinceEpoch;
    final String frontUrl = await uploader(front, 'carpool_documents/$uid/${type.id}_front_$ms${_ext(front)}');
    final String backUrl = back == null ? '' : await uploader(back, 'carpool_documents/$uid/${type.id}_back_$ms${_ext(back)}');
    final DocumentReference<Map<String, dynamic>> dv = _db.collection(CollectionName.documentsVerify).doc(uid);
    await _db
        .runTransaction<void>(
          (t) async {
            final snap = await t.get(dv);
            final List<Object?> current = (snap.data()?['documents'] as List?) ?? const [];
            final bool typed = (snap.data()?['type'] ?? '').toString().trim().isNotEmpty;
            t.set(dv, {
              'id': uid,
              // The holder type, as the other apps write theirs ("driver", "worker" ...).
              if (!typed) 'type': CpRules.documentHolderType,
              'documents': CpRules.docUploadsWith(current, documentId: type.id, frontImage: frontUrl, backImage: backUrl),
            }, SetOptions(merge: true));
            t.update(_users.doc(uid), {'carpoolDocumentVerify': false});
          },
          timeout: TransactionGuard.firestoreLimit,
          maxAttempts: 1,
        )
        .timeout(TransactionGuard.firestoreLimit);
    _profiles.remove(uid);
  }

  // ---------------------------------------------------------------------------
  // The customer's cars (phase 1 2.4)
  // ---------------------------------------------------------------------------

  /// The signed-in customer's cars, live, newest first.
  static Stream<List<CpVehicle>> watchMyVehicles() {
    final String uid = uidSource();
    if (uid.isEmpty) return Stream.value(const <CpVehicle>[]);
    return _vehicles.where('userId', isEqualTo: uid).snapshots().map((s) => [for (final d in s.docs) CpVehicle.fromJson(d.data(), id: d.id)]..sort(_newestFirst));
  }

  /// The signed-in customer's cars, newest first.
  static Future<List<CpVehicle>> myVehicles() async {
    final String uid = uidSource();
    if (uid.isEmpty) return const [];
    final snap = await _vehicles.where('userId', isEqualTo: uid).get().timeout(TransactionGuard.firestoreLimit);
    return [for (final d in snap.docs) CpVehicle.fromJson(d.data(), id: d.id)]..sort(_newestFirst);
  }

  static int _newestFirst(CpVehicle a, CpVehicle b) => (b.createdAt ?? DateTime(9999)).compareTo(a.createdAt ?? DateTime(9999));

  /// Saves the signed-in customer's car [v] (a new one when its id is
  /// empty), with [newPhotos] uploaded after its kept photos. Returns the car
  /// as written. [typesAvailable] is false while the admin has no vehicle
  /// type on live (phase 6 2.1): the car is then saved without one.
  static Future<CpVehicle> saveVehicle(CpVehicle v, {List<File> newPhotos = const [], bool typesAvailable = true}) async {
    final String uid = uidSource();
    if (uid.isEmpty) throw StateError('sign_in_required');
    final bool created = v.id.isEmpty;
    final String id = created ? CpRules.newVehicleId(now()) : v.id;
    final CpProblem? problem = CpRules.vehicleProblem(v, now: now(), photoCount: v.photos.length + newPhotos.length, typesAvailable: typesAvailable);
    if (problem != null) throw CpRideException(problem);
    await TransactionGuard.requireOnline();
    final int ms = now().millisecondsSinceEpoch;
    final List<String> photos = [...v.photos];
    for (int i = 0; i < newPhotos.length; i++) {
      photos.add(await uploader(newPhotos[i], 'carpool_vehicles/$uid/${id}_${ms}_$i${_ext(newPhotos[i])}'));
    }
    final String region = v.regionId.isNotEmpty ? v.regionId : (RegionService.customerRegionId ?? '');
    final CpVehicle car = CpVehicle(
      id: id,
      userId: uid,
      regionId: region,
      vehicleTypeId: v.vehicleTypeId,
      makeId: v.makeId,
      makeName: v.makeName,
      modelId: v.modelId,
      modelName: v.modelName,
      plateNumber: v.plateNumber.trim().toUpperCase(),
      color: v.color,
      year: v.year,
      seats: v.seats,
      photos: photos,
      createdAt: v.createdAt,
    );
    final DocumentReference<Map<String, dynamic>> ref = _vehicles.doc(id);
    await _db
        .runTransaction<void>(
          (t) async {
            final snap = await t.get(ref);
            if (snap.exists && snap.data()?['userId'] != uid) throw StateError('not_allowed');
            final Map<String, dynamic> data = CpRules.vehicleWrite(car, userId: uid, created: !snap.exists);
            if (snap.exists) {
              t.update(ref, data);
            } else {
              t.set(ref, data);
            }
          },
          timeout: TransactionGuard.firestoreLimit,
          maxAttempts: 1,
        )
        .timeout(TransactionGuard.firestoreLimit);
    return car;
  }

  /// Removes the signed-in customer's car [id] (rides keep their copy).
  static Future<void> deleteVehicle(String id) async {
    final String uid = uidSource();
    if (uid.isEmpty) throw StateError('sign_in_required');
    await TransactionGuard.requireOnline();
    await _vehicles.doc(id).delete().timeout(TransactionGuard.firestoreLimit);
  }

  /// The vehicle types of Carpool's own catalogue (`carpool_vehicle_types`,
  /// phase 6 2.1; replaces the section's `vehicle_type`): active ones, by
  /// `order` then name. Empty while the admin has added none (live today):
  /// a car then has no type and a ride no suggested price.
  static Future<List<CpVehicleType>> vehicleTypes() async {
    final snap = await _db.collection('carpool_vehicle_types').get().timeout(TransactionGuard.firestoreLimit);
    return [
      for (final d in snap.docs)
        if (d.data()['active'] != false) CpVehicleType.fromJson(d.data(), id: d.id),
    ]..sort((a, b) {
      final int byOrder = a.order.compareTo(b.order);
      return byOrder != 0 ? byOrder : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
  }

  /// The vehicle type [id] (`carpool_vehicle_types`); null when missing —
  /// a car saved before the catalogue (phase 1) keeps its old id and simply
  /// has no suggested price — or inactive: the publish form, which lists only
  /// active types, then shows no suggested price, and the price is not held
  /// to a range the driver cannot see.
  static Future<CpVehicleType?> vehicleType(String id) async {
    if (id.isEmpty) return null;
    final snap = await _db.collection('carpool_vehicle_types').doc(id).get().timeout(TransactionGuard.firestoreLimit);
    final Map<String, dynamic>? data = snap.data();
    return data == null || data['active'] == false ? null : CpVehicleType.fromJson(data, id: snap.id);
  }

  /// The brands of Carpool's own catalogue (`carpool_vehicle_brands`,
  /// active ones), by name.
  static Future<List<CpCatalogItem>> carMakes() async {
    final snap = await _db.collection('carpool_vehicle_brands').get().timeout(TransactionGuard.firestoreLimit);
    return [
      for (final d in snap.docs)
        if (d.data()['active'] != false && (d.data()['name'] ?? '').toString().trim().isNotEmpty) CpCatalogItem(id: d.id, name: d.data()['name'].toString().trim()),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  /// The models of the brand [makeId] (`carpool_vehicle_models`, active
  /// ones), by name. The field names stay "make" on the car (phase 6 2.2).
  static Future<List<CpCatalogItem>> carModels({required String makeId}) async {
    final snap = await _db.collection('carpool_vehicle_models').where('brandId', isEqualTo: makeId).get().timeout(TransactionGuard.firestoreLimit);
    return [
      for (final d in snap.docs)
        if (d.data()['active'] != false && (d.data()['name'] ?? '').toString().trim().isNotEmpty) CpCatalogItem(id: d.id, name: d.data()['name'].toString().trim()),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  // ---------------------------------------------------------------------------
  // The route (phase 1 2.2, 2.5)
  // ---------------------------------------------------------------------------

  /// The route through [points]: Google's when it answers, else the
  /// estimate from the straight lines ([CpRules.estimatedRoadKm]).
  static Future<CpRouteInfo> measureRoute(List<CpPoint> points) async {
    if (points.length < 2 || points.any((p) => !p.located)) return const CpRouteInfo();
    try {
      final CpRouteInfo? measured = await routeSource(points);
      if (measured != null && measured.legKm.length == points.length - 1) return measured;
    } catch (e) {
      debugPrint('carpool: route not measured (${e.runtimeType})');
    }
    return estimateRoute(points);
  }

  /// The route through [points] estimated from the straight lines.
  static CpRouteInfo estimateRoute(List<CpPoint> points) {
    final List<num?> km = [for (int k = 0; k < points.length - 1; k++) CpRules.estimatedRoadKm(points[k], points[k + 1])];
    final num total = km.fold<num>(0, (a, b) => a + (b ?? 0));
    return CpRouteInfo(legKm: km, durationMin: CpRules.estimatedMinutes(total));
  }

  static final Map<String, Future<CpRouteInfo>> _routes = {};

  /// The road of the ride [r] for its map (once per ride).
  static Future<CpRouteInfo> routeOf(CpRide r) => _routes.putIfAbsent(r.id, () => measureRoute(r.points));

  static Future<CpRouteInfo?> _googleRoute(List<CpPoint> points) async {
    final String key = Constant.mapAPIKey.trim();
    if (key.isEmpty) return null;
    String at(CpPoint p) => '${p.latitude},${p.longitude}';
    final List<CpPoint> stops = points.sublist(1, points.length - 1);
    final Uri url = Uri.https('maps.googleapis.com', '/maps/api/directions/json', {
      'origin': at(points.first),
      'destination': at(points.last),
      if (stops.isNotEmpty) 'waypoints': stops.map(at).join('|'),
      'mode': 'driving',
      'key': key,
    });
    final http.Response res = await http.get(url).timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) return null;
    final Object? data = json.decode(res.body);
    if (data is! Map || data['status'] != 'OK' || data['routes'] is! List || (data['routes'] as List).isEmpty) return null;
    final Map<String, dynamic> route = Map<String, dynamic>.from((data['routes'] as List).first as Map);
    final List<Object?> legs = route['legs'] is List ? route['legs'] as List : const [];
    if (legs.length != points.length - 1) return null;
    num seconds = 0;
    final List<num?> km = [];
    for (final Object? leg in legs) {
      final Map<String, dynamic> l = leg is Map ? Map<String, dynamic>.from(leg) : const {};
      final num? meters = cpNum(l['distance'] is Map ? (l['distance'] as Map)['value'] : null);
      km.add(meters == null ? null : (meters / 100).round() / 10);
      seconds += cpNum(l['duration'] is Map ? (l['duration'] as Map)['value'] : null) ?? 0;
    }
    final String encoded = route['overview_polyline'] is Map ? ((route['overview_polyline'] as Map)['points'] ?? '').toString() : '';
    final List<CpPoint> path = encoded.isEmpty ? const [] : [for (final PointLatLng p in PolylinePoints.decodePolyline(encoded)) CpPoint(latitude: p.latitude, longitude: p.longitude)];
    return CpRouteInfo(legKm: km, durationMin: (seconds / 60).round(), path: path, measured: true);
  }

  // ---------------------------------------------------------------------------
  // The driver (phase 1 3.5, phase 2 3.2)
  // ---------------------------------------------------------------------------

  /// The region and currency of a carpool place [from] (a ride's start),
  /// null when Spideli does not serve it for Carpool: [CpRules.servedRegion]
  /// (APP-SPEC-F68-CARPOOL-DEPARTURE-SERVED 3) on the zones and regions read
  /// ([RegionService.allZones], [RegionService.allRegions]), the Carpool
  /// section's [sectionRegionIds] (empty: every region) and [sectionActive],
  /// and the customer's current region ([RegionService.customerRegionId]).
  /// The publish form and [publishRide] both call it: pass [from] as
  /// [withCountry] gives it, so the start's own country guards it.
  static ({String regionId, String currency})? regionOf(CpPoint from, {List<String> sectionRegionIds = const [], bool sectionActive = true}) => CpRules.servedRegion(
    from,
    zones: [
      for (final ZoneModel z in RegionService.allZones)
        CpZoneInfo(
          id: z.id ?? '',
          // As the app reads zones and regions everywhere: only an explicit
          // `publish: false` hides one.
          publish: z.publish != false,
          area: [for (final GeoPoint p in z.area ?? const <GeoPoint>[]) (p.latitude, p.longitude)],
          regionId: z.regionId ?? '',
          regionIds: z.regionIds ?? const [],
        ),
    ],
    regions: [
      for (final RegionModel r in RegionService.allRegions)
        if (r.id != null)
          CpRegionInfo(id: r.id!, publish: r.publish, currency: RegionService.currencyForRegion(r.id)?.code ?? '', countryCode: r.countryCode ?? '', zoneIds: r.zoneIds),
    ],
    sectionRegionIds: sectionRegionIds,
    sectionActive: sectionActive,
    customerRegion: RegionService.customerRegionId,
  );

  /// Countries found by position ("latitude,longitude" -> ISO code).
  static final Map<String, Future<String>> _countries = {};

  /// [p] with the country it lies in ([CpPoint.countryCode]): the one it
  /// came with (Google's place details, the map's address), else its
  /// position geocoded ([countrySource]), once per position; [p] as it is
  /// when the country cannot be found (tried again next time). The form and
  /// [publishRide] both find the start's country here, so the service
  /// checks the ride's region with the same country as the form.
  static Future<CpPoint> withCountry(CpPoint p) async {
    if (CpRules.isoCountry(p.countryCode).isNotEmpty || !p.located) return p;
    final String key = '${p.latitude},${p.longitude}';
    final Future<String> finding = _countries.putIfAbsent(key, () => _countryAt(p.latitude!, p.longitude!));
    final String iso = await finding;
    if (iso.isEmpty && identical(_countries[key], finding)) _countries.remove(key);
    return iso.isEmpty ? p : p.withCountry(iso);
  }

  static Future<String> _countryAt(double latitude, double longitude) async {
    try {
      return CpRules.isoCountry(await countrySource(latitude, longitude).timeout(TransactionGuard.readLimit));
    } catch (e) {
      debugPrint('carpool: the place\'s country not found (${e.runtimeType})');
      return '';
    }
  }

  static Future<String?> _geocodedCountry(double latitude, double longitude) async {
    final List<Placemark> places = await Geocoding().placemarkFromCoordinates(latitude, longitude);
    return places.isEmpty ? null : places.first.isoCountryCode;
  }

  /// The signed-in customer's rides as the server has them (their departures
  /// keep the hours between rides).
  static Future<List<CpRide>> _myRidesFromServer(String uid) async {
    final snap = await _rides.where('driverId', isEqualTo: uid).get(const GetOptions(source: Source.server)).timeout(TransactionGuard.firestoreLimit);
    return [for (final d in snap.docs) CpRide.fromJson(d.data(), id: d.id)];
  }

  /// Publishes the signed-in customer's ride [draft] in the Carpool section
  /// [sectionId] (phase 1 2.5), in the region of its start among the
  /// section's regions and that region's currency ([regionOf], F68): only
  /// when the section's settings allow it (Verify Publish, hours
  /// between rides, the price range around the suggested price), read again
  /// from the server. Returns the ride as written, so its page shows at once
  /// (the first read of a ride written by a transaction waits for the
  /// server). Throws [CpRideException] when the ride cannot be published.
  static Future<CpRide> publishRide({required CpRideDraft draft, required String sectionId}) async {
    final String uid = uidSource();
    if (uid.isEmpty) throw StateError('sign_in_required');
    // Before the settings are read: the parcels are checked with them and
    // the item types; the prices in the currency of the start's region (the
    // same rule, the section's regions not read yet: the region is decided
    // below).
    final CpProblem? first = CpRules.rideProblem(draft.withoutParcels, now: now(), currency: regionOf(draft.from)?.currency ?? '');
    if (first != null) throw CpRideException(first);
    await TransactionGuard.requireOnline();
    final CpSettings s = await settings(sectionId, fresh: true);
    // The same rule as the form, from the start in the same country (the
    // form's, which the draft carries; else found here the same way) and
    // with the section's regions as the server has them: the ride's region
    // and currency.
    await RegionService.ensureLoaded();
    final CpPoint start = await withCountry(draft.from);
    final ({String regionId, String currency})? where = regionOf(start, sectionRegionIds: s.regionIds, sectionActive: s.active);
    if (where == null) throw const CpRideException.key(CpRules.noStartRegionKey);
    final String regionId = where.regionId, currency = where.currency;
    final CpProfile me = await myProfileFromServer();
    if (!CpRules.mayPublish(s, approved: me.approved)) throw const CpRideException.key(notApprovedKey);
    final List<CpRide> mine = await _myRidesFromServer(uid);
    final CpVehicleType? type = await vehicleType(draft.vehicle!.vehicleTypeId);
    final Map<String, CpItemType> types = draft.parcelOffers.isEmpty ? const {} : await itemTypes(fresh: true);
    final CpProblem? problem = CpRules.rideProblem(
      draft,
      now: now(),
      currency: currency,
      settings: s,
      pricePerKm: type?.pricePerKm ?? 0,
      otherDepartures: CpRules.otherDepartures(mine),
      regionId: regionId,
      itemTypes: types,
    );
    if (problem != null) throw CpRideException(problem);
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
  /// (phase 2 3.2): accept only while requested and before departure,
  /// refuse while requested. Throws a StateError('not_allowed') once it
  /// moved.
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

  // ---------------------------------------------------------------------------
  // Parcel item types, shipping requests and offers (phase 5)
  // ---------------------------------------------------------------------------

  static Future<Map<String, CpItemType>>? _types;

  /// Every parcel item type by id (phase 5 2.1; the screens keep the
  /// published ones, a parcel shows its type's icon even once it is not),
  /// read once ([fresh]: from the server, for a publish or an offer); none
  /// when they cannot be read (read again next time).
  static Future<Map<String, CpItemType>> itemTypes({bool fresh = false}) {
    if (fresh) _types = null;
    return _types ??= () async {
      try {
        final snap = await _itemTypes.get(fresh ? const GetOptions(source: Source.server) : null).timeout(fresh ? TransactionGuard.firestoreLimit : TransactionGuard.readLimit);
        return {for (final d in snap.docs) d.id: CpItemType.fromJson(d.data(), id: d.id)};
      } catch (e) {
        debugPrint('carpool: item types not read (${e.runtimeType})');
        unawaited(Future<void>.delayed(Duration.zero, () => _types = null));
        return const <String, CpItemType>{};
      }
    }();
  }

  /// The signed-in customer's region for shipping requests in a section of
  /// settings [s] (phase 5 3.4.2), never chosen: from their `regionIds`,
  /// else their `countryISOCode`, as the server has them; with its currency,
  /// its name and its country's dial code. Null when there is none (or the
  /// region has no currency).
  static Future<({String regionId, String currency, String name, String dialCode})?> requestRegion(CpSettings s) async {
    final String uid = uidSource();
    if (uid.isEmpty) return null;
    await RegionService.ensureLoaded();
    Map<String, dynamic> user;
    try {
      user = (await _users.doc(uid).get().timeout(TransactionGuard.readLimit)).data() ?? const {};
    } catch (e) {
      debugPrint('carpool: customer not read for the region (${e.runtimeType})');
      user = {'regionIds': Constant.userModel?.regionIds ?? const <String>[], 'countryISOCode': Constant.userModel?.countryISOCode ?? ''};
    }
    final String? id = CpRules.requestRegion(
      userRegionIds: RegionService.toIdList(user['regionIds']),
      sectionRegionIds: s.regionIds,
      countryIso: (user['countryISOCode'] ?? '').toString(),
      countryOf: (id) => RegionService.regionById(id)?.countryCode,
    );
    if (id == null) return null;
    final String currency = (RegionService.currencyForRegion(id)?.code ?? '').trim().toUpperCase();
    if (currency.isEmpty) return null;
    final String name = (RegionService.regionById(id)?.name ?? '').trim();
    return (regionId: id, currency: currency, name: name.isEmpty ? id : name, dialCode: CpRules.dialCode(RegionService.regionById(id)?.countryCode));
  }

  static List<CpParcelRequest> _requestsOf(QuerySnapshot<Map<String, dynamic>> s) => [for (final d in s.docs) CpParcelRequest.fromJson(d.data(), id: d.id)];

  static List<CpParcelOffer> _offersOf(QuerySnapshot<Map<String, dynamic>> s) => [for (final d in s.docs) CpParcelOffer.fromJson(d.data(), id: d.id)]..sort(CpRules.offerOrder);

  /// The open shipping requests of the section [sectionId] in [regionId],
  /// live (phase 5 3.4.1): not expired, newest first (equality filters
  /// only: no composite index; the screen shows 6, then more).
  static Stream<List<CpParcelRequest>> watchOpenRequests(String sectionId, String regionId) {
    if (uidSource().isEmpty || sectionId.isEmpty || regionId.isEmpty) return Stream.value(const <CpParcelRequest>[]);
    return _requests
        .where('sectionId', isEqualTo: sectionId)
        .where('regionId', isEqualTo: regionId)
        .where('status', isEqualTo: CpRequestStatus.open)
        .snapshots()
        .map((s) => CpRules.openRequests(_requestsOf(s), now()));
  }

  /// The signed-in customer's shipping requests, live, newest first (phase 5
  /// 3.4.6).
  static Stream<List<CpParcelRequest>> myRequests() {
    final String uid = uidSource();
    if (uid.isEmpty) return Stream.value(const <CpParcelRequest>[]);
    return _requests.where('senderId', isEqualTo: uid).snapshots().map((s) => _requestsOf(s)..sort(CpRules.newestRequestFirst));
  }

  /// The shipping request [id], live (null: missing or not readable).
  static Stream<CpParcelRequest?> watchRequest(String id) => _requests.doc(id).snapshots().map((s) {
    final Map<String, dynamic>? data = s.data();
    return data == null ? null : CpParcelRequest.fromJson(data, id: s.id);
  });

  /// The offers on the request [requestId] the signed-in customer may read
  /// (phase 5 4), live: every offer for its [sender], else their own.
  static Stream<List<CpParcelOffer>> watchOffers(String requestId, {required bool sender}) {
    final String uid = uidSource();
    if (uid.isEmpty || requestId.isEmpty) return Stream.value(const <CpParcelOffer>[]);
    Query<Map<String, dynamic>> q = _offers.where('requestId', isEqualTo: requestId);
    if (!sender) q = q.where('travellerId', isEqualTo: uid);
    return q.snapshots().map(_offersOf);
  }

  /// The signed-in traveller's offers, live (phase 5 3.4.3).
  static Stream<List<CpParcelOffer>> myOffers() {
    final String uid = uidSource();
    if (uid.isEmpty) return Stream.value(const <CpParcelOffer>[]);
    return _offers.where('travellerId', isEqualTo: uid).snapshots().map(_offersOf);
  }

  /// The signed-in customer posts the shipping request [draft] in the
  /// Carpool section [sectionId] (phase 5 3.4.2): parcels on in the
  /// section, in the customer's own region, its item type still published,
  /// as the server has them now. Returns the request as written. Throws
  /// [CpRideException] when it cannot be posted.
  static Future<CpParcelRequest> postRequest({required CpRequestDraft draft, required String sectionId}) async {
    final String uid = uidSource();
    if (uid.isEmpty) throw StateError('sign_in_required');
    await TransactionGuard.requireOnline();
    final CpSettings s = await settings(sectionId, fresh: true);
    if (!s.parcel.enabled) throw const CpRideException.key("Parcels are not offered in this section.");
    final region = await requestRegion(s);
    if (region == null) throw const CpRideException.key(CpRules.noRegionKey);
    final Map<String, CpItemType> types = await itemTypes(fresh: true);
    final CpRequestDraft d = CpRequestDraft(
      from: draft.from,
      to: draft.to,
      dateFrom: draft.dateFrom,
      dateTo: draft.dateTo,
      // As the admin has it now (published, unit, bag size, maximum).
      type: draft.type == null ? null : types[draft.type!.id],
      quantity: draft.quantity,
      contents: draft.contents,
      budget: draft.budget,
      receiverName: draft.receiverName,
      receiverDigits: draft.receiverDigits,
    );
    final CpProblem? problem = CpRules.requestProblem(d, now: now(), currency: region.currency, regionId: region.regionId);
    if (problem != null) throw CpRideException(problem);
    if (region.dialCode.isEmpty) throw const CpRideException.key(CpRules.noRegionKey);
    final String id = CpRules.newRequestId(now());
    final DocumentReference<Map<String, dynamic>> ref = _requests.doc(id);
    final Map<String, dynamic> data = CpRules.newRequest(id: id, d: d, senderId: uid, sectionId: sectionId, regionId: region.regionId, currency: region.currency, dialCode: region.dialCode);
    try {
      await ref.set(data).timeout(TransactionGuard.firestoreLimit);
    } catch (e) {
      // The answer was lost: the request may be there.
      if (!await _isNow(ref, (x) => x['senderId'] == uid)) rethrow;
    }
    return CpParcelRequest.fromJson({...data, 'createdAt': now(), 'updatedAt': now()}, id: id);
  }

  /// The sender closes their request [requestId] (phase 5 3.4.5) while it
  /// is open. Throws a StateError('not_allowed') once it is not.
  static Future<void> closeRequest(String requestId) async {
    final String uid = uidSource();
    if (uid.isEmpty) throw StateError('sign_in_required');
    await TransactionGuard.requireOnline();
    final DocumentReference<Map<String, dynamic>> ref = _requests.doc(requestId);
    try {
      await _db
          .runTransaction<void>(
            (t) async {
              final snap = await t.get(ref);
              final Map<String, dynamic>? data = snap.data();
              if (data == null ||
                  !CpRules.canCloseRequest(
                    CpParcelRequest.fromJson(data, id: snap.id),
                    uid: uid,
                    now: now(),
                  )) {
                throw StateError('not_allowed');
              }
              t.update(ref, CpRules.requestCloseWrite());
            },
            timeout: TransactionGuard.firestoreLimit,
            maxAttempts: 1,
          )
          .timeout(TransactionGuard.firestoreLimit);
    } on StateError {
      rethrow;
    } catch (e) {
      if (!await _isNow(ref, (d) => d['status'] == CpRequestStatus.cancelled && d['cancelledBy'] == 'sender')) rethrow;
    }
  }

  /// The signed-in traveller offers [price] (the whole parcel) for the
  /// request [requestId] on their ride [ride] with [note] (phase 5 3.4.3):
  /// checked against the request, the section's settings, their documents
  /// and the item type as the server has them now. Their older pending
  /// offer on that request is withdrawn in the same write (one pending
  /// offer per traveller and request). Throws [CpRideException] when the
  /// offer cannot be made.
  static Future<void> makeOffer(String requestId, {required CpRide ride, required num? price, required String note}) async {
    final String uid = uidSource();
    if (uid.isEmpty) throw StateError('sign_in_required');
    await TransactionGuard.requireOnline();
    final snap = await _requests.doc(requestId).get(const GetOptions(source: Source.server)).timeout(TransactionGuard.firestoreLimit);
    final Map<String, dynamic>? data = snap.data();
    if (data == null) throw const CpRideException.key("This request no longer takes offers.");
    final CpParcelRequest r = CpParcelRequest.fromJson(data, id: snap.id);
    final CpSettings s = await settings(r.sectionId, fresh: true);
    final CpProfile me = await myProfileFromServer();
    final Map<String, CpItemType> types = await itemTypes(fresh: true);
    final CpRide? fresh = await CarpoolService.ride(ride.id, fromServer: true);
    final CpProblem? problem = CpRules.offerProblem(r, uid: uid, now: now(), ride: fresh, price: price, note: note, type: types[r.categoryId], settings: s, approved: me.approved);
    if (problem != null) throw CpRideException(problem);
    final older = await _offers
        .where('requestId', isEqualTo: r.id)
        .where('travellerId', isEqualTo: uid)
        .where('status', isEqualTo: CpOfferStatus.pending)
        .get(const GetOptions(source: Source.server))
        .timeout(TransactionGuard.firestoreLimit);
    final String id = CpRules.newOfferId(now());
    final DocumentReference<Map<String, dynamic>> ref = _offers.doc(id);
    final WriteBatch batch = _db.batch();
    for (final d in older.docs) {
      batch.update(d.reference, CpRules.offerWithdrawWrite());
    }
    batch.set(ref, CpRules.newOffer(id: id, r: r, travellerId: uid, rideId: fresh!.id, price: price!, note: note));
    try {
      await batch.commit().timeout(TransactionGuard.firestoreLimit);
    } catch (e) {
      if (!await _isNow(ref, (x) => x['travellerId'] == uid)) rethrow;
    }
  }

  /// The traveller withdraws their offer [offerId] while it is pending
  /// (phase 5 3.4.3). Throws a StateError('not_allowed') once it is not.
  static Future<void> withdrawOffer(String offerId) async {
    final String uid = uidSource();
    if (uid.isEmpty) throw StateError('sign_in_required');
    await TransactionGuard.requireOnline();
    final DocumentReference<Map<String, dynamic>> ref = _offers.doc(offerId);
    try {
      await _db
          .runTransaction<void>(
            (t) async {
              final snap = await t.get(ref);
              final Map<String, dynamic>? data = snap.data();
              if (data == null || !CpRules.canWithdrawOffer(CpParcelOffer.fromJson(data, id: snap.id), uid: uid)) throw StateError('not_allowed');
              t.update(ref, CpRules.offerWithdrawWrite());
            },
            timeout: TransactionGuard.firestoreLimit,
            maxAttempts: 1,
          )
          .timeout(TransactionGuard.firestoreLimit);
    } on StateError {
      rethrow;
    } catch (e) {
      if (!await _isNow(ref, (d) => d['status'] == CpOfferStatus.withdrawn)) rethrow;
    }
  }

  /// What became of the sender's request [requestId] while they pay an
  /// offer on the website, live (phase 5 3.4.4): `{status, bookingId}` once
  /// the server accepted an offer (or the request was closed), null before.
  static Stream<Map<String, dynamic>?> watchRequestOutcome(String requestId) => watchRequest(requestId).map(_requestOutcome);

  /// The same, read once from the server (the page's "I have paid").
  static Future<Map<String, dynamic>?> readRequestOutcome(String requestId) async {
    try {
      final snap = await _requests.doc(requestId).get(const GetOptions(source: Source.server)).timeout(TransactionGuard.readLimit);
      final Map<String, dynamic>? data = snap.data();
      return _requestOutcome(data == null ? null : CpParcelRequest.fromJson(data, id: snap.id));
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic>? _requestOutcome(CpParcelRequest? r) {
    if (r == null || r.status == CpRequestStatus.open) return null;
    return {'status': r.status, 'bookingId': r.bookingId, 'offerId': r.acceptedOfferId};
  }

  // ---------------------------------------------------------------------------
  // Parcels (phase 3)
  // ---------------------------------------------------------------------------

  /// The traveller types the delivery code [code] the receiver gave for the
  /// parcel [bookingId] (phase 3 3.2): 6 digits, written while the parcel is
  /// accepted, not locked and not being checked. Spideli's server checks it
  /// within 10 minutes (delivered, or `deliveryCodeAttempts` + 1). Throws a
  /// StateError('not_allowed') once that is no longer possible.
  static Future<void> enterDeliveryCode(String bookingId, String code) async {
    final String uid = uidSource();
    if (uid.isEmpty) throw StateError('sign_in_required');
    final String digits = code.trim();
    if (!CpRules.validDeliveryCode(digits)) throw const CpRideException.key("The delivery code has 6 digits.");
    await TransactionGuard.requireOnline();
    final DocumentReference<Map<String, dynamic>> ref = _bookings.doc(bookingId);
    try {
      await _db
          .runTransaction<void>(
            (t) async {
              final snap = await t.get(ref);
              final Map<String, dynamic>? data = snap.data();
              if (data == null || !CpRules.canEnterCode(CpBooking.fromJson(data, id: snap.id), uid: uid)) throw StateError('not_allowed');
              t.update(ref, CpRules.deliveryCodeWrite(digits));
            },
            timeout: TransactionGuard.firestoreLimit,
            maxAttempts: 1,
          )
          .timeout(TransactionGuard.firestoreLimit);
    } on StateError {
      rethrow;
    } catch (e) {
      if (!await _isNow(ref, (d) => d['deliveryCodeEntered'] == digits)) rethrow;
    }
  }

  /// The delivery code of the sender's parcel [bookingId], live (phase 3
  /// 3.3): only the sender may read it; null while there is none (or it
  /// cannot be read).
  static Stream<String?> watchParcelCode(String bookingId) {
    if (uidSource().isEmpty || bookingId.isEmpty) return Stream.value(null);
    return _db.collection(CpCollections.parcelCodes).doc(bookingId).snapshots().map((s) {
      final String code = (s.data()?['code'] ?? '').toString().trim();
      return code.isEmpty ? null : code;
    });
  }

  /// The driver starts their ride [rideId] (phase 2 3.2).
  static Future<void> startRide(String rideId) => _rideStep(rideId, CpRideStatus.ongoing, (r, uid) => CpRules.canStart(r, uid: uid, now: now()), CpRules.rideStatusWrite(CpRideStatus.ongoing));

  /// The driver finishes their ride [rideId] (phase 2 3.2): the job then pays
  /// them for the accepted bookings and refunds the unanswered ones.
  static Future<void> finishRide(String rideId) => _rideStep(rideId, CpRideStatus.completed, (r, uid) => CpRules.canFinish(r, uid: uid), CpRules.rideStatusWrite(CpRideStatus.completed));

  /// The driver cancels their ride [rideId] for [reason] (phase 2 3.2):
  /// every paid booking is refunded by the job.
  static Future<void> cancelRide(String rideId, String reason) async {
    final String text = reason.trim();
    if (text.isEmpty || text.length > CpRules.maxCancelReason) throw const CpRideException.key("Say why you cancel the ride.");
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
  // The passenger (phase 2 3.1, 3.3)
  // ---------------------------------------------------------------------------

  /// Whether the signed-in customer may book in the section [sectionId] (Verify
  /// Booking), as the server has it now: null when they may, else the
  /// problem's key.
  static Future<String?> bookingProblem(String sectionId) async {
    final CpSettings s = await settings(sectionId, fresh: true);
    if (!s.bookingNeedsVerification) return null;
    final CpProfile me = await myProfileFromServer();
    return CpRules.mayBook(s, approved: me.approved) ? null : notApprovedKey;
  }

  /// The passenger cancels their booking [bookingId] (phase 2 3.3): open, its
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

  // ---------------------------------------------------------------------------
  // Reviews (phase 1 2.7)
  // ---------------------------------------------------------------------------

  /// Whether the signed-in customer already rated the other person of the
  /// booking [bookingId].
  static Future<bool> hasReviewed(String bookingId) async {
    final String uid = uidSource();
    if (uid.isEmpty || bookingId.isEmpty) return false;
    try {
      final snap = await _reviews.doc(CpRules.reviewId(bookingId, uid)).get().timeout(TransactionGuard.readLimit);
      return snap.exists;
    } catch (e) {
      debugPrint('carpool: review not read (${e.runtimeType})');
      return false;
    }
  }

  /// The signed-in customer rates the other person of [b] ([rating] 1 to 5,
  /// [comment]): the review and the person's rating in one transaction
  /// (phase 1 2.7). Throws a StateError('not_allowed') when the booking does
  /// not allow it, or when it was rated already.
  static Future<void> submitReview(CpBooking b, {required int rating, String comment = ''}) async {
    final String uid = uidSource();
    if (uid.isEmpty) throw StateError('sign_in_required');
    if (rating < 1 || rating > 5) throw const CpRideException.key("Choose from 1 to 5 stars.");
    if (comment.trim().length > CpRules.maxReviewComment) throw const CpRideException.key("The comment is too long.");
    await TransactionGuard.requireOnline();
    final String id = CpRules.reviewId(b.id, uid);
    final DocumentReference<Map<String, dynamic>> ref = _reviews.doc(id);
    try {
      await _db
          .runTransaction<void>(
            (t) async {
              final bookingSnap = await t.get(_bookings.doc(b.id));
              final Map<String, dynamic>? data = bookingSnap.data();
              if (data == null) throw StateError('not_allowed');
              final CpBooking now = CpBooking.fromJson(data, id: bookingSnap.id);
              final rideSnap = await t.get(_rides.doc(now.rideId));
              final Map<String, dynamic>? ride = rideSnap.data();
              if (!CpRules.canReview(
                now,
                ride: ride == null ? null : CpRide.fromJson(ride, id: rideSnap.id),
                uid: uid,
              )) {
                throw StateError('not_allowed');
              }
              if ((await t.get(ref)).exists) throw StateError('not_allowed');
              t.set(ref, CpRules.newReview(b: now, fromId: uid, rating: rating, comment: comment));
              t.update(_users.doc(CpRules.reviewTarget(now, uid)), CpRules.ratingBump(reviewId: id, rating: rating));
            },
            timeout: TransactionGuard.firestoreLimit,
            maxAttempts: 1,
          )
          .timeout(TransactionGuard.firestoreLimit);
    } on StateError {
      rethrow;
    } catch (e) {
      if (!await _isNow(ref, (d) => d['fromId'] == uid)) rethrow;
    }
    _profiles.remove(CpRules.reviewTarget(b, uid));
  }

  // ---------------------------------------------------------------------------
  // SOS and complaints (phase 1 3.7): the existing collections, with the ride
  // ---------------------------------------------------------------------------

  /// Whether the signed-in customer already sent an SOS for the ride [rideId].
  static Future<bool> sosSent(String rideId) async {
    final String uid = uidSource();
    if (uid.isEmpty) return false;
    final snap = await _db.collection(CollectionName.sos).where('rideId', isEqualTo: rideId).where('userId', isEqualTo: uid).limit(1).get().timeout(TransactionGuard.firestoreLimit);
    return snap.docs.isNotEmpty;
  }

  /// Sends an SOS for the ride [r] (`SOS`, as a cab ride's, with `rideId`):
  /// the phone's position when it can be had.
  static Future<void> sendSos(CpRide r, {String bookingId = ''}) async {
    final String uid = uidSource();
    if (uid.isEmpty) throw StateError('sign_in_required');
    await TransactionGuard.requireOnline();
    final ({double latitude, double longitude})? at = await positionSource();
    final DocumentReference<Map<String, dynamic>> ref = _db.collection(CollectionName.sos).doc();
    await ref
        .set({
          'id': ref.id,
          'orderId': r.id,
          'rideId': r.id,
          if (bookingId.isNotEmpty) 'bookingId': bookingId,
          'userId': uid,
          'serviceType': carpoolFlag,
          'regionId': r.regionId,
          'status': 'Initiated',
          'latLong': at == null ? null : {'latitude': at.latitude, 'longitude': at.longitude},
          'createdAt': FieldValue.serverTimestamp(),
        })
        .timeout(TransactionGuard.firestoreLimit);
  }

  /// Whether the signed-in customer already complained about the booking
  /// [bookingId].
  static Future<bool> complaintSent(String bookingId) async {
    final String uid = uidSource();
    if (uid.isEmpty) return false;
    final snap = await _db.collection(CollectionName.complaints).where('bookingId', isEqualTo: bookingId).where('customerId', isEqualTo: uid).limit(1).get().timeout(TransactionGuard.firestoreLimit);
    return snap.docs.isNotEmpty;
  }

  /// The passenger of [b] complains about its driver (`complaints`, as a cab
  /// ride's, with `rideId`).
  static Future<void> sendComplaint(CpBooking b, {required String title, required String description}) async {
    final String uid = uidSource();
    if (uid.isEmpty) throw StateError('sign_in_required');
    if (title.trim().isEmpty) throw const CpRideException.key("Give the complaint a title.");
    if (description.trim().isEmpty) throw const CpRideException.key("Describe what happened.");
    await TransactionGuard.requireOnline();
    final CpProfile driver = await profile(b.driverId);
    final CpProfile me = await profile(uid);
    final DocumentReference<Map<String, dynamic>> ref = _db.collection(CollectionName.complaints).doc();
    await ref
        .set({
          'id': ref.id,
          'createdAt': Timestamp.fromDate(now()),
          'title': title.trim(),
          'description': description.trim(),
          'driverId': b.driverId,
          'driverName': driver.firstName,
          'customerId': uid,
          'customerName': me.firstName,
          'orderId': b.rideId,
          'rideId': b.rideId,
          'bookingId': b.id,
          'serviceType': carpoolFlag,
          'status': 'Initiated',
          if (b.regionId.isNotEmpty) 'regionId': b.regionId,
        })
        .timeout(TransactionGuard.firestoreLimit);
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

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

  static String _ext(File f) {
    final String p = f.path.toLowerCase();
    if (p.endsWith('.png')) return '.png';
    if (p.endsWith('.webp')) return '.webp';
    return '.jpg';
  }

  static Future<String> _upload(File file, String path) async {
    final String ext = _ext(file);
    final String type = ext == '.png' ? 'image/png' : (ext == '.webp' ? 'image/webp' : 'image/jpeg');
    final TaskSnapshot snap = await FirebaseStorage.instance.ref().child(path).putFile(file, SettableMetadata(contentType: type)).timeout(const Duration(minutes: 2));
    return snap.ref.getDownloadURL();
  }

  static Future<({double latitude, double longitude})?> _position() async {
    try {
      final position = await Utils.getCurrentLocation().timeout(const Duration(seconds: 15));
      return position == null ? null : (latitude: position.latitude, longitude: position.longitude);
    } catch (e) {
      debugPrint('carpool: no position for the SOS (${e.runtimeType})');
      return null;
    }
  }
}
