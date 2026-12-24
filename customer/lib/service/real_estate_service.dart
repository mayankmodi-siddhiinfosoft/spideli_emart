import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/collection_name.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/models/banner_model.dart';
import 'package:customer/models/notification_model.dart';
import 'package:customer/models/real_estate_model.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/service/event_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/push_message.dart';
import 'package:customer/service/send_notification.dart';
import 'package:customer/utils/push_template_text.dart';
import 'package:customer/utils/real_estate_rules.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/foundation.dart';
import 'package:customer/utils/replay_latest.dart';

/// A request the rules stop (spec 3), before anything is written.
class ReRequestException implements Exception {
  final ReRequestProblem problem;

  const ReRequestException(this.problem);

  @override
  String toString() => 'ReRequestException(${problem.name})';
}

/// The lister shown on a property (spec 3): an owner's first name only and
/// whether they are approved. Never their phone or e-mail.
class ReOwnerPublic {
  final String firstName;
  final bool verified;

  const ReOwnerPublic({required this.firstName, required this.verified});
}

/// The pushes of the module (`dynamic_notification` types the admin writes;
/// none is sent while its template is missing).
abstract final class RePushTypes {
  /// To the owner, on a new request they answer.
  static const String newRequest = 're_request_new';

  /// To the client, when their request is moved or answered (the Driver app
  /// sends it).
  static const String requestUpdate = 're_request_update';
}

/// Spideli Real Estate (APP-SPEC-RE-REAL-ESTATE-MODULE section 4): the
/// client's side. It reads the published properties of the section, the
/// property types, agencies and owners shown on them, and the client's
/// requests, and writes only the client's requests (create, cancel). Every
/// query has equality filters only (no composite index); sorting is done here.
abstract final class RealEstateService {
  static FirebaseFirestore get _db => FireStoreUtils.fireStore;

  /// The signed-in client's uid (tests give their own).
  @visibleForTesting
  static String Function() uidSource = FireStoreUtils.getCurrentUid;

  /// The clock (tests give their own).
  static DateTime Function() now = DateTime.now;

  /// The client's regions (tests give their own): the app's other lists'.
  @visibleForTesting
  static List<String> Function() regionsSource = () => RegionService.customerRegionIds;

  /// Tells the owner about a new request (tests replace it).
  @visibleForTesting
  static Future<void> Function(ReRequest request, ReProperty property) notifyNewRequest = _notifyOwner;

  /// The published properties of the section [sectionId] shown to the client
  /// (ReRules.listed: their regions), featured first then the latest.
  static Future<List<ReProperty>> properties(String sectionId) async {
    if (sectionId.isEmpty) return const [];
    await RegionService.ensureLoaded();
    final snap = await _db.collection(ReCollections.properties).where('sectionId', isEqualTo: sectionId).where('status', isEqualTo: ReStatus.published).get();
    final List<String> regions = regionsSource();
    return [for (final d in snap.docs) ReProperty.fromJson(d.data(), id: d.id)].where((p) => ReRules.listed(p, sectionId: sectionId, customerRegions: regions)).toList()
      ..sort(ReRules.byShowOrder);
  }

  /// The property [id], or null when there is none or the client may not
  /// read it (not published any more). [fromServer]: never the cache.
  static Future<ReProperty?> property(String id, {bool fromServer = false}) async {
    if (id.isEmpty) return null;
    try {
      final snap = await _db.collection(ReCollections.properties).doc(id).get(fromServer ? const GetOptions(source: Source.server) : null);
      final Map<String, dynamic>? data = snap.data();
      return data == null ? null : ReProperty.fromJson(data, id: snap.id);
    } on FirebaseException catch (e) {
      // The rules show a property to clients only while it is published.
      if (e.code == 'permission-denied') return null;
      rethrow;
    }
  }

  /// The property types switched on, by `order`.
  static Future<List<RePropertyType>> types() async {
    final snap = await _db.collection(ReCollections.propertyTypes).get();
    return [for (final d in snap.docs) RePropertyType.fromJson(d.data(), id: d.id)].where((t) => t.isActive).toList()..sort(RePropertyType.byOrder);
  }

