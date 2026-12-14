import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:driver/constant/collection_name.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/models/company_route_model.dart';
import 'package:driver/models/parcel_order_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/services/company_route_rules.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/region_service.dart';
import 'package:driver/utils/transaction_guard.dart';
import 'package:flutter/foundation.dart';

/// Routes between delivery companies (APP-SPEC-CARPOOL-COMPANY-ROUTES-4
/// section 3), the reads and writes of the driver app: company B publishes
/// its routes and answers the handovers it receives, company A hands one of
/// its parcel orders over to a route, B's driver collects the parcel with
/// its QR code. Every write is a transaction checked against the server's
/// data ([CrRules]); the money is the server's (the company:handovers job).
/// Each query has one equality filter (two for the region's routes), so no
/// composite index is needed; sorting is done here.
abstract final class CompanyRouteService {
  static FirebaseFirestore get _db => FireStoreUtils.fireStore;

  /// The signed-in account's uid (tests give their own).
  @visibleForTesting
  static String Function() uidSource = FireStoreUtils.getCurrentUid;

  /// The signed-in account's profile (tests give their own).
  @visibleForTesting
  static UserModel? Function() meSource = () => Constant.userModel;

  /// The clock (tests give their own).
  static DateTime Function() now = DateTime.now;

  static Random random = Random.secure();

  static String get uid => uidSource();

  static UserModel? get me => meSource();

  static CollectionReference<Map<String, dynamic>> get _routes => _db.collection(CrCollections.routes);
  static CollectionReference<Map<String, dynamic>> get _handovers => _db.collection(CrCollections.handovers);

  // ---------------------------------------------------------------------------
  // Who and where
  // ---------------------------------------------------------------------------

  /// The company the signed-in account works for: itself when it is an
  /// owner, else its owner; '' for an independent driver.
  static String companyIdOf(UserModel? me) {
    if (me == null) return '';
    if (me.isOwner == true) return uid;
    return (me.ownerId ?? '').trim();
  }

  /// The signed-in owner is an approved delivery company (D21).
  static bool isApprovedOwner(UserModel? me) => me != null && CrRules.approvedOwner(isOwner: me.isOwner, isDocumentVerify: me.isDocumentVerify, modules: me.serviceModules);

  /// The signed-in account's region: its profile's, else its zone's, else
  /// the one the app found where it is.
  static Future<String> myRegionId() async {
    try {
      final String? id = await RegionService.resolveUserRegionId(me);
      if ((id ?? '').trim().isNotEmpty) return id!.trim();
    } catch (e) {
      debugPrint('company routes: region not resolved (${e.runtimeType})');
    }
    return (RegionService.driverRegionId ?? '').trim();
  }

  /// Routes between companies are offered to the signed-in account: an
  /// approved delivery company ([asOwner]) or a driver of one, in a region
  /// where they are on.
  static Future<bool> offeredToMe({required bool asOwner}) async {
    final UserModel? user = me;
    if (user == null) return false;
    if (asOwner ? !isApprovedOwner(user) : (user.isOwner == true || (user.ownerId ?? '').trim().isEmpty)) return false;
    return (await regionSetting(await myRegionId())).enabled;
  }

  /// `regions/{regionId}.companyRoutes` (spec 2.1); off when the region is
  /// unknown.
  static Future<CrRegionSetting> regionSetting(String regionId, {bool fromServer = false}) async {
    if (regionId.trim().isEmpty) return const CrRegionSetting();
    final snap = await _db.collection(CollectionName.regions).doc(regionId).get(fromServer ? const GetOptions(source: Source.server) : null);
    return CrRegionSetting.fromRegion(snap.data());
  }

  /// A profile as the server has it now; null when there is none.
  static Future<UserModel?> profile(String id, {bool fromServer = false}) async {
    if (id.trim().isEmpty) return null;
    final snap = await _db.collection(CollectionName.users).doc(id).get(fromServer ? const GetOptions(source: Source.server) : null);
    final Map<String, dynamic>? data = snap.data();
    if (data == null) return null;
    return UserModel.fromJson({...data, 'id': data['id'] ?? snap.id});
  }

