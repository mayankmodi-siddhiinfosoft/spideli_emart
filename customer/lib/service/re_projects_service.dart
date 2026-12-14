import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/collection_name.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/models/real_estate_model.dart';
import 'package:customer/models/real_estate_records.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/real_estate_records_rules.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/foundation.dart';
import 'package:customer/utils/replay_latest.dart';

/// A reservation the rules stop (RE6 3.3), before anything is written.
class ReReservationException implements Exception {
  final ReReservationProblem problem;

  const ReReservationException(this.problem);

  @override
  String toString() => 'ReReservationException(${problem.name})';
}

/// A public project on the Real Estate home (RE6 3.1): the project, its
/// available units and the lowest available price.
class ReProjectCard {
  final ReProject project;
  final int available;
  final num? from;

  const ReProjectCard({required this.project, required this.available, this.from});
}

/// Spideli Real Estate, RE6 (APP-SPEC-RE6-PROJECTS-PRESALES section 3): the
/// customer's side. It reads the public projects of the section and their
/// units, and the customer's reservations; it writes only the customer's
/// reservation requests (create, cancel while asked). Nothing is paid on
/// Spideli: the agency or the owner contacts the customer.
abstract final class ReProjectsService {
  static FirebaseFirestore get _db => FireStoreUtils.fireStore;

  /// The signed-in customer's uid (tests give their own).
  @visibleForTesting
  static String Function() uidSource = FireStoreUtils.getCurrentUid;

  /// The clock (tests give their own).
  static DateTime Function() now = DateTime.now;

  /// The customer's regions (tests give their own).
  @visibleForTesting
  static List<String> Function() regionsSource = () => RegionService.customerRegionIds;

  static String get uid => uidSource();

  /// The public projects of the section [sectionId] in the customer's
  /// regions with their units (RE6 3.1), under construction first, then the
  /// latest. The query names the public fields (the rules list only those):
  /// accepted by the owner, not hidden, active or completed.
  static Future<List<ReProjectCard>> projects(String sectionId) async {
    if (sectionId.isEmpty) return const [];
    await RegionService.ensureLoaded();
    final results = await Future.wait([
      _db
          .collection(ReCollections.projects)
          .where('sectionId', isEqualTo: sectionId)
          .where('ownerStatus', isEqualTo: ReOwnerStatus.accepted)
          .where('hidden', isNull: true)
          .where('status', whereIn: const [ReProjectStatus.active, ReProjectStatus.completed])
          .get(),
      _db.collection(ReCollections.presaleUnits).where('sectionId', isEqualTo: sectionId).get(),
    ]);
    final List<String> regions = regionsSource();
    final List<ReProject> projects = [for (final d in results[0].docs) ReProject.fromJson(d.data(), id: d.id)].where((p) => ReProjectRules.listed(p, sectionId: sectionId, customerRegions: regions)).toList()
      ..sort(ReProjectRules.homeOrder);
    final Map<String, List<RePresaleUnit>> units = {};
    for (final d in results[1].docs) {
      final RePresaleUnit u = RePresaleUnit.fromJson(d.data(), id: d.id);
      units.putIfAbsent(u.projectId, () => []).add(u);
    }
    return [
      for (final ReProject p in projects)
        () {
          final s = ReProjectRules.unitsSummary(units[p.id] ?? const []);
          return ReProjectCard(project: p, available: s.available, from: s.from);
        }(),
    ];
  }

  /// The project [id], live; null once it is gone or no longer public (the
  /// rules then refuse it).
  static Stream<ReProject?> project(String id) {
    if (id.isEmpty) return Stream.value(null);
    return _db.collection(ReCollections.projects).doc(id).snapshots().transform(StreamTransformer<DocumentSnapshot<Map<String, dynamic>>, ReProject?>.fromHandlers(
          handleData: (s, sink) => sink.add(s.data() == null ? null : ReProject.fromJson(s.data()!, id: s.id)),
          handleError: (Object e, StackTrace st, sink) {
            // No longer public: the rules refuse it.
            if (e is FirebaseException && e.code == 'permission-denied') {
              sink.add(null);
            } else {
              sink.addError(e, st);
            }
          },
        )).replayLatest();
  }

  /// The project [id] as the server has it now; null when it is no longer
  /// public.
  static Future<ReProject?> readProject(String id) async {
    if (id.isEmpty) return null;
    try {
      final snap = await _db.collection(ReCollections.projects).doc(id).get(const GetOptions(source: Source.server)).timeout(TransactionGuard.readLimit);
      return snap.data() == null ? null : ReProject.fromJson(snap.data()!, id: snap.id);
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') return null;
      rethrow;
    }
  }

  /// The project's units, live: available first, then the cheapest.
  static Stream<List<RePresaleUnit>> units(String projectId) =>
      _db.collection(ReCollections.presaleUnits).where('projectId', isEqualTo: projectId).snapshots().map((s) => [for (final d in s.docs) RePresaleUnit.fromJson(d.data(), id: d.id)]..sort(ReProjectRules.unitOrder)).replayLatest();