  /// The agency [id]'s public fields; null when there is none.
  static Future<ReAgency?> agency(String id) async {
    if (id.isEmpty) return null;
    final snap = await _db.collection(ReCollections.agencies).doc(id).get();
    final Map<String, dynamic>? data = snap.data();
    return data == null ? null : ReAgency.fromJson(data, id: snap.id);
  }

  /// The owner [uid] as clients see them; null when they cannot be read (a
  /// guest: the rules show `users` to signed-in accounts only).
  static Future<ReOwnerPublic?> owner(String uid) async {
    if (uid.isEmpty) return null;
    try {
      final snap = await _db.collection(CollectionName.users).doc(uid).get();
      final Map<String, dynamic>? data = snap.data();
      if (data == null) return null;
      return ReOwnerPublic(
        firstName: (data['firstName'] ?? '').toString().trim(),
        verified: ReRules.ownerApproved(isDocumentVerify: data['isDocumentVerify'] == true, isAutoVerify: data['isAutoVerify'] == true),
      );
    } on FirebaseException catch (e) {
      debugPrint('real estate: owner not read (${e.code})');
      return null;
    }
  }

  /// The section's banners, as the Events home reads them (`banner_items` of
  /// the section, the client's regions, by order and position).
  static Future<({List<BannerModel> top, List<BannerModel> middle, List<BannerModel> bottom})> banners(String sectionId) => EventService.banners(sectionId);

  /// The signed-in client's requests, live, latest first.
  static Stream<List<ReRequest>> myRequests() {
    final String uid = uidSource();
    if (uid.isEmpty) return Stream.value(const <ReRequest>[]);
    return _db.collection(ReCollections.requests).where('clientId', isEqualTo: uid).snapshots().map((s) => [for (final d in s.docs) ReRequest.fromJson(d.data(), id: d.id)]..sort(ReRules.latestFirst)).replayLatest();
  }

  /// orderId -> regionId of the paid-estimate wallet lines in [lines] that
  /// carry no `regionId` (RE3 2.3: their `order_id` is the request's id, not
  /// an order's): the request's region, the agency's, whose currency the
  /// price was paid in. One read of each request; a line whose request
  /// cannot be read is left out and keeps the wallet's usual currency. Before,
  /// such a line showed in the global currency ("$ 25000.00" for 25,000 XAF).
  static Future<Map<String, String>> walletOrderRegions(Iterable<WalletTransactionModel> lines) async {
    final Set<String> ids = {
      for (final WalletTransactionModel l in lines)
        if ((l.regionId ?? '').trim().isEmpty && (l.orderId ?? '').trim().startsWith('rer_')) l.orderId!.trim(),
    };
    final Map<String, String> out = {};
    await Future.wait([
      for (final String id in ids)
        _db.collection(ReCollections.requests).doc(id).get().then((snap) {
          final String region = (snap.data()?['regionId'] ?? '').toString().trim();
          if (region.isNotEmpty) out[id] = region;
        }).catchError((Object e) => debugPrint('RealEstateService.walletOrderRegions $id: $e')),
    ]);
    return out;
  }