  /// A company's name: its company name, else the owner's name.
  static String companyName(UserModel? owner) {
    final String company = (owner?.companyName ?? '').trim();
    if (company.isNotEmpty) return company;
    return (owner?.fullName() ?? '').trim();
  }

  /// The profiles of [ids] (once each).
  static Future<Map<String, UserModel>> profiles(Iterable<String> ids) async {
    final Map<String, UserModel> out = {};
    for (final String id in ids.toSet()) {
      if (id.isEmpty) continue;
      try {
        final UserModel? u = await profile(id);
        if (u != null) out[id] = u;
      } catch (e) {
        debugPrint('company routes: profile $id not read (${e.runtimeType})');
      }
    }
    return out;
  }

  /// The signed-in account's wallet balance as the server has it.
  static Future<num> walletBalance() async => (await profile(uid, fromServer: true).timeout(TransactionGuard.firestoreLimit))?.walletAmount ?? 0;

  // ---------------------------------------------------------------------------
  // Company B: its routes (spec 3.1)
  // ---------------------------------------------------------------------------

  /// The signed-in owner's routes, live: published first.
  static Stream<List<CrRoute>> myRoutes() {
    final String me = uid;
    if (me.isEmpty) return Stream.value(const <CrRoute>[]);
    return _routes.where('ownerId', isEqualTo: me).snapshots().map((s) => [for (final d in s.docs) CrRoute.fromJson(d.data(), id: d.id)]..sort(CrRules.routeOrder));
  }

  /// The route [id]; null when it is missing.
  static Future<CrRoute?> route(String id) async {
    if (id.trim().isEmpty) return null;
    final snap = await _routes.doc(id).get();
    final Map<String, dynamic>? data = snap.data();
    return data == null ? null : CrRoute.fromJson(data, id: snap.id);
  }

  /// The route [id], live; null when it is missing.
  static Stream<CrRoute?> watchRoute(String id) => _routes.doc(id).snapshots().map((s) => s.data() == null ? null : CrRoute.fromJson(s.data()!, id: s.id));

  /// Publishes the route [d] of the signed-in owner in [regionId] (paid in
  /// [currency], [decimals] decimals) with the id [id] (the form's, so a
  /// retry never publishes it twice). Throws [CrException].
  static Future<void> publishRoute(CrRouteDraft d, {required String id, required String regionId, required String currency, int decimals = 0}) async {
    final String me = uid;
    if (me.isEmpty) throw const CrException('Please sign in again.');
    await TransactionGuard.requireOnline();
    final UserModel? owner = await profile(me, fromServer: true).timeout(TransactionGuard.firestoreLimit);
    if (!isApprovedOwner(owner)) throw const CrException('Only approved delivery companies can publish routes.');
    final CrRegionSetting setting = await regionSetting(regionId, fromServer: true).timeout(TransactionGuard.firestoreLimit);
    final String? problem = CrRules.routeProblem(d, now: now(), setting: setting, decimals: decimals);
    if (problem != null) throw CrException(problem);
    final DocumentReference<Map<String, dynamic>> ref = _routes.doc(id);
    await _db
        .runTransaction<void>(
          (t) async {
            final snap = await t.get(ref);
            if (snap.exists) return; // published by an earlier attempt
            t.set(ref, CrRules.newRoute(d, id: id, ownerId: me, regionId: regionId, currency: currency));
          },
          timeout: TransactionGuard.firestoreLimit,
          maxAttempts: 1,
        )
        .timeout(TransactionGuard.firestoreLimit);
  }

