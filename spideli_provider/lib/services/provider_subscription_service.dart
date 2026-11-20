import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/model/provider_subscription_model.dart';
import 'package:spideliprovider/model/provider_subscription_payment_model.dart';
import 'package:spideliprovider/model/provider_subscription_plan_model.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/region_service.dart';

/// The provider's management zone is not a published region: a plan cannot be
/// saved until they choose one on their profile (APP-SPEC-114 §8).
class ProviderZoneMissing implements Exception {
  const ProviderZoneMissing();
}

/// "Client Subscriptions" (client point 114): the plans a provider sells to
/// their own clients, and the subscriptions and payments the website's server
/// records for them. Every query filters on the provider alone and is sorted
/// on the device, so no composite index is needed.
///
/// This app writes plans only: never `provider_subscriptions`,
/// `provider_subscription_payments`, a checkout or anyone's wallet balance.
abstract final class ProviderSubscriptionService {
  static FirebaseFirestore get _db => FireStoreUtils.firestore;

  static CollectionReference<Map<String, dynamic>> get _plans => _db.collection(ProviderSubscriptionPlanModel.collection);

  static int _newestFirst(Timestamp? a, Timestamp? b) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    return b.compareTo(a);
  }

  /// [docs] parsed by [parse]; a document that does not parse is left out.
  static List<T> _parsed<T>(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs, T Function(Map<String, dynamic> data, String id) parse) {
    final List<T> list = [];
    for (final QueryDocumentSnapshot<Map<String, dynamic>> doc in docs) {
      try {
        list.add(parse(doc.data(), doc.id));
      } catch (e) {
        log('Client subscriptions: ${doc.reference.path} not read: $e');
      }
    }
    return list;
  }

  // ---------------------------------------------------------------- Plans

  /// The provider's plans, newest first.
  static Future<List<ProviderSubscriptionPlanModel>> plansOf(String providerId) async {
    if (providerId.isEmpty) return [];
    final QuerySnapshot<Map<String, dynamic>> snapshot = await _plans.where('providerId', isEqualTo: providerId).get();
    return _parsed<ProviderSubscriptionPlanModel>(snapshot.docs, (data, id) => ProviderSubscriptionPlanModel.fromJson(data, docId: id))..sort((a, b) => _newestFirst(a.createdAt, b.createdAt));
  }

  /// The provider's zone and section as stored now (`users/{providerId}`
  /// `regionId` and `section_id`): what a saved plan takes.
  static Future<({String regionId, String sectionId})> providerZone(String providerId) async {
    final Map<String, dynamic> data = (await _db.collection(USERS).doc(providerId).get()).data() ?? const {};
    return (regionId: data['regionId']?.toString() ?? '', sectionId: data['section_id']?.toString() ?? '');
  }

  /// Saves [plan] as the form filled it (title, description, photo, price,
  /// period, points, enabled) for [providerId]. Its zone and section are the
  /// provider's ([providerZone]), never typed; a new plan gets an id and its
  /// creation time, an edited one keeps them. Throws [ProviderZoneMissing],
  /// and writes nothing, when the provider's zone is not a published one.
  static Future<ProviderSubscriptionPlanModel> savePlan(ProviderSubscriptionPlanModel plan, {required String providerId}) async {
    final ({String regionId, String sectionId}) zone = await providerZone(providerId);
    if (!RegionService.isPublished(zone.regionId)) throw const ProviderZoneMissing();
    final bool isNew = plan.id.isEmpty;
    final DocumentReference<Map<String, dynamic>> ref = isNew ? _plans.doc() : _plans.doc(plan.id);
    plan.id = ref.id;
    plan.providerId = providerId;
    plan.regionId = zone.regionId;
    plan.sectionId = zone.sectionId;
    plan.createdAt ??= Timestamp.now();
    if (isNew) {
      await ref.set(plan.toJson());
    } else {
      // Known fields only: whatever else a panel adds to a plan is kept.
      await ref.setKnownFields(plan.toJson());
    }
    return plan;
  }

  static Future<void> setPlanEnabled(String planId, bool isEnable) => _plans.doc(planId).update({'isEnable': isEnable});

  static Future<void> deletePlan(String planId) => _plans.doc(planId).delete();

  // ---------------------------------------------------------------- Subscribers and payments (read-only)

  /// The subscriptions to the provider's plans, the latest start first.
  static Future<List<ProviderSubscriptionModel>> subscriptionsOf(String providerId) async {
    if (providerId.isEmpty) return [];
    final QuerySnapshot<Map<String, dynamic>> snapshot = await _db.collection(ProviderSubscriptionModel.collection).where('providerId', isEqualTo: providerId).get();
    return _parsed<ProviderSubscriptionModel>(snapshot.docs, (data, id) => ProviderSubscriptionModel.fromJson(data, docId: id))..sort((a, b) => _newestFirst(a.startDate ?? a.createdAt, b.startDate ?? b.createdAt));
  }

  /// What clients paid for the provider's plans, newest first.
  static Future<List<ProviderSubscriptionPaymentModel>> paymentsOf(String providerId) async {
    if (providerId.isEmpty) return [];
    final QuerySnapshot<Map<String, dynamic>> snapshot = await _db.collection(ProviderSubscriptionPaymentModel.collection).where('providerId', isEqualTo: providerId).get();
    return _parsed<ProviderSubscriptionPaymentModel>(snapshot.docs, (data, id) => ProviderSubscriptionPaymentModel.fromJson(data, docId: id))..sort((a, b) => _newestFirst(a.createdAt, b.createdAt));
  }

  // ---------------------------------------------------------------- Clients

  static final Map<String, String?> _clientNames = {};
  static final Map<String, Future<String?>> _reading = {};

  /// The client's name (`users/{customerId}`: first and last name), read once
  /// per client; null when the client is unknown. A failed read is tried
  /// again next time.
  static Future<String?> clientName(String customerId) async {
    if (customerId.isEmpty) return null;
    if (_clientNames.containsKey(customerId)) return _clientNames[customerId];
    return _reading[customerId] ??= _readClientName(customerId);
  }

  /// The name [clientName] already read, if any.
  static String? knownClientName(String customerId) => _clientNames[customerId];

  static Future<String?> _readClientName(String customerId) async {
    try {
      final Map<String, dynamic>? data = (await _db.collection(USERS).doc(customerId).get()).data();
      final String name = '${data?['firstName'] ?? ''} ${data?['lastName'] ?? ''}'.trim();
      return _clientNames[customerId] = name.isEmpty ? null : name;
    } catch (e) {
      log('Client name not read: $e');
      return null;
    } finally {
      _reading.remove(customerId);
    }
  }

  /// Forgets the names read (tests, or another account).
  static void clearClientNames() {
    _clientNames.clear();
    _reading.clear();
  }
}
