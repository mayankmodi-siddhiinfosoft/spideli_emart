import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:spideliprovider/model/provider_subscription_plan_model.dart';

/// A client's subscription to one of the provider's plans (client point 114,
/// APP-SPEC-114 §3.2): `provider_subscriptions/{id}`, written only by the
/// website's server when the client pays. Read-only in this app.
class ProviderSubscriptionModel {
  static const String collection = 'provider_subscriptions';

  static const String active = 'active';
  static const String expired = 'expired';
  static const String cancelled = 'cancelled';

  String id;
  String planId;
  String providerId;
  String customerId;

  /// The plan as it was bought: a later change of the plan does not alter it.
  ProviderSubscriptionPlanModel? plan;
  Timestamp? startDate;
  Timestamp? expiryDate;

  /// As stored: [active], [expired] or [cancelled].
  String status;
  String paymentId;
  String regionId;
  Timestamp? createdAt;

  ProviderSubscriptionModel({
    this.id = '',
    this.planId = '',
    this.providerId = '',
    this.customerId = '',
    this.plan,
    this.startDate,
    this.expiryDate,
    this.status = '',
    this.paymentId = '',
    this.regionId = '',
    this.createdAt,
  });

  factory ProviderSubscriptionModel.fromJson(Map<String, dynamic> json, {String? docId}) {
    String text(String key) => json[key] == null ? '' : json[key].toString();
    final String id = text('id');
    return ProviderSubscriptionModel(
      id: id.isNotEmpty ? id : (docId ?? ''),
      planId: text('planId'),
      providerId: text('providerId'),
      customerId: text('customerId'),
      plan: json['plan'] is Map ? ProviderSubscriptionPlanModel.fromJson(Map<String, dynamic>.from(json['plan'] as Map)) : null,
      startDate: subscriptionTimestamp(json['startDate']),
      expiryDate: subscriptionTimestamp(json['expiryDate']),
      status: text('status'),
      paymentId: text('paymentId'),
      regionId: text('regionId'),
      createdAt: subscriptionTimestamp(json['createdAt']),
    );
  }

  /// The plan this subscription is to: its own `planId`, else the snapshot's.
  String get effectivePlanId => planId.isNotEmpty ? planId : (plan?.id ?? '');

  /// The status shown on [now]: a cancelled one stays cancelled; otherwise a
  /// passed expiry date reads expired (nothing expires a subscription on the
  /// server), else the stored status ([active] when none is stored).
  String statusAt(DateTime now) {
    final String stored = status.trim().toLowerCase();
    if (stored == cancelled) return cancelled;
    final DateTime? end = expiryDate?.toDate();
    if (end != null && !end.isAfter(now)) return expired;
    return stored.isEmpty ? active : stored;
  }

  /// Counted among its plan's active subscribers on [now], as the provider
  /// panel counts them: the expiry date is still to come and the
  /// subscription was not cancelled.
  bool isActiveAt(DateTime now) {
    final DateTime? end = expiryDate?.toDate();
    return end != null && end.isAfter(now) && status.trim().toLowerCase() != cancelled;
  }

  /// How many of [subscriptions] each plan has active on [now] ([isActiveAt]),
  /// by plan id. A plan without any is absent.
  static Map<String, int> activeCountByPlan(Iterable<ProviderSubscriptionModel> subscriptions, DateTime now) {
    final Map<String, int> counts = {};
    for (final ProviderSubscriptionModel subscription in subscriptions) {
      final String planId = subscription.effectivePlanId;
      if (planId.isEmpty || !subscription.isActiveAt(now)) continue;
      counts[planId] = (counts[planId] ?? 0) + 1;
    }
    return counts;
  }
}