  /// B cancels ([CrRouteStatus.cancelled]) or completes its route [id].
  static Future<void> setRouteStatus(String id, String status) async {
    final String me = uid;
    if (me.isEmpty) throw const CrException('Please sign in again.');
    await TransactionGuard.requireOnline();
    final DocumentReference<Map<String, dynamic>> ref = _routes.doc(id);
    await _db
        .runTransaction<void>(
          (t) async {
            final snap = await t.get(ref);
            final Map<String, dynamic>? data = snap.data();
            if (data == null) throw const CrException('This route no longer exists.');
            final CrRoute r = CrRoute.fromJson(data, id: snap.id);
            final bool allowed = status == CrRouteStatus.cancelled ? CrRules.canCancelRoute(r, me) : status == CrRouteStatus.completed && CrRules.canCompleteRoute(r, me, now());
            if (!allowed) throw const CrException('This route changed meanwhile: check it again.');
            t.update(ref, CrRules.routeStatusWrite(status));
          },
          timeout: TransactionGuard.firestoreLimit,
          maxAttempts: 1,
        )
        .timeout(TransactionGuard.firestoreLimit);
  }

  // ---------------------------------------------------------------------------
  // Company B: the handovers it receives (spec 3.3)
  // ---------------------------------------------------------------------------

  /// Every handover to the signed-in owner, live: the open ones first.
  static Stream<List<CrHandover>> received() {
    final String me = uid;
    if (me.isEmpty) return Stream.value(const <CrHandover>[]);
    return _handovers.where('toOwnerId', isEqualTo: me).snapshots().map((s) => [for (final d in s.docs) CrHandover.fromJson(d.data(), id: d.id)]..sort(CrRules.handoverOrder));
  }

  /// The handovers to the signed-in owner on its route [routeId], live.
  static Stream<List<CrHandover>> routeHandovers(String routeId) => received().map((all) => all.where((h) => h.routeId == routeId).toList());

  /// B accepts or refuses the request [id]: the status only (the server then
  /// charges A, or refuses it when the room is gone).
  static Future<void> answer(String id, {required bool accept}) async {
    final String me = uid;
    if (me.isEmpty) throw const CrException('Please sign in again.');
    await TransactionGuard.requireOnline();
    final DocumentReference<Map<String, dynamic>> ref = _handovers.doc(id);
    await _db
        .runTransaction<void>(
          (t) async {
            final snap = await t.get(ref);
            final Map<String, dynamic>? data = snap.data();
            if (data == null) throw const CrException('This handover no longer exists.');
            if (!CrRules.canAnswer(CrHandover.fromJson(data, id: snap.id), me)) throw const CrException('This handover changed meanwhile: check it again.');
            t.update(ref, CrRules.statusWrite(accept ? CrHandoverStatus.accepted : CrHandoverStatus.refused));
          },
          timeout: TransactionGuard.firestoreLimit,
          maxAttempts: 1,
        )
        .timeout(TransactionGuard.firestoreLimit);
  }

  /// The signed-in owner's drivers (`users.ownerId == uid`).
  static Future<List<UserModel>> myDrivers() async {
    final String me = uid;
    if (me.isEmpty) return const [];
    final snap = await _db.collection(CollectionName.users).where('ownerId', isEqualTo: me).get();
    return [
      for (final d in snap.docs)
        if (d.data()['isOwner'] != true) UserModel.fromJson({...d.data(), 'id': d.data()['id'] ?? d.id}),
    ]..sort((a, b) => a.fullName().toLowerCase().compareTo(b.fullName().toLowerCase()));
  }

  /// B chooses its driver [driverId] to collect the parcel of [id].
  static Future<void> assignDriver(String id, String driverId) async {
    final String me = uid;
    if (me.isEmpty) throw const CrException('Please sign in again.');
    await TransactionGuard.requireOnline();
    final DocumentReference<Map<String, dynamic>> ref = _handovers.doc(id);
    final DocumentReference<Map<String, dynamic>> driverRef = _db.collection(CollectionName.users).doc(driverId);
    await _db
        .runTransaction<void>(
          (t) async {
            final snap = await t.get(ref);
            final Map<String, dynamic>? data = snap.data();
            if (data == null) throw const CrException('This handover no longer exists.');
            if (!CrRules.canAssignDriver(CrHandover.fromJson(data, id: snap.id), me)) throw const CrException('This handover changed meanwhile: check it again.');
            final driver = await t.get(driverRef);
            if ((driver.data()?['ownerId'] ?? '').toString() != me) throw const CrException('Choose one of your drivers.');
            t.update(ref, CrRules.assignWrite(driverId));
          },
          timeout: TransactionGuard.firestoreLimit,
          maxAttempts: 1,
        )
        .timeout(TransactionGuard.firestoreLimit);
  }

