import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:driver/constant/collection_name.dart';
import 'package:driver/models/real_estate_model.dart';
import 'package:driver/models/real_estate_records.dart';
import 'package:driver/services/real_estate_owner_service.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/real_estate_records_rules.dart';
import 'package:driver/utils/transaction_guard.dart';
import 'package:flutter/foundation.dart';
import 'package:driver/utils/replay_latest.dart';

/// Spideli Real Estate, phase 2 (10 Dec 2026), the owner mode of the Driver
/// app: RE4 the agencies managing the owner's properties (ask, withdraw,
/// take back), RE5 their leases and rents (read only), RE5b the repairs to
/// approve and the tenants' reports (read only), RE6 their projects (accept
/// or refuse an agency's project; everything else read only) and RE9 the
/// monthly statement (read only, rebuilt from the records).
///
/// Every query has one equality filter, `ownerId == uid` or the project's
/// id (no composite index); sorting and filtering are done here.
abstract final class ReOwnerRecordsService {
  static FirebaseFirestore get _db => FireStoreUtils.fireStore;

  /// The signed-in owner's uid (tests give their own).
  @visibleForTesting
  static String Function() uidSource = FireStoreUtils.getCurrentUid;

  /// The clock (tests give their own).
  static DateTime Function() now = DateTime.now;

  static String get uid => uidSource();

  static Stream<List<T>> _mine<T>(String collection, T Function(Map<String, dynamic> json, String id) parse, int Function(T a, T b) order) {
    final String me = uid;
    if (me.isEmpty) return Stream.value(<T>[]);
    return _db.collection(collection).where('ownerId', isEqualTo: me).snapshots().map((s) => [for (final d in s.docs) parse(d.data(), d.id)]..sort(order)).replayLatest();
  }

  static Future<List<T>> _mineOnce<T>(String collection, T Function(Map<String, dynamic> json, String id) parse) async {
    final String me = uid;
    if (me.isEmpty) return <T>[];
    final snap = await _db.collection(collection).where('ownerId', isEqualTo: me).get();
    return [for (final d in snap.docs) parse(d.data(), d.id)];
  }

  // ---------------------------------------------------------------------------
  // RE4: agency management
  // ---------------------------------------------------------------------------

  /// The owner's mandates, live: open ones first, then the newest.
  static Stream<List<ReMandate>> myMandates() => _mine(ReCollections.mandates, (j, id) => ReMandate.fromJson(j, id: id), ReMandateRules.listOrder);

