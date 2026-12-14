import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/real_estate_model.dart';
import 'package:customer/models/real_estate_records.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/real_estate_records_rules.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:customer/utils/replay_latest.dart';

/// A report or a reply the rules stop (RE5b 3.1, 3.2), before anything is
/// written or sent.
class ReTicketException implements Exception {
  final ReTicketProblem problem;

  const ReTicketException(this.problem);

  @override
  String toString() => 'ReTicketException(${problem.name})';
}

/// Spideli Real Estate, RE5 and RE5b (APP-SPEC-RE5-LEASES-RENT,
/// APP-SPEC-RE5b-REPAIRS): the tenant's side. It reads the tenant's leases,
/// rents and reports (`tenantId == uid`: one equality filter, sorted here)
/// and writes only the tenant's reports (create, reply, close). Leases and
/// rents are answered and paid on the website's pages (the app never writes
/// them).
abstract final class ReRentalsService {
  static FirebaseFirestore get _db => FireStoreUtils.fireStore;

  /// The signed-in tenant's uid (tests give their own).
  @visibleForTesting
  static String Function() uidSource = FireStoreUtils.getCurrentUid;

  /// The clock (tests give their own).
  static DateTime Function() now = DateTime.now;

  /// Uploads a photo to Storage [path] and returns its link (tests give
  /// their own).
  @visibleForTesting
  static Future<String> Function(File file, String path) upload = _upload;

  static String get uid => uidSource();

  static Stream<List<T>> _mine<T>(String collection, T Function(Map<String, dynamic> json, String id) parse, int Function(T a, T b) order) {
    final String me = uid;
    if (me.isEmpty) return Stream.value(<T>[]);
    return _db.collection(collection).where('tenantId', isEqualTo: me).snapshots().map((s) => [for (final d in s.docs) parse(d.data(), d.id)]..sort(order)).replayLatest();
  }

  static Stream<T?> _one<T>(String collection, String id, T Function(Map<String, dynamic> json, String id) parse) {
    if (id.isEmpty) return Stream.value(null);
    return _db.collection(collection).doc(id).snapshots().map((s) => s.data() == null ? null : parse(s.data()!, s.id)).replayLatest();
  }

  static Future<T?> _read<T>(String collection, String id, T Function(Map<String, dynamic> json, String id) parse) async {
    if (id.isEmpty) return null;
    try {
      final snap = await _db.collection(collection).doc(id).get(const GetOptions(source: Source.server)).timeout(TransactionGuard.readLimit);
      return snap.data() == null ? null : parse(snap.data()!, snap.id);
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') return null;
      rethrow;
    }
  }

  // ---------------------------------------------------------------------------
  // RE5: leases and rents (read only)
  // ---------------------------------------------------------------------------

  /// The tenant's leases, live: waiting for them first, then the newest.
  static Stream<List<ReLease>> myLeases() => _mine(ReCollections.leases, (j, id) => ReLease.fromJson(j, id: id), ReLeaseRules.listOrder);

  /// The lease [id], live (null once gone or not readable).
  static Stream<ReLease?> lease(String id) => _one(ReCollections.leases, id, (j, id) => ReLease.fromJson(j, id: id));

  /// The lease [id] as the server has it now.
  static Future<ReLease?> readLease(String id) => _read(ReCollections.leases, id, (j, id) => ReLease.fromJson(j, id: id));

  /// The tenant's rents, live, the newest month first.
  static Stream<List<ReLeaseRent>> myRents() => _mine(ReCollections.rents, (j, id) => ReLeaseRent.fromJson(j, id: id), ReLeaseRules.rentsNewestFirst);

  /// The rent [id], live.
  static Stream<ReLeaseRent?> rent(String id) => _one(ReCollections.rents, id, (j, id) => ReLeaseRent.fromJson(j, id: id));

  /// The rent [id] as the server has it now (a push opens it while it is to
  /// pay, else its lease).
  static Future<ReLeaseRent?> readRent(String id) => _read(ReCollections.rents, id, (j, id) => ReLeaseRent.fromJson(j, id: id));

  /// The region of each rent's wallet line (RE5 2.3: `order_id` the rent's id,
  /// no `regionId`), by order id; a rent it cannot read is left out.
  static Future<Map<String, String>> walletOrderRegions(Iterable<WalletTransactionModel> lines) async {
    final Set<String> ids = {
      for (final WalletTransactionModel l in lines)
        if ((l.regionId ?? '').trim().isEmpty && ReRentWalletLine.isRentOrder(l.orderId)) l.orderId!.trim(),
    };
    final Map<String, String> out = {};
    await Future.wait([
      for (final String id in ids)
        _db.collection(ReCollections.rents).doc(id).get().then((snap) {
          final String region = (snap.data()?['regionId'] ?? '').toString().trim();
          if (region.isNotEmpty) out[id] = region;
        }).catchError((Object e) => debugPrint('ReRentalsService.walletOrderRegions $id: $e')),
    ]);
    return out;
  }

  // ---------------------------------------------------------------------------
  // RE5b: the tenant's reports
  // ---------------------------------------------------------------------------

  /// The tenant's reports, live: open ones first.
  static Stream<List<ReTicket>> myTickets() => _mine(ReCollections.tickets, (j, id) => ReTicket.fromJson(j, id: id), ReTicketRules.listOrder);

  /// The report [id], live.
  static Stream<ReTicket?> ticket(String id) => _one(ReCollections.tickets, id, (j, id) => ReTicket.fromJson(j, id: id));

  static String _ext(File f) {
    final String p = f.path.toLowerCase();
    if (p.endsWith('.png')) return '.png';
    if (p.endsWith('.webp')) return '.webp';
    return '.jpg';
  }

