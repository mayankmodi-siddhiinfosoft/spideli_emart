import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/collection_name.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/models/vendor_subscription_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/count_words.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:get/get.dart';

/// Store-sold subscriptions (spec 4.7 / 7.9, APP-DEV-BRIEF Part B).
///
/// Client decisions: a subscription is a RECORD only (the store fulfils from
/// its daily production list - no generated orders, no automatic renewal
/// charging). The customer can pause, skip a day and cancel. Never writes the
/// platform plan fields on `users`.
///
/// APP-SPEC-STORE-PLANS-STORE-PAID (23 Dec 2026): a purchase is recorded by
/// the website's server only, which also credits the store and its owner
/// (spec 2, 5): the app no longer writes `vendor_subscriptions`,
/// `vendor_subscription_payments` or a wallet line for a purchase (the rules
/// refuse it). It will pay through the server's API (StorePlanPay,
/// .qa/specs/APP-PAYMENT-API-PROPOSAL.md, `kind: store_plan`). One active
/// plan per store at a time (APP-SPEC-114-2, OnePlanRule.forStore); the
/// early renewal of the same plan is no longer offered.
class StoreSubscriptionService {
  StoreSubscriptionService._();

  static FirebaseFirestore get _db => FireStoreUtils.fireStore;

  /// The signed-in customer's uid. Replaced by tests.
  static String Function() uidSource = FireStoreUtils.getCurrentUid;

  static String get _uid => uidSource();