  /// The agencies offered for [p] (RE4 3.1 2), by name.
  static Future<List<ReAgency>> agenciesFor(ReProperty p) async {
    if (p.sectionId.isEmpty) return const [];
    final snap = await _db.collection(ReCollections.agencies).where('sectionId', isEqualTo: p.sectionId).get();
    return [for (final d in snap.docs) ReAgency.fromJson(d.data(), id: d.id)].where((a) => ReMandateRules.offers(a, p)).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  /// The agency [id] (its name on a property it manages); null when there is
  /// none or it cannot be read.
  static Future<ReAgency?> agency(String id) async {
    if (id.isEmpty) return null;
    try {
      final snap = await _db.collection(ReCollections.agencies).doc(id).get();
      final Map<String, dynamic>? data = snap.data();
      return data == null ? null : ReAgency.fromJson(data, id: snap.id);
    } on FirebaseException catch (e) {
      debugPrint('real estate: agency not read (${e.code})');
      return null;
    }
  }

  /// The region's notice in days (RE4 2.4; missing: 30). [fromServer]: the
  /// notice written is the server's.
  static Future<int> noticeDays(String regionId, {bool fromServer = false}) async => (await RealEstateOwnerService.settings(regionId, fromServer: fromServer)).mandateNoticeDays;

  /// Asks [agency] to manage [property] (RE4 3.1 4), the fee the owner
  /// accepted on screen ([feeShown]) checked against the agency as the
  /// server has it now. Online only; when the answer is lost, the mandate is
  /// read back. Returns its id. Throws [ReOwnerException].
  static Future<String> handToAgency({required ReProperty property, required ReAgency agency, required bool feeAccepted, required num? feeShown}) async {
    final String me = uid;
    if (me.isEmpty) throw const ReOwnerException('Please sign in again.');
    await TransactionGuard.requireOnline();
    const GetOptions server = GetOptions(source: Source.server);
    final propertySnap = await _db.collection(ReCollections.properties).doc(property.id).get(server).timeout(TransactionGuard.firestoreLimit);
    final agencySnap = await _db.collection(ReCollections.agencies).doc(agency.id).get(server).timeout(TransactionGuard.firestoreLimit);
    final mandatesSnap = await _db.collection(ReCollections.mandates).where('ownerId', isEqualTo: me).get(server).timeout(TransactionGuard.firestoreLimit);
    final ReProperty? p = propertySnap.data() == null ? null : ReProperty.fromJson(propertySnap.data()!, id: propertySnap.id);
    final ReAgency? a = agencySnap.data() == null ? null : ReAgency.fromJson(agencySnap.data()!, id: agencySnap.id);
    final List<ReMandate> mine = [for (final d in mandatesSnap.docs) ReMandate.fromJson(d.data(), id: d.id)];
    final ReMandateProblem? problem = ReMandateRules.handProblem(property: p, agency: a, uid: me, mandates: mine, feeAccepted: feeAccepted, feeShown: feeShown);
    if (problem != null) throw ReOwnerException(problem.message);
    final String id = ReMandateRules.newMandateId(now());
    final DocumentReference<Map<String, dynamic>> ref = _db.collection(ReCollections.mandates).doc(id);
    final Map<String, dynamic> data = ReMandateRules.newMandate(id: id, property: p!, agency: a!, uid: me, now: now());
    try {
      await _db.runTransaction<void>((t) async {
        t.set(ref, data);
      }, timeout: TransactionGuard.firestoreLimit, maxAttempts: 1).timeout(TransactionGuard.firestoreLimit);
    } catch (e) {
      // The answer was lost: the mandate may be there.
      if (!await _isMine(ref, me)) rethrow;
    }
    return id;
  }

  static Future<bool> _isMine(DocumentReference<Map<String, dynamic>> ref, String me) async {
    try {
      final snap = await ref.get(const GetOptions(source: Source.server)).timeout(TransactionGuard.readLimit);
      return snap.exists && snap.data()?['ownerId'] == me;
    } catch (_) {
      return false;
    }
  }

  /// Runs [write] on the mandate [id] as the server has it, when [allowed]
  /// still holds. Throws [ReOwnerException] when it changed meanwhile.
  static Future<void> _changeMandate(String id, bool Function(ReMandate m, String uid) allowed, Map<String, dynamic> Function(ReMandate m) write) async {
    final String me = uid;
    if (me.isEmpty) throw const ReOwnerException('Please sign in again.');
    await TransactionGuard.requireOnline();
    final DocumentReference<Map<String, dynamic>> ref = _db.collection(ReCollections.mandates).doc(id);
    await _db.runTransaction<void>((t) async {
      final snap = await t.get(ref);
      final Map<String, dynamic>? data = snap.data();
      if (data == null) throw ReOwnerException(ReMandateProblem.notAllowed.message);
      final ReMandate fresh = ReMandate.fromJson(data, id: snap.id);
      if (!allowed(fresh, me)) throw ReOwnerException(ReMandateProblem.notAllowed.message);
      t.update(ref, write(fresh));
    }, timeout: TransactionGuard.firestoreLimit, maxAttempts: 1).timeout(TransactionGuard.firestoreLimit);
  }

  /// "Withdraw the request" (RE4 3.1), only while it waits for the agency.
  static Future<void> withdraw(ReMandate m) => _changeMandate(m.id, ReMandateRules.canWithdraw, (fresh) => ReMandateRules.withdrawWrite(fresh, now()));

  /// "Take the property back" (RE4 3.1), only while the agency manages it:
  /// the notice of the region as the server has it now. Returns the days.
  static Future<int> takeBack(ReMandate m, {required String reason}) async {
    if (reason.trim().length > ReMandateRules.reasonMax) throw ReOwnerException(ReMandateProblem.reasonTooLong.message);
    await TransactionGuard.requireOnline();
    final int days = await noticeDays(m.regionId, fromServer: true).timeout(TransactionGuard.firestoreLimit);
    await _changeMandate(m.id, ReMandateRules.canTakeBack, (fresh) => ReMandateRules.takeBackWrite(fresh, noticeDays: days, reason: reason, now: now()));
    return days;
  }

  // ---------------------------------------------------------------------------
  // RE5: leases and rents (read only)
  // ---------------------------------------------------------------------------

  /// The leases of the owner's properties, live: waiting first, then the
  /// newest.
  static Stream<List<ReLease>> myLeases() => _mine(ReCollections.leases, (j, id) => ReLease.fromJson(j, id: id), ReLeaseRules.listOrder);

  /// Their rents, live, the newest month first.
  static Stream<List<ReLeaseRent>> myRents() => _mine(ReCollections.rents, (j, id) => ReLeaseRent.fromJson(j, id: id), ReLeaseRules.rentsNewestFirst);

  // ---------------------------------------------------------------------------
  // RE5b: repairs and reports
  // ---------------------------------------------------------------------------

  /// The repairs on the owner's properties, live: waiting for them first.
  static Stream<List<ReRepair>> myRepairs() => _mine(ReCollections.repairs, (j, id) => ReRepair.fromJson(j, id: id), ReRepairRules.listOrder);

  /// The tenants' reports on the owner's properties, live: open ones first.
  static Stream<List<ReTicket>> reportsOnMyProperties() => _mine(ReCollections.tickets, (j, id) => ReTicket.fromJson(j, id: id), ReTicketRules.listOrder);

  /// Approves or refuses the repair [r] (RE5b 3.3), only while it waits for
  /// the owner as the server has it. Throws [ReOwnerException].
  static Future<void> answerRepair(ReRepair r, {required bool approve, required String note}) async {
    final String me = uid;
    if (me.isEmpty) throw const ReOwnerException('Please sign in again.');
    final ReRepairProblem? early = ReRepairRules.answerProblem(r, me, approve: approve, note: note);
    if (early != null) throw ReOwnerException(early.message);
    await TransactionGuard.requireOnline();
    final DocumentReference<Map<String, dynamic>> ref = _db.collection(ReCollections.repairs).doc(r.id);
    await _db.runTransaction<void>((t) async {
      final snap = await t.get(ref);
      final Map<String, dynamic>? data = snap.data();
      if (data == null) throw ReOwnerException(ReRepairProblem.notWaiting.message);
      final ReRepair fresh = ReRepair.fromJson(data, id: snap.id);
      final ReRepairProblem? problem = ReRepairRules.answerProblem(fresh, me, approve: approve, note: note);
      if (problem != null) throw ReOwnerException(problem.message);
      t.update(ref, approve ? ReRepairRules.approveWrite(fresh, note: note) : ReRepairRules.refuseWrite(note: note));
    }, timeout: TransactionGuard.firestoreLimit, maxAttempts: 1).timeout(TransactionGuard.firestoreLimit);
  }

  // ---------------------------------------------------------------------------
  // RE6: projects
  // ---------------------------------------------------------------------------

  /// The owner's projects, live: waiting for their answer first.
  static Stream<List<ReProject>> myProjects() => _mine(ReCollections.projects, (j, id) => ReProject.fromJson(j, id: id), ReProjectRules.ownerOrder);

  /// The project [id], live (null once gone or not readable).
  static Stream<ReProject?> project(String id) {
    if (id.isEmpty) return Stream.value(null);
    return _db.collection(ReCollections.projects).doc(id).snapshots().map((s) => s.data() == null ? null : ReProject.fromJson(s.data()!, id: s.id)).replayLatest();
  }

  /// Accepts or refuses the agency's project [p] (RE6 4.2), only while it
  /// still waits as the server has it. Throws [ReOwnerException].
  static Future<void> answerProject(ReProject p, {required bool accept}) async {
    final String me = uid;
    if (me.isEmpty) throw const ReOwnerException('Please sign in again.');
    await TransactionGuard.requireOnline();
    final DocumentReference<Map<String, dynamic>> ref = _db.collection(ReCollections.projects).doc(p.id);
    await _db.runTransaction<void>((t) async {
      final snap = await t.get(ref);
      final Map<String, dynamic>? data = snap.data();
      if (data == null || !ReProjectRules.canAnswer(ReProject.fromJson(data, id: snap.id), me)) throw const ReOwnerException('This project was already answered.');
      t.update(ref, ReProjectRules.ownerAnswerWrite(accept: accept));
    }, timeout: TransactionGuard.firestoreLimit, maxAttempts: 1).timeout(TransactionGuard.firestoreLimit);
  }

  /// The project's private timeline (RE6 2.2), the latest first.
  static Stream<List<ReProjectUpdate>> projectUpdates(String projectId) =>
      _db.collection(ReCollections.projectUpdates).where('projectId', isEqualTo: projectId).snapshots().map((s) => [for (final d in s.docs) ReProjectUpdate.fromJson(d.data(), id: d.id)]..sort(ReProjectRules.updatesLatestFirst)).replayLatest();

  /// The project's spending (RE6 2.3), the latest first.
  static Stream<List<ReProjectExpense>> projectExpenses(String projectId) =>
      _db.collection(ReCollections.projectExpenses).where('projectId', isEqualTo: projectId).snapshots().map((s) => [for (final d in s.docs) ReProjectExpense.fromJson(d.data(), id: d.id)]..sort(ReProjectRules.expensesLatestFirst)).replayLatest();

  /// The project's units (RE6 2.4).
  static Stream<List<RePresaleUnit>> projectUnits(String projectId) =>
      _db.collection(ReCollections.presaleUnits).where('projectId', isEqualTo: projectId).snapshots().map((s) => [for (final d in s.docs) RePresaleUnit.fromJson(d.data(), id: d.id)]..sort(ReProjectRules.unitOrder)).replayLatest();

  /// The reservations of the owner's project [projectId], the latest first
  /// (read on `ownerId`, then kept to the project).
  static Stream<List<ReReservation>> projectReservations(String projectId) => _mine(ReCollections.reservations, (j, id) => ReReservation.fromJson(j, id: id), ReProjectRules.reservationsLatestFirst)
      .map((list) => list.where((r) => r.projectId == projectId).toList());

  /// The Store panel's address (`settings/Version.storeUrl`, as the Store
  /// app reads it), without a trailing slash; '' when it is not set.
  static Future<String> storePanelUrl() async {
    final snap = await _db.collection(CollectionName.settings).doc('Version').get();
    return (snap.data()?['storeUrl'] ?? '').toString().trim().replaceFirst(RegExp(r'/+$'), '');
  }

  // ---------------------------------------------------------------------------
  // RE9: the monthly statement
  // ---------------------------------------------------------------------------

  /// The owner's statement of [month] ("2026-12"), rebuilt from their rents,
  /// leases, mandates and repairs (RE9 2, D32).
  static Future<ReStatement> statement(String month) async {
    final String me = uid;
    if (me.isEmpty) return ReStatement(month: month);
    final results = await Future.wait([
      _mineOnce(ReCollections.rents, (j, id) => ReLeaseRent.fromJson(j, id: id)),
      _mineOnce(ReCollections.leases, (j, id) => ReLease.fromJson(j, id: id)),
      _mineOnce(ReCollections.mandates, (j, id) => ReMandate.fromJson(j, id: id)),
      _mineOnce(ReCollections.repairs, (j, id) => ReRepair.fromJson(j, id: id)),
    ]);
    final List<ReLeaseRent> rents = results[0].cast<ReLeaseRent>();
    final List<ReLease> leases = results[1].cast<ReLease>();
    final List<ReMandate> mandates = results[2].cast<ReMandate>();
    final List<ReRepair> repairs = results[3].cast<ReRepair>();
    return ReStatementRules.build(
      month: month,
      uid: me,
      rents: rents,
      leases: {for (final l in leases) l.id: l},
      mandates: {for (final m in mandates) m.id: m},
      repairs: repairs,
    );
  }
}