  // ---------------------------------------------------------------------------
  // Company A: hand an order over (spec 3.2)
  // ---------------------------------------------------------------------------

  /// Every handover of the signed-in owner, live: the open ones first.
  static Stream<List<CrHandover>> sent() {
    final String me = uid;
    if (me.isEmpty) return Stream.value(const <CrHandover>[]);
    return _handovers.where('fromOwnerId', isEqualTo: me).snapshots().map((s) => [for (final d in s.docs) CrHandover.fromJson(d.data(), id: d.id)]..sort(CrRules.handoverOrder));
  }

  /// The signed-in owner's handovers of the order [orderId], live.
  static Stream<List<CrHandover>> orderHandovers(String orderId) => sent().map((all) => all.where((h) => h.orderId == orderId).toList());

  /// The published routes of [regionId] (every company's).
  static Future<List<CrRoute>> regionRoutes(String regionId) async {
    if (regionId.trim().isEmpty) return const [];
    final snap = await _routes.where('regionId', isEqualTo: regionId).where('status', isEqualTo: CrRouteStatus.published).get();
    return [for (final d in snap.docs) CrRoute.fromJson(d.data(), id: d.id)];
  }

  /// The published routes of other companies in [regionId] that go [o]'s
  /// way with [weightKg] free, soonest first, with their owners (approved
  /// companies only).
  static Future<List<({CrMatch match, UserModel owner})>> candidates(ParcelOrderModel o, {required num weightKg, required String regionId, double radiusKm = CrRules.defaultRadiusKm}) async {
    final String me = uid;
    final DateTime at = now();
    final List<CrRoute> routes = await regionRoutes(regionId);
    final List<CrMatch> matches = [
      for (final CrRoute r in routes)
        ?CrRules.match(r, myUid: me, regionId: regionId, now: at, weightKg: weightKg, origin: CrRules.originOf(o), destination: CrRules.destinationOf(o), radiusKm: radiusKm),
    ]..sort((a, b) => (a.route.departureAt ?? DateTime(0)).compareTo(b.route.departureAt ?? DateTime(0)));
    final Map<String, UserModel> owners = await profiles(matches.map((m) => m.route.ownerId));
    return [
      for (final CrMatch m in matches)
        if (isApprovedOwner(owners[m.route.ownerId])) (match: m, owner: owners[m.route.ownerId]!),
    ];
  }