  static int _newestFirst(Timestamp? a, Timestamp? b) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    return b.compareTo(a);
  }

  // ---------------------------------------------------------------- Plans

  /// A plan is offered when its `regionId` is unset, or the customer's region
  /// is unresolved, or the two match (APP-SPEC-WEB.md §11 / STORE §4). The
  /// unresolved case SHOWS the store's own offer rather than hiding it - the
  /// same rule the rest of the app uses for an unresolved region.
  static bool offeredInCustomerRegion(VendorSubscriptionPlanModel plan) {
    final String? planRegion = plan.regionId;
    if (planRegion == null || planRegion.isEmpty) return true;
    final String? customerRegion = RegionService.customerRegionId;
    if (customerRegion == null || customerRegion.isEmpty) return true;
    return planRegion == customerRegion;
  }

  /// Enabled plans of the store with [vendorId] offered in the customer's
  /// region, cheapest first.
  static Future<List<VendorSubscriptionPlanModel>> plansForStore(String vendorId) async {
    if (vendorId.isEmpty) return [];
    await RegionService.ensureLoaded();
    final snap = await _db.collection(CollectionName.vendorSubscriptionPlans).where('vendorID', isEqualTo: vendorId).get();
    final list = <VendorSubscriptionPlanModel>[];
    for (final d in snap.docs) {
      final plan = VendorSubscriptionPlanModel.fromJson(d.data());
      plan.id ??= d.id;
      if (plan.isEnable != true) continue;
      if (!offeredInCustomerRegion(plan)) continue;
      list.add(plan);
    }
    list.sort((a, b) => a.priceValue.compareTo(b.priceValue));
    return list;
  }

  /// One plan, re-read from Firestore. Used where the money moves so a price
  /// change or a switched-off plan is caught, never the copy the screen
  /// loaded (APP-SPEC-WEB.md §11).
  static Future<VendorSubscriptionPlanModel?> planById(String planId) async {
    if (planId.isEmpty) return null;
    try {
      final doc = await _db.collection(CollectionName.vendorSubscriptionPlans).doc(planId).get();
      final data = doc.data();
      if (data == null) return null;
      final plan = VendorSubscriptionPlanModel.fromJson(data);
      plan.id ??= doc.id;
      return plan;
    } catch (_) {
      return null;
    }
  }

  /// `expiryDay` days -> human period. `"-1"` (and anything <= 0) never
  /// expires, per APP-SPEC-STORE.md §4. Monthly, Annual and Never expires
  /// are keys (callers translate them); any other length is already in the
  /// app's language ("7 jours", "7 أيام", "14 يوم"): it was English, 23 Dec 2026.
  static String periodLabel(String? expiryDay) {
    final days = int.tryParse(expiryDay ?? '') ?? 0;
    if (days == 30) return "Monthly";
    if (days == 365) return "Annual";
    if (days <= 0) return "Never expires";
    return "$days ${CountWords.pick(days, 'day', 'days')}";
  }

  /// "15,000 / Monthly", or just the price when the plan never expires.
  static String priceWithPeriod(VendorSubscriptionPlanModel plan, CurrencyModel? currency) {
    final String price = Constant.amountShow(amount: plan.price ?? '0', currency: currency);
    return plan.neverExpires ? price : "$price / ${periodLabel(plan.expiryDay).tr}";
  }

  // ---------------------------------------------------------------- Mine

  static Future<List<VendorSubscriptionModel>> mySubscriptions() async {
    final snap = await _db.collection(CollectionName.vendorSubscriptions).where('customerId', isEqualTo: _uid).get();
    final list = snap.docs.map((d) {
      final m = VendorSubscriptionModel.fromJson(d.data());
      m.id ??= d.id;
      return m;
    }).toList();
    list.sort((a, b) => _newestFirst(a.startDate, b.startDate));
    return list;
  }

  static Future<List<VendorSubscriptionPaymentModel>> myPayments() async {
    final snap = await _db.collection(CollectionName.vendorSubscriptionPayments).where('customerId', isEqualTo: _uid).get();
    final list = snap.docs.map((d) {
      final m = VendorSubscriptionPaymentModel.fromJson(d.data());
      m.id ??= d.id;
      return m;
    }).toList();
    list.sort((a, b) => _newestFirst(a.createdAt, b.createdAt));
    return list;
  }

  // ---------------------------------------------------------------- Actions (field updates only)

  static DocumentReference<Map<String, dynamic>> _ref(String id) => _db.collection(CollectionName.vendorSubscriptions).doc(id);

  /// Sent in one transaction, so an action is never left hanging while offline.
  static Future<void> _change(String id, String action, Map<String, dynamic> fields, {String field = 'status', String? value}) {
    final ref = _ref(id);
    return FireStoreUtils.saveOnline(
      [WalletOrderWrite.update(ref, fields)],
      scope: 'storeSubscription:$id:$action',
      id: id,
      label: 'Subscription',
      checks: [if (value != null) GuardCheck(ref.path, field: field, values: [value])],
    );
  }

  /// `status: "paused"`, `pausedFrom`, optional `pausedUntil` (inclusive;
  /// absent = until resumed).
  static Future<void> pause(String id, {required DateTime from, DateTime? until}) {
    final Timestamp start = Timestamp.fromDate(DateTime(from.year, from.month, from.day));
    final Timestamp? end = until == null ? null : Timestamp.fromDate(DateTime(until.year, until.month, until.day));
    return _change(
      id,
      // A pause for other dates is another request.
      'pause:${start.seconds}:${end?.seconds ?? ''}',
      {'status': VendorSubscriptionModel.statusPaused, 'pausedFrom': start, 'pausedUntil': end ?? FieldValue.delete()},
      field: end == null ? 'pausedFrom' : 'pausedUntil',
      value: '${end ?? start}',
    );
  }

  static Future<void> resume(String id) {
    return _change(id, 'resume', {'status': VendorSubscriptionModel.statusActive, 'pausedFrom': FieldValue.delete(), 'pausedUntil': FieldValue.delete()}, value: VendorSubscriptionModel.statusActive);
  }

  /// Appends `yyyy-MM-dd` to `skippedDates`.
  static Future<void> skipDay(String id, DateTime day) {
    final String date = VendorSubscriptionModel.dayFormat.format(day);
    return _change(id, 'skip:$date', {
      'skippedDates': FieldValue.arrayUnion([date]),
    });
  }

  static Future<void> unskipDay(String id, String day) {
    return _change(id, 'unskip:$day', {
      'skippedDates': FieldValue.arrayRemove([day]),
    });
  }

  /// Cancels the subscription and its renewal: `status: "cancelled"`,
  /// `cancelledAt`, `autoRenew: false`, plus the mandatory reason fields
  /// (CANCEL-REASON-CONTRACT) in the same update. Nothing is refunded.
  static Future<void> cancel(String id, Map<String, dynamic> reasonFields) {
    return _change(
      id,
      'cancel',
      {'status': VendorSubscriptionModel.statusCancelled, 'cancelledAt': Timestamp.now(), 'autoRenew': false, ...reasonFields},
      value: VendorSubscriptionModel.statusCancelled,
    );
  }
}

/// Paying for a store's plan in the app (APP-SPEC-STORE-PLANS-STORE-PAID
/// section 4), through the website's server API (`kind: store_plan`,
/// .qa/specs/APP-PAYMENT-API-PROPOSAL.md), as #114's provider plans
/// (ProviderSubscriptionPay). One switch and one call: set [available] and
/// [start] once the API is live. While [available] is false (23 Dec 2026),
/// a plan shows its details and "coming soon"; nothing is written or
/// charged.
abstract final class StorePlanPay {
  static bool available = false;

  /// Asks the server to sell [plan] of [vendor], delivered to [address] from
  /// [startDate]; its answer (`state`, `result`, or `code` and `message`).
  static Future<Map<String, dynamic>?> Function({required VendorSubscriptionPlanModel plan, required VendorModel vendor, required ShippingAddress address, required DateTime startDate}) start = notWired;

  static Future<Map<String, dynamic>?> notWired({required VendorSubscriptionPlanModel plan, required VendorModel vendor, required ShippingAddress address, required DateTime startDate}) async =>
      throw UnsupportedError('store_plan_pay_not_available');

  /// What the plan says instead of paying (a translation key).
  static const String comingSoon = 'Paying for this plan in the app is coming soon. Nothing has been charged.';
}