  static Future<String> _upload(File file, String path) async {
    final String ext = _ext(file);
    final String type = ext == '.png' ? 'image/png' : (ext == '.webp' ? 'image/webp' : 'image/jpeg');
    final TaskSnapshot snap = await FirebaseStorage.instance.ref().child('$path$ext').putFile(file, SettableMetadata(contentType: type)).timeout(const Duration(minutes: 2));
    return snap.ref.getDownloadURL();
  }

  /// The photos of [ticketId] in the tenant's folder (RE5b 3.1:
  /// `real_estate/tickets/{uid}/`), uploaded one after the other.
  static Future<List<String>> _photos(List<File> files, String me, String name) async {
    final List<String> out = [];
    for (int i = 0; i < files.length; i++) {
      out.add(await upload(files[i], 'real_estate/tickets/$me/${name}_$i'));
    }
    return out;
  }

  /// Reports a problem on the tenant's [lease] (RE5b 3.1), checked against
  /// the lease as the server has it now: the photos first, then the report
  /// in one transaction. Online only; when the answer is lost, the report is
  /// read back. Returns its id. Throws [ReTicketException].
  static Future<String> report({required ReLease lease, required String kind, required String title, required String description, required bool urgent, required List<File> photos}) async {
    final String me = uid;
    if (me.isEmpty) throw StateError('sign_in_required');
    final ReTicketProblem? early = ReTicketRules.reportProblem(lease: lease, uid: me, kind: kind, title: title, description: description, photos: photos.length);
    if (early != null) throw ReTicketException(early);
    await TransactionGuard.requireOnline();
    final ReLease? fresh = await readLease(lease.id);
    final ReTicketProblem? problem = fresh == null
        ? ReTicketProblem.leaseNotActive
        : ReTicketRules.reportProblem(lease: fresh, uid: me, kind: kind, title: title, description: description, photos: photos.length);
    if (problem != null) throw ReTicketException(problem);
    final String id = ReTicketRules.newTicketId(now());
    final List<String> links = await _photos(photos, me, id);
    final String name = fresh!.tenantName.isNotEmpty ? fresh.tenantName : (Constant.userModel?.fullName() ?? '').trim();
    final Map<String, dynamic> data = ReTicketRules.newTicket(
      id: id,
      lease: fresh,
      uid: me,
      tenantName: name,
      kind: kind,
      title: title,
      description: description,
      urgent: urgent,
      photos: links,
    );
    final DocumentReference<Map<String, dynamic>> ref = _db.collection(ReCollections.tickets).doc(id);
    try {
      await _db.runTransaction<void>((t) async {
        t.set(ref, data);
      }, timeout: TransactionGuard.firestoreLimit, maxAttempts: 1).timeout(TransactionGuard.firestoreLimit);
    } catch (e) {
      // The answer was lost: the report may be there.
      if (!await _isMine(ref, me)) rethrow;
    }
    return id;
  }

  static Future<bool> _isMine(DocumentReference<Map<String, dynamic>> ref, String me) async {
    try {
      final snap = await ref.get(const GetOptions(source: Source.server)).timeout(TransactionGuard.readLimit);
      return snap.exists && snap.data()?['tenantId'] == me;
    } catch (_) {
      return false;
    }
  }

  /// Replies on the tenant's report [t] (RE5b 3.2): the photos first, then
  /// one more message in a transaction on the report as the server has it
  /// (a solved report opens again; a closed one takes none). Throws
  /// [ReTicketException].
  static Future<void> reply(ReTicket t, {required String text, required List<File> photos}) async {
    final String me = uid;
    if (me.isEmpty) throw StateError('sign_in_required');
    final ReTicketProblem? early = ReTicketRules.replyProblem(t, me, text: text, photos: photos.length);
    if (early != null) throw ReTicketException(early);
    await TransactionGuard.requireOnline();
    final List<String> links = await _photos(photos, me, '${t.id}_${now().millisecondsSinceEpoch}');
    final String name = (Constant.userModel?.firstName ?? '').trim();
    final DocumentReference<Map<String, dynamic>> ref = _db.collection(ReCollections.tickets).doc(t.id);
    await _db.runTransaction<void>((tx) async {
      final snap = await tx.get(ref);
      final Map<String, dynamic>? data = snap.data();
      if (data == null) throw const ReTicketException(ReTicketProblem.closed);
      final ReTicket fresh = ReTicket.fromJson(data, id: snap.id);
      final ReTicketProblem? problem = ReTicketRules.replyProblem(fresh, me, text: text, photos: links.length);
      if (problem != null) throw ReTicketException(problem);
      tx.update(ref, ReTicketRules.replyWrite(fresh, name: name, text: text, photos: links, now: now()));
    }, timeout: TransactionGuard.firestoreLimit, maxAttempts: 1).timeout(TransactionGuard.firestoreLimit);
  }

  /// Closes the tenant's report [t] (RE5b 3.2), unless it is closed already.
  static Future<void> close(ReTicket t) async {
    final String me = uid;
    if (me.isEmpty) throw StateError('sign_in_required');
    await TransactionGuard.requireOnline();
    final DocumentReference<Map<String, dynamic>> ref = _db.collection(ReCollections.tickets).doc(t.id);
    await _db.runTransaction<void>((tx) async {
      final snap = await tx.get(ref);
      final Map<String, dynamic>? data = snap.data();
      if (data == null || !ReTicketRules.canReply(ReTicket.fromJson(data, id: snap.id), me)) throw const ReTicketException(ReTicketProblem.closed);
      tx.update(ref, ReTicketRules.closeWrite());
    }, timeout: TransactionGuard.firestoreLimit, maxAttempts: 1).timeout(TransactionGuard.firestoreLimit);
  }
}