  /// Hands the order [o] over to the route [r] for [weightKg] (spec 3.2):
  /// checked against the order, the route and the owner as the server has
  /// them; returns the handover's id. Throws [CrException].
  static Future<String> handOver(ParcelOrderModel o, CrRoute r, num weightKg, {String? id}) async {
    final String me = uid;
    if (me.isEmpty) throw const CrException('Please sign in again.');
    if (weightKg <= 0) throw const CrException('Enter the parcel\'s weight in kg.');
    await TransactionGuard.requireOnline();
    final UserModel? owner = await profile(me, fromServer: true).timeout(TransactionGuard.firestoreLimit);
    if (!isApprovedOwner(owner)) throw const CrException('Only approved delivery companies can hand orders over.');
    if (!(await regionSetting(r.regionId, fromServer: true).timeout(TransactionGuard.firestoreLimit)).enabled) {
      throw const CrException('Routes between companies are not offered in your region.');
    }
    final List<CrHandover> mine = await _handovers
        .where('fromOwnerId', isEqualTo: me)
        .get(const GetOptions(source: Source.server))
        .timeout(TransactionGuard.firestoreLimit)
        .then((s) => [for (final d in s.docs) CrHandover.fromJson(d.data(), id: d.id)]);
    final String handoverId = id ?? CrRules.newHandoverId(now(), random);
    final DocumentReference<Map<String, dynamic>> ref = _handovers.doc(handoverId);
    final DocumentReference<Map<String, dynamic>> orderRef = _db.collection(CollectionName.parcelOrders).doc(o.id);
    final DocumentReference<Map<String, dynamic>> routeRef = _routes.doc(r.id);
    await _db
        .runTransaction<void>(
          (t) async {
            final existing = await t.get(ref);
            if (existing.exists) return; // created by an earlier attempt
            final orderSnap = await t.get(orderRef);
            final Map<String, dynamic>? order = orderSnap.data();
            if (order == null) throw const CrException('This order no longer exists.');
            final ParcelOrderModel fresh = ParcelOrderModel.fromJson({...order, 'id': order['id'] ?? orderSnap.id});
            final String? problem = CrRules.handOverProblem(fresh, uid: me, open: mine);
            if (problem != null) throw CrException(problem);
            final routeSnap = await t.get(routeRef);
            final Map<String, dynamic>? route = routeSnap.data();
            if (route == null) throw const CrException('This route no longer exists.');
            final CrRoute freshRoute = CrRoute.fromJson(route, id: routeSnap.id);
            final bool ok = CrRules.match(freshRoute, myUid: me, regionId: freshRoute.regionId, now: now(), weightKg: weightKg) != null;
            if (!ok) throw const CrException('This route no longer has room for the parcel, or has left.');
            t.set(ref, CrRules.newHandover(id: handoverId, orderId: fresh.id ?? o.id!, route: freshRoute, fromOwnerId: me, weightKg: weightKg));
          },
          timeout: TransactionGuard.firestoreLimit,
          maxAttempts: 1,
        )
        .timeout(TransactionGuard.firestoreLimit);
    return handoverId;
  }

  /// A cancels its handover [id] before B's driver collects the parcel (the
  /// server refunds a paid one).
  static Future<void> cancel(String id) async {
    final String me = uid;
    if (me.isEmpty) throw const CrException('Please sign in again.');
    await TransactionGuard.requireOnline();
    final DocumentReference<Map<String, dynamic>> ref = _handovers.doc(id);
    await _db
        .runTransaction<void>(
          (t) async {
            final snap = await t.get(ref);
            final Map<String, dynamic>? data = snap.data();
            if (data == null) throw const CrException('This handover no longer exists.');
            if (!CrRules.canCancel(CrHandover.fromJson(data, id: snap.id), me)) throw const CrException('This handover can no longer be cancelled.');
            t.update(ref, CrRules.statusWrite(CrHandoverStatus.cancelled));
          },
          timeout: TransactionGuard.firestoreLimit,
          maxAttempts: 1,
        )
        .timeout(TransactionGuard.firestoreLimit);
  }

  // ---------------------------------------------------------------------------
  // B's driver: collect (spec 3.4)
  // ---------------------------------------------------------------------------

  /// The handovers B chose the signed-in driver to collect, live.
  static Stream<List<CrHandover>> toCollect() {
    final String me = uid;
    if (me.isEmpty) return Stream.value(const <CrHandover>[]);
    return _handovers
        .where('assignedDriverId', isEqualTo: me)
        .snapshots()
        .map(
          (s) =>
              [for (final d in s.docs) CrHandover.fromJson(d.data(), id: d.id)].where((h) => h.status == CrHandoverStatus.accepted || h.status == CrHandoverStatus.collected).toList()
                ..sort(CrRules.handoverOrder),
        );
  }

