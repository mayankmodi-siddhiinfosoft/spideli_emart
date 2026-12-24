/// APP-SPEC-114-2 (one active plan at a time, 23 Dec 2026, live on the
/// website `f64f241`): a customer with an ACTIVE plan from a provider, or
/// from a store (APP-SPEC-STORE-PLANS-STORE-PAID), buys no other plan of that
/// provider or store, the same plan included, until it ends. Plans of other
/// providers and stores are not affected. The early renewal of the same plan
/// (a second purchase starting when the first ends) is no longer offered.
///
/// Active (spec 2): `status` is not "cancelled" and `expiryDate` is empty
/// (never ends) or in the future. Several may be active (bought before the
/// rule): the last `expiryDate` counts. The server that takes the payment
/// checks it again (spec 5); the app only hides the buy button.
///
/// Pure Dart: unit tested in test/one_plan_rule_test.dart.
library;

import 'package:customer/models/provider_subscription_model.dart';
import 'package:customer/models/vendor_subscription_model.dart';

/// What a plan's card offers (spec 3).
enum OnePlanOffer {
  /// No active plan with this provider or store: the normal buy button.
  buy,

  /// The customer's active plan: badge "Current plan", button "Your current
  /// plan" (disabled).
  current,

  /// Another plan of the same provider or store while one is active: no buy
  /// button, "You can buy another one after {date}".
  wait,
}

/// One active plan, for the box "Your plan with this provider / store".
class ActivePlan {
  final String planId;

  /// The plan's title as bought (`plan.title` of the subscription).
  final String title;

  /// Its end; null: it never ends.
  final DateTime? expiry;

  const ActivePlan({required this.planId, required this.title, required this.expiry});
}

class OnePlanRule {
  /// The active plans, the one ending last first (one that never ends first
  /// of all).
  final List<ActivePlan> active;

  const OnePlanRule(this.active);

  static const OnePlanRule none = OnePlanRule([]);

  /// Spec 2: not cancelled, and no end or an end after [now].
  static bool isActive({required String? status, required DateTime? expiry, required DateTime now}) =>
      (status ?? '').trim().toLowerCase() != 'cancelled' && (expiry == null || expiry.isAfter(now));

  /// From the customer's subscriptions, as (plan id, title, status, end),
  /// those of ONE provider or store.
  factory OnePlanRule.of(Iterable<({String planId, String title, String? status, DateTime? expiry})> subscriptions, {required DateTime now}) {
    final List<ActivePlan> active = [
      for (final s in subscriptions)
        if (isActive(status: s.status, expiry: s.expiry, now: now)) ActivePlan(planId: s.planId, title: s.title, expiry: s.expiry),
    ];
    active.sort((a, b) {
      if (a.expiry == null) return b.expiry == null ? 0 : -1;
      if (b.expiry == null) return 1;
      return b.expiry!.compareTo(a.expiry!);
    });
    return OnePlanRule(active);
  }

  /// The customer's `provider_subscriptions` with [providerId] (spec 2:
  /// `customerId` = the customer, `providerId` = the provider).
  factory OnePlanRule.forProvider(Iterable<ProviderSubscription> mine, String providerId, {required DateTime now}) => OnePlanRule.of([
        for (final s in mine)
          if (s.providerId == providerId && providerId.isNotEmpty) (planId: s.planId, title: s.plan?.title ?? '', status: s.status, expiry: s.expiryDate?.toDate()),
      ], now: now);

  /// The customer's `vendor_subscriptions` with the store [vendorId]
  /// (`customerId`, `vendorID`). A paused one is not cancelled: active.
  factory OnePlanRule.forStore(Iterable<VendorSubscriptionModel> mine, String vendorId, {required DateTime now}) => OnePlanRule.of([
        for (final s in mine)
          if (s.vendorID == vendorId && vendorId.isNotEmpty) (planId: s.effectivePlanId, title: s.plan?.title ?? '', status: s.status, expiry: s.expiryDate?.toDate()),
      ], now: now);

  bool get hasActive => active.isNotEmpty;

  /// One of the active plans never ends: no other plan can ever be bought.
  bool get neverEnds => active.any((p) => p.expiry == null);

  /// The date after which another plan can be bought: the last end (spec 2);
  /// null with no active plan, or when one never ends.
  DateTime? get until => !hasActive || neverEnds ? null : active.first.expiry;

  /// What the card of [planId] offers.
  OnePlanOffer offerFor(String planId) {
    if (!hasActive) return OnePlanOffer.buy;
    return active.any((p) => p.planId.isNotEmpty && p.planId == planId) ? OnePlanOffer.current : OnePlanOffer.wait;
  }
}
