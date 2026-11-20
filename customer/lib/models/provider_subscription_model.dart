import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/models/vendor_subscription_model.dart' show parseSubscriptionTimestamp;

// Client point 114 (APP-SPEC-114-PROVIDER-SUBSCRIPTIONS section 3): the
// subscriptions a service provider sells to its clients ("Home cleaning,
// monthly"). Their own collections, never mixed with the store's
// (`vendor_subscription_*`) or the platform's (`subscription_plans`). Read
// tolerantly: the provider panel, the Provider app and the website's server
// write them. Unit tested in test/provider_subscriptions_test.dart.

String _text(Object? value) => value == null ? '' : value.toString().trim();

/// `provider_subscription_plans/{planId}` (section 3.1), written by the
/// provider panel or the Provider app. The customer reads the enabled ones.
class ProviderSubscriptionPlan {
  /// `expiryDay` of a monthly plan, and of an annual one.
  static const int monthlyDays = 30;
  static const int annualDays = 365;

  final String id;
  final String providerId;

  /// The provider's region and On-Demand section, copied on the plan.
  final String regionId;
  final String sectionId;
  final String title;
  final String description;

  /// An image URL, or '' (none).
  final String photo;

  /// As stored: a string in the region's currency ("20000").
  final String price;

  /// Days, as stored: "30" (monthly) or "365" (annual).
  final String expiryDay;

  /// `plan_points`: what the client gets, one line each ("2 visits a month").
  final List<String> planPoints;

  /// Only enabled plans are offered.
  final bool isEnable;

  const ProviderSubscriptionPlan({
    required this.id,
    required this.providerId,
    required this.regionId,
    required this.sectionId,
    required this.title,
    required this.description,
    required this.photo,
    required this.price,
    required this.expiryDay,
    required this.planPoints,
    required this.isEnable,
  });

  /// [json] as stored. [id]: the document's id, which wins over the `id`
  /// field (a plan snapshot inside a subscription has the field only).
  factory ProviderSubscriptionPlan.fromJson(Map<String, dynamic> json, {String? id}) => ProviderSubscriptionPlan(
        id: (id ?? '').isNotEmpty ? id! : _text(json['id']),
        providerId: _text(json['providerId']),
        regionId: _text(json['regionId']),
        sectionId: _text(json['sectionId']),
        title: _text(json['title']),
        description: _text(json['description']),
        photo: _text(json['photo']),
        price: _text(json['price']),
        expiryDay: _text(json['expiryDay']),
        planPoints: pointsOf(json['plan_points'] ?? json['planPoints']),
        isEnable: isOn(json['isEnable']),
      );

  /// A switch as the panels may store it: true, "true" or 1.
  static bool isOn(Object? value) => value == true || value == 'true' || value == 1;

  /// `plan_points`: a list (empty lines dropped), or one text with a point
  /// per line.
  static List<String> pointsOf(Object? value) {
    if (value is List) return [for (final Object? p in value) _text(p)]..removeWhere((p) => p.isEmpty);
    if (value is String) return value.split('\n').map((p) => p.trim()).where((p) => p.isNotEmpty).toList();
    return const [];
  }

  /// [price] as a number (0 when unreadable): "20000", 20000, "20 000" and
  /// "20,000" (a thousands separator) all read 20000.
  double get priceValue => amountOf(price);

  static double amountOf(Object? value) {
    if (value is num) return value.toDouble();
    final String s = _text(value).replaceAll(RegExp(r'[\s  ]'), '');
    return double.tryParse(s) ?? double.tryParse(s.replaceAll(',', '')) ?? 0;
  }

  /// [expiryDay] in days (0 when unreadable).
  int get days {
    final String s = expiryDay.trim();
    return int.tryParse(s) ?? double.tryParse(s)?.round() ?? 0;
  }

  bool get isMonthly => days == monthlyDays;

  bool get isAnnual => days == annualDays;

  /// The translation key of the plan's period, "Monthly" or "Annual"; null
  /// for any other length (shown as a number of days).
  String? get periodKey => isMonthly ? 'Monthly' : (isAnnual ? 'Annual' : null);

  /// Cheapest first, then by title: the order of the provider's page.
  static int cheapestFirst(ProviderSubscriptionPlan a, ProviderSubscriptionPlan b) {
    final int byPrice = a.priceValue.compareTo(b.priceValue);
    return byPrice != 0 ? byPrice : a.title.toLowerCase().compareTo(b.title.toLowerCase());
  }
}

/// `provider_subscriptions/{subscriptionId}` (section 3.2), written by the
/// website's server at purchase only: the app reads the customer's own.
class ProviderSubscription {
  static const String active = 'active';
  static const String expired = 'expired';
  static const String cancelled = 'cancelled';

  final String id;
  final String planId;
  final String providerId;
  final String customerId;

  /// The plan as bought: a later change of the plan does not alter it.
  final ProviderSubscriptionPlan? plan;
  final Timestamp? startDate;
  final Timestamp? expiryDate;

  /// As stored: "active", "expired" or "cancelled" ([statusAt] says what
  /// the customer reads).
  final String status;
  final String paymentId;
  final String regionId;
  final String sectionId;
  final Timestamp? createdAt;

  const ProviderSubscription({
    required this.id,
    required this.planId,
    required this.providerId,
    required this.customerId,
    required this.plan,
    required this.startDate,
    required this.expiryDate,
    required this.status,
    required this.paymentId,
    required this.regionId,
    required this.sectionId,
    required this.createdAt,
  });

  /// [json] as stored ([id]: the document's id, which wins).
  factory ProviderSubscription.fromJson(Map<String, dynamic> json, {String? id}) {
    final Object? plan = json['plan'];
    return ProviderSubscription(
      id: (id ?? '').isNotEmpty ? id! : _text(json['id']),
      planId: _text(json['planId']),
      providerId: _text(json['providerId']),
      customerId: _text(json['customerId']),
      plan: plan is Map ? ProviderSubscriptionPlan.fromJson(Map<String, dynamic>.from(plan)) : null,
      startDate: parseSubscriptionTimestamp(json['startDate']),
      expiryDate: parseSubscriptionTimestamp(json['expiryDate']),
      status: _text(json['status']).toLowerCase(),
      paymentId: _text(json['paymentId']),
      regionId: _text(json['regionId']),
      sectionId: _text(json['sectionId']),
      createdAt: parseSubscriptionTimestamp(json['createdAt']),
    );
  }

  /// What the customer reads at [now] (section 3.2): a cancelled one stays
  /// cancelled; one whose `expiryDate` has passed reads Expired whatever is
  /// stored (nothing on the server changes it); else active. A status the
  /// spec does not name is shown as stored.
  String statusAt(DateTime now) {
    if (status == cancelled) return cancelled;
    final DateTime? end = expiryDate?.toDate();
    if (end != null && !end.isAfter(now)) return expired;
    if (status == expired) return expired;
    return status.isEmpty ? active : status;
  }

  /// The region its price was paid in: its own, else the plan's.
  String get priceRegionId => regionId.isNotEmpty ? regionId : (plan?.regionId ?? '');

  /// Newest first: by purchase time, else by start.
  static int newestFirst(ProviderSubscription a, ProviderSubscription b) {
    int millis(ProviderSubscription s) => (s.createdAt ?? s.startDate)?.millisecondsSinceEpoch ?? 0;
    return millis(b).compareTo(millis(a));
  }
}