  /// The customer's reservations, live, the latest first.
  static Stream<List<ReReservation>> myReservations() {
    final String me = uid;
    if (me.isEmpty) return Stream.value(const <ReReservation>[]);
    return _db.collection(ReCollections.reservations).where('clientId', isEqualTo: me).snapshots().map((s) => [for (final d in s.docs) ReReservation.fromJson(d.data(), id: d.id)]..sort(ReProjectRules.reservationsLatestFirst)).replayLatest();
  }

  /// Asks to reserve [unit] of [project] (RE6 3.3), after the rules checked
  /// against the project, the unit, the customer's reservations, their
  /// account's agency and the project's agency as the server has them now.
  /// The unit is not changed. Online only; when the answer is lost, the
  /// reservation is read back. Returns its id. Throws
  /// [ReReservationException].
  static Future<String> reserve({required ReProject project, required RePresaleUnit unit, required String message}) async {
    final String me = uid;
    if (me.isEmpty) throw const ReReservationException(ReReservationProblem.signIn);
    await TransactionGuard.requireOnline();
    const GetOptions server = GetOptions(source: Source.server);
    final ReProject? fresh = await readProject(project.id);
    if (fresh == null) throw const ReReservationException(ReReservationProblem.projectClosed);
    final unitSnap = await _db.collection(ReCollections.presaleUnits).doc(unit.id).get(server).timeout(TransactionGuard.firestoreLimit);
    final RePresaleUnit? u = unitSnap.data() == null ? null : RePresaleUnit.fromJson(unitSnap.data()!, id: unitSnap.id);
    final mineSnap = await _db.collection(ReCollections.reservations).where('clientId', isEqualTo: me).get(server).timeout(TransactionGuard.firestoreLimit);
    final List<ReReservation> mine = [for (final d in mineSnap.docs) ReReservation.fromJson(d.data(), id: d.id)];
    final userSnap = await _db.collection(CollectionName.users).doc(me).get(server).timeout(TransactionGuard.firestoreLimit);
    final String userAgencyId = (userSnap.data()?['agencyId'] ?? '').toString().trim();
    String agencyAuthorId = '';
    if (fresh.agencyId.isNotEmpty) {
      final agencySnap = await _db.collection(ReCollections.agencies).doc(fresh.agencyId).get(server).timeout(TransactionGuard.firestoreLimit);
      agencyAuthorId = (agencySnap.data()?['authorId'] ?? '').toString().trim();
    }
    final ReReservationProblem? problem = ReProjectRules.reservationProblem(
      project: fresh,
      unit: u,
      uid: me,
      userAgencyId: userAgencyId,
      agencyAuthorId: agencyAuthorId,
      mine: mine,
      message: message,
    );
    if (problem != null) throw ReReservationException(problem);
    final String id = ReProjectRules.newReservationId(now());
    final DocumentReference<Map<String, dynamic>> ref = _db.collection(ReCollections.reservations).doc(id);
    final Map<String, dynamic> data = ReProjectRules.newReservation(id: id, unit: u!, project: fresh, uid: me, clientName: (Constant.userModel?.fullName() ?? '').trim(), message: message);
    try {
      await _db.runTransaction<void>((t) async {
        t.set(ref, data);
      }, timeout: TransactionGuard.firestoreLimit, maxAttempts: 1).timeout(TransactionGuard.firestoreLimit);
    } catch (e) {
      // The answer was lost: the reservation may be there.
      if (!await _isMine(ref, me)) rethrow;
    }
    return id;
  }

  static Future<bool> _isMine(DocumentReference<Map<String, dynamic>> ref, String me) async {
    try {
      final snap = await ref.get(const GetOptions(source: Source.server)).timeout(TransactionGuard.readLimit);
      return snap.exists && snap.data()?['clientId'] == me;
    } catch (_) {
      return false;
    }
  }

  /// Cancels the customer's reservation [r] (RE6 3.4), only while it is
  /// still asked as the server has it. Throws a StateError('not_requested')
  /// once the agency or the owner answered it.
  static Future<void> cancel(ReReservation r) async {
    final String me = uid;
    if (me.isEmpty) throw StateError('sign_in_required');
    await TransactionGuard.requireOnline();
    final DocumentReference<Map<String, dynamic>> ref = _db.collection(ReCollections.reservations).doc(r.id);
    await _db.runTransaction<void>((t) async {
      final snap = await t.get(ref);
      final Map<String, dynamic>? data = snap.data();
      if (data == null || !ReProjectRules.canCancel(ReReservation.fromJson(data, id: snap.id), me)) throw StateError('not_requested');
      t.update(ref, ReProjectRules.cancelWrite());
    }, timeout: TransactionGuard.firestoreLimit, maxAttempts: 1).timeout(TransactionGuard.firestoreLimit);
  }
}
