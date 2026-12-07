import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/collection_name.dart';
import 'package:customer/models/provider_subscription_model.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateways.dart';
import 'package:customer/service/finance_website_checkouts.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/finance_topup_rules.dart' show TopupStatus;
import 'package:customer/utils/provider_subscription_rules.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/foundation.dart';

/// Client point 114 (APP-SPEC-114-PROVIDER-SUBSCRIPTIONS section 4.2): the
/// customer's side of the subscriptions providers sell. It reads a
/// provider's enabled plans and the customer's own subscriptions, and
/// writes nothing but the checkout request (ProviderSubscriptionCheckouts),
/// which the website's server carries out.
abstract final class ProviderSubscriptionService {
  static FirebaseFirestore get _db => FireStoreUtils.fireStore;

  /// The signed-in customer's uid (tests give their own).
  @visibleForTesting
  static String Function() uidSource = FireStoreUtils.getCurrentUid;

  /// The enabled plans of the provider [providerId] (section 4.2.1:
  /// `providerId == X` and `isEnable == true`, two equality filters, so no
  /// composite index), cheapest first.
  static Future<List<ProviderSubscriptionPlan>> plansOf(String providerId) async {
    if (providerId.isEmpty) return const [];
    // Each plan's price is shown in its region's currency.
    await RegionService.ensureLoaded();
    final snap = await _db.collection(CollectionName.providerSubscriptionPlans).where('providerId', isEqualTo: providerId).where('isEnable', isEqualTo: true).get();
    return [for (final d in snap.docs) ProviderSubscriptionPlan.fromJson(d.data(), id: d.id)].where((p) => p.isEnable).toList()
      ..sort(ProviderSubscriptionPlan.cheapestFirst);
  }

  /// The #92 gateways the website takes [plan]'s payment with
  /// (ProviderSubscriptionCheckouts.gatewayOffered): each gateway's
  /// `settings` document, read whole as the website reads it, against the
  /// plan's region and that region's currency. One not read is not offered.
  static Future<Set<String>> websiteGateways(ProviderSubscriptionPlan plan) async {
    await RegionService.ensureLoaded();
    // The region's own currency only: never the global one a plan without a
    // known region would fall back to.
    final String? currency = RegionService.currencyForRegion(plan.regionId)?.code;
    final Set<String> out = {};
    await Future.wait([
      for (final HostedGateway g in HostedGateways.all)
        if (ProviderSubscriptionCheckouts.isMethod(g.financeKey))
          _db.collection(CollectionName.settings).doc(g.settingsDoc).get().then((s) {
            if (ProviderSubscriptionCheckouts.gatewayOffered(g.financeKey, s.data(), regionId: plan.regionId, currency: currency)) out.add(g.financeKey);
          }).catchError((Object e) => debugPrint('provider subscription: ${g.settingsDoc} not read: ${e.runtimeType}')),
    ]);
    return out;
  }

  /// The signed-in customer's main wallet balance now (`users/{uid}.
  /// wallet_amount`), for the wallet's row. Null when the account has none.
  static Future<num?> walletBalance() async {
    final Object? value = (await _db.collection(CollectionName.users).doc(uidSource()).get()).data()?['wallet_amount'];
    if (value is num) return value;
    return value == null ? null : num.tryParse(value.toString().trim());
  }

  /// Creates the request `provider_subscription_checkouts/{id}` to buy
  /// [plan] by [method] (spec 3.5, question 2): exactly
  /// ProviderSubscriptionCheckouts.request, by the signed-in customer.
  /// Returns its id (`psc_` and a Firestore auto id). Online only: a
  /// transaction, never queued to be sent later; when the answer is lost,
  /// the request is read back from the server.
  /// [id]: the one kept for this purchase ([openCheckout]), else a new one.
  static Future<String> createCheckout({required ProviderSubscriptionPlan plan, required String method, String? id}) async {
    final String uid = uidSource();
    if (uid.isEmpty) throw StateError('sign_in_required');
    if (!ProviderSubscriptionCheckouts.isMethod(method)) throw ArgumentError.value(method, 'method', 'not the wallet or a website gateway');
    id ??= _newId();
    final DocumentReference<Map<String, dynamic>> ref = _db.collection(CollectionName.providerSubscriptionCheckouts).doc(id);
    final Map<String, dynamic> data = ProviderSubscriptionCheckouts.request(id: id, plan: plan, customerId: uid, method: method);
    try {
      await _db.runTransaction<void>((t) async {
        t.set(ref, data);
      }, timeout: TransactionGuard.firestoreLimit, maxAttempts: 1).timeout(TransactionGuard.firestoreLimit);
    } catch (e) {
      // The answer was lost: the request may be there.
      if (!await _mine(ref, uid)) rethrow;
    }
    return id;
  }