  /// Sends the client's request of [kind] on [property] (spec 4.3) after the
  /// rules of spec 3, checked against the property and the client's requests
  /// as the server has them now. Online only: a transaction, never queued to
  /// be sent later; when the answer is lost, the request is read back. Returns
  /// its id. Throws [ReRequestException] when a rule stops it.
  static Future<String> sendRequest({required ReProperty property, required String kind, required List<ReSlot> slots, required String message, num? offeredPrice}) async {
    final String uid = uidSource();
    if (uid.isEmpty) throw StateError('sign_in_required');
    await TransactionGuard.requireOnline();
    final ReProperty? fresh = await RealEstateService.property(property.id, fromServer: true).timeout(TransactionGuard.firestoreLimit);
    if (fresh == null) throw const ReRequestException(ReRequestProblem.notAvailable);
    final snap = await _db.collection(ReCollections.requests).where('clientId', isEqualTo: uid).get(const GetOptions(source: Source.server)).timeout(TransactionGuard.firestoreLimit);
    final List<ReRequest> mine = [for (final d in snap.docs) ReRequest.fromJson(d.data(), id: d.id)];
    final ReRequestProblem? problem = ReRules.requestProblem(property: fresh, kind: kind, clientId: uid, clientRequests: mine, slots: slots, message: message, offeredPrice: offeredPrice, now: now());
    if (problem != null) throw ReRequestException(problem);
    final String id = ReRules.newRequestId(now());
    final DocumentReference<Map<String, dynamic>> ref = _db.collection(ReCollections.requests).doc(id);
    final Map<String, dynamic> data = ReRules.newRequest(id: id, property: fresh, kind: kind, clientId: uid, message: message, slots: slots, offeredPrice: offeredPrice);
    try {
      await _db.runTransaction<void>((t) async {
        t.set(ref, data);
      }, timeout: TransactionGuard.firestoreLimit, maxAttempts: 1).timeout(TransactionGuard.firestoreLimit);
    } catch (e) {
      // The answer was lost: the request may be there.
      if (!await _mine(ref, uid)) rethrow;
    }
    unawaited(notifyNewRequest(ReRequest.fromJson(data, id: id), fresh).catchError((Object e) => debugPrint('real estate: owner not told (${e.runtimeType})')));
    return id;
  }

  /// Cancels the client's request [id] (spec 4.4), only while it is still
  /// new as the server has it. Throws a StateError('not_new') once the one
  /// answering has moved it.
  static Future<void> cancelRequest(String id) async {
    final String uid = uidSource();
    if (uid.isEmpty) throw StateError('sign_in_required');
    await TransactionGuard.requireOnline();
    final DocumentReference<Map<String, dynamic>> ref = _db.collection(ReCollections.requests).doc(id);
    await _db.runTransaction<void>((t) async {
      final snap = await t.get(ref);
      final Map<String, dynamic>? data = snap.data();
      if (data == null || !ReRules.canCancel(ReRequest.fromJson(data, id: snap.id), uid)) throw StateError('not_new');
      t.update(ref, ReRules.cancelWrite());
    }, timeout: TransactionGuard.firestoreLimit, maxAttempts: 1).timeout(TransactionGuard.firestoreLimit);
  }

  static Future<bool> _mine(DocumentReference<Map<String, dynamic>> ref, String uid) async {
    try {
      final snap = await ref.get(const GetOptions(source: Source.server)).timeout(TransactionGuard.readLimit);
      return snap.exists && snap.data()?['clientId'] == uid;
    } catch (_) {
      return false;
    }
  }

  /// The push to the owner who answers [request] ([RePushTypes.newRequest]),
  /// when the admin wrote its template. Agencies follow their requests in the
  /// Store panel.
  static Future<void> _notifyOwner(ReRequest request, ReProperty property) async {
    if (request.answeredByAgency || request.ownerId.isEmpty) return;
    final NotificationModel? template = await FireStoreUtils.getNotificationContent(RePushTypes.newRequest);
    // Never the "setup notification" stub answered when there is none.
    if (template == null || !PushTemplateText.isSetUp(type: RePushTypes.newRequest, templateId: template.id, templateType: template.type, subject: template.subject, message: template.message)) return;
    final snap = await _db.collection(CollectionName.users).doc(request.ownerId).get();
    final String token = (snap.data()?['fcmToken'] ?? '').toString();
    final Map<String, String> values = {
      'property': property.title,
      'kind': request.kind,
      'client': (Constant.userModel?.firstName ?? '').trim(),
    };
    await SendNotification.sendOneNotification(
      token: token,
      title: PushTemplateText.fill(template.subject, values),
      body: PushTemplateText.fill(template.message, values),
      payload: {'type': RePushTypes.newRequest, 'requestId': request.id, 'propertyId': property.id},
      recipient: PushRecipient.driver,
    );
  }
}