  /// The handover of the scanned order [o] to the signed-in driver's company,
  /// or null: the paid one the order names, else one still waiting.
  static Future<CrHandover?> handoverFor(ParcelOrderModel o) async {
    final String company = companyIdOf(me);
    if (company.isEmpty || (o.id ?? '').isEmpty) return null;
    final String named = (o.companyHandoverId ?? '').trim();
    if (named.isNotEmpty && (o.handedOverToOwnerId ?? '').trim() == company) {
      final snap = await _handovers.doc(named).get();
      if (snap.data() != null) return CrHandover.fromJson(snap.data()!, id: snap.id);
    }
    final snap = await _handovers.where('toOwnerId', isEqualTo: company).get();
    final List<CrHandover> all = [for (final d in snap.docs) CrHandover.fromJson(d.data(), id: d.id)].where((h) => h.orderId == o.id).toList()..sort(CrRules.handoverOrder);
    return all.isEmpty ? null : all.first;
  }

  /// B's driver collects the order [orderId] of the handover [handoverId]:
  /// the handover `collected`, the order theirs with its "Collected" step
  /// (spec 3.4), in one transaction. Throws [CrException].
  static Future<void> collect(String handoverId, String orderId) async {
    final String me = uid;
    final UserModel? driver = CompanyRouteService.me;
    final String company = companyIdOf(driver);
    if (me.isEmpty || driver == null) throw const CrException('Please sign in again.');
    if (company.isEmpty) throw const CrException('Only the drivers of the carrying company can collect this parcel.');
    await TransactionGuard.requireOnline();
    final UserModel? owner = company == me ? driver : await profile(company).timeout(TransactionGuard.firestoreLimit);
    final Map<String, dynamic> event = CrRules.collectedEvent(uid: me, companyName: companyName(owner), at: now());
    final Map<String, dynamic> driverJson = driver.toJson();
    final DocumentReference<Map<String, dynamic>> ref = _handovers.doc(handoverId);
    final DocumentReference<Map<String, dynamic>> orderRef = _db.collection(CollectionName.parcelOrders).doc(orderId);
    await _db
        .runTransaction<void>(
          (t) async {
            final snap = await t.get(ref);
            final Map<String, dynamic>? data = snap.data();
            final orderSnap = await t.get(orderRef);
            final Map<String, dynamic>? order = orderSnap.data();
            final CrHandover? h = data == null ? null : CrHandover.fromJson(data, id: snap.id);
            final CrCollect check = CrRules.collectCheck(h, order == null ? null : {...order, 'id': order['id'] ?? orderSnap.id}, uid: me, companyId: company);
            if (check != CrCollect.ok) throw CrException(collectProblem(check));
            t.update(ref, CrRules.collectHandoverWrite(me));
            t.update(orderRef, CrRules.collectOrderWrite(order!, uid: me, driverJson: driverJson, event: event));
          },
          timeout: TransactionGuard.firestoreLimit,
          maxAttempts: 1,
        )
        .timeout(TransactionGuard.firestoreLimit);
    // The dispatch reads the driver's jobs in progress (best effort).
    unawaited(
      FireStoreUtils.updateUserFields(me, {
        'inProgressOrderID': FieldValue.arrayUnion([orderId]),
      }).catchError((Object e) {
        debugPrint('company routes: job not recorded (${e.runtimeType})');
        return false;
      }),
    );
  }

  /// What [check] tells the driver (translation key).
  static String collectProblem(CrCollect check) => switch (check) {
    CrCollect.ok => '',
    CrCollect.none => 'This parcel is not handed over to your company.',
    CrCollect.notAccepted => 'Your company has not accepted this parcel yet.',
    CrCollect.notPaid => 'Wait until Spideli takes the payment (within 10 minutes), then scan again.',
    CrCollect.otherDriver => 'Your company chose another driver to collect this parcel.',
    CrCollect.collected => 'This parcel is already collected.',
    CrCollect.ended => 'This handover is closed: nothing to collect.',
    CrCollect.orderEnded => 'This order is completed or cancelled.',
  };
}