  static String _newId() => ProviderSubscriptionCheckouts.newId(_db.collection(CollectionName.providerSubscriptionCheckouts).doc().id);

  static bool _isFinal(Map<String, dynamic> data) => TopupStatus.of(data['status'])?.isFinal == true;

  /// The request to buy [plan] by [method] (F27): the one left unfinished,
  /// else a new one, made here ([createCheckout]).
  static Future<WebsiteCheckout> openCheckout({required ProviderSubscriptionPlan plan, required String method}) async {
    await TransactionGuard.requireOnline();
    final WebsiteCheckout c = await WebsiteCheckouts.attempt(target: 'psc:${plan.id}', choice: method, newId: _newId, read: readCheckout, isFinal: _isFinal);
    if (c.data == null) await createCheckout(plan: plan, method: method, id: c.id);
    return c;
  }

  /// The customer is back from the page of [plan]'s request with its [last] data.
  static void settleCheckout(ProviderSubscriptionPlan plan, Map<String, dynamic>? last) => WebsiteCheckouts.settle('psc:${plan.id}', last, _isFinal);

  static Future<bool> _mine(DocumentReference<Map<String, dynamic>> ref, String uid) async {
    try {
      final snap = await ref.get(const GetOptions(source: Source.server)).timeout(TransactionGuard.readLimit);
      return snap.exists && snap.data()?['customerId'] == uid;
    } catch (_) {
      return false;
    }
  }

  /// The request [id], live (null while it cannot be read).
  static Stream<Map<String, dynamic>?> watchCheckout(String id) =>
      _db.collection(CollectionName.providerSubscriptionCheckouts).doc(id).snapshots().map((s) => s.data() == null ? null : {...s.data()!, 'id': s.id});

  /// The request [id] as the server has it now, not the device's copy (null
  /// when it does not exist).
  static Future<Map<String, dynamic>?> readCheckout(String id) async {
    final s = await _db.collection(CollectionName.providerSubscriptionCheckouts).doc(id).get(const GetOptions(source: Source.server));
    return s.data() == null ? null : {...s.data()!, 'id': s.id};
  }

  /// The signed-in customer's subscriptions (section 4.2.3: `customerId ==
  /// me`, one equality filter), newest first.
  static Future<List<ProviderSubscription>> mySubscriptions() async {
    final snap = await _db.collection(CollectionName.providerSubscriptions).where('customerId', isEqualTo: uidSource()).get();
    return [for (final d in snap.docs) ProviderSubscription.fromJson(d.data(), id: d.id)]..sort(ProviderSubscription.newestFirst);
  }

  /// Providers' names already read, by id.
  static final Map<String, String> _names = {};

  /// The name of the provider [providerId] (`users/{providerId}`: first and
  /// last name), read once per provider and kept; '' when it has none. Null
  /// when it could not be read (read again next time).
  static Future<String?> providerName(String providerId) async {
    if (providerId.isEmpty) return '';
    final String? known = _names[providerId];
    if (known != null) return known;
    try {
      final Map<String, dynamic>? user = (await _db.collection(CollectionName.users).doc(providerId).get()).data();
      final String name = '${user?['firstName'] ?? ''} ${user?['lastName'] ?? ''}'.trim();
      return _names[providerId] = name;
    } catch (e) {
      debugPrint('provider subscription: provider name not read: ${e.runtimeType}');
      return null;
    }
  }
}
