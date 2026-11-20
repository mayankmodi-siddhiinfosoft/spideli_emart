import 'package:cloud_firestore/cloud_firestore.dart';

/// A plan a provider sells to their own clients (client point 114,
/// APP-SPEC-114 §3.1): `provider_subscription_plans/{id}`, written by the
/// provider panel and this app, bought on the website. Not the platform's
/// plans the provider buys (`subscription_plans`, `SubscriptionPlanModel`).
///
/// [toJson] writes exactly the twelve fields of §3.1. Reading is tolerant: a
/// field that is missing, or stored with another type, reads as its default.
class ProviderSubscriptionPlanModel {
  static const String collection = 'provider_subscription_plans';

  /// `expiryDay` of a monthly and of an annual plan.
  static const String monthly = '30';
  static const String annual = '365';

  String id;
  String providerId;

  /// The provider's `users.regionId` and `users.section_id` when the plan was
  /// saved: never typed in the form.
  String regionId;
  String sectionId;
  String title;
  String description;

  /// Image URL; '' when the plan has none.
  String photo;

  /// A positive number, as a string, in the region's currency ("20000").
  String price;

  /// [monthly] or [annual].
  String expiryDay;

  /// The lines the client sees ("2 visits a month"); may be empty.
  List<String> planPoints;

  /// Only enabled plans are offered to clients.
  bool isEnable;
  Timestamp? createdAt;

  ProviderSubscriptionPlanModel({
    this.id = '',
    this.providerId = '',
    this.regionId = '',
    this.sectionId = '',
    this.title = '',
    this.description = '',
    this.photo = '',
    this.price = '',
    this.expiryDay = monthly,
    List<String>? planPoints,
    this.isEnable = true,
    this.createdAt,
  }) : planPoints = planPoints ?? [];

  factory ProviderSubscriptionPlanModel.fromJson(Map<String, dynamic> json, {String? docId}) {
    String text(String key) => json[key] == null ? '' : json[key].toString();
    final String id = text('id');
    return ProviderSubscriptionPlanModel(
      id: id.isNotEmpty ? id : (docId ?? ''),
      providerId: text('providerId'),
      regionId: text('regionId'),
      sectionId: text('sectionId'),
      title: text('title'),
      description: text('description'),
      photo: text('photo'),
      price: text('price'),
      expiryDay: text('expiryDay'),
      planPoints: cleanPoints(json['plan_points'] is List ? (json['plan_points'] as List).map((e) => e?.toString() ?? '') : const []),
      isEnable: json['isEnable'] == true || json['isEnable']?.toString() == 'true',
      createdAt: subscriptionTimestamp(json['createdAt']),
    );
  }

  /// Exactly the fields of APP-SPEC-114 §3.1, nothing else.
  Map<String, dynamic> toJson() => {
    'id': id,
    'providerId': providerId,
    'regionId': regionId,
    'sectionId': sectionId,
    'title': title,
    'description': description,
    'photo': photo,
    'price': price,
    'expiryDay': expiryDay,
    'plan_points': List<String>.from(planPoints),
    'isEnable': isEnable,
    'createdAt': createdAt,
  };

  bool get isAnnual => expiryDay == annual;

  // ---------------------------------------------------------------- The form

  /// [raw] as the price to store, in a currency with [decimals] digits after
  /// the point (the plan zone's currency; 0 for XAF, XOF and GNF): plain
  /// digits, "." as the point, no leading or trailing zeros ("20000",
  /// "12.5"). A ".", "," or space before exactly three digits groups
  /// thousands, so "20,000", "20.000" and "20 000" are all "20000"; a "." or
  /// "," before one to [decimals] digits is the point. Null when [raw] is not
  /// a number above 0, has more decimals than the currency, or reads two ways
  /// ("1,500" in a currency with three decimals).
  static String? normalizePrice(String raw, {required int decimals}) {
    final Set<String> readings = _priceReadings(raw, decimals);
    if (readings.length != 1 || !RegExp('[1-9]').hasMatch(readings.single)) return null;
    return readings.single;
  }

  /// The form's first problem, as the English key of its message; null when
  /// the plan can be saved: the title is required and the price a number
  /// above 0 that reads one way only in a currency with [decimals] digits
  /// after the point ([normalizePrice]). The decimals message has a @count
  /// parameter: show it with `trParams({'count': '$decimals'})`.
  static String? validate({required String title, required String price, required int decimals}) {
    if (title.trim().isEmpty) return 'Please enter a title for the plan';
    if (normalizePrice(price, decimals: decimals) != null) return null;
    final Set<String> readings = _priceReadings(price, decimals);
    // No number, or only 0: the price is missing.
    final bool zero = readings.isEmpty
        ? !RegExp(r'^[\d., ]*$').hasMatch(_priceText(price)) || !RegExp('[1-9]').hasMatch(price)
        : readings.length == 1;
    if (zero) return 'Please enter a price greater than 0';
    // Digits the currency cannot hold, or that read two ways.
    return decimals <= 0 ? 'This currency has no decimals: please enter a whole number, like 20000' : 'Please enter the price with at most @count decimals and no thousands separator, like 20000 or 12.5';
  }

  /// [raw] trimmed, without one trailing "." or ",", with no-break spaces as
  /// spaces.
  static String _priceText(String raw) {
    String text = raw.trim().replaceAll(RegExp('[\u00A0\u202F]'), ' ');
    if (text.endsWith('.') || text.endsWith(',')) text = text.substring(0, text.length - 1);
    return text;
  }

  /// Every number [raw] can be read as ([normalizePrice]'s form), in a
  /// currency with [decimals] digits after the point: none when it is not a
  /// number, two when it is ambiguous.
  static Set<String> _priceReadings(String raw, int decimals) {
    final String text = _priceText(raw);
    final Set<String> readings = {};
    if (!RegExp(r'^\d[\d., ]*$').hasMatch(text)) return readings;
    // Every separator groups thousands.
    final String? whole = _priceGroups(text);
    if (whole != null) readings.add(_plainPrice(whole, ''));
    // The last "." or "," is the point, the ones before it group thousands.
    final int point = text.lastIndexOf(RegExp('[.,]'));
    if (decimals > 0 && point > 0) {
      final String fraction = text.substring(point + 1);
      final String? units = _priceGroups(text.substring(0, point), notSeparator: text[point]);
      if (units != null && RegExp('^\\d{1,$decimals}\$').hasMatch(fraction)) readings.add(_plainPrice(units, fraction));
    }
    return readings;
  }

  /// [text]'s digits when it is digits only, or one to three digits then
  /// groups of three, all split by the same "." "," or space (never
  /// [notSeparator]); null otherwise.
  static String? _priceGroups(String text, {String? notSeparator}) {
    if (RegExp(r'^\d+$').hasMatch(text)) return text;
    for (final String separator in const ['.', ',', ' ']) {
      if (separator == notSeparator) continue;
      if (RegExp('^\\d{1,3}(${RegExp.escape(separator)}\\d{3})+\$').hasMatch(text)) return text.replaceAll(separator, '');
    }
    return null;
  }

  /// "0150" and "5" as "150.5"; "0150" and "00" as "150".
  static String _plainPrice(String units, String fraction) {
    final String whole = units.replaceFirst(RegExp(r'^0+(?=\d)'), '');
    final String rest = fraction.replaceFirst(RegExp(r'0+$'), '');
    return rest.isEmpty ? whole : '$whole.$rest';
  }

  /// The plan's lines without blanks or surrounding spaces.
  static List<String> cleanPoints(Iterable<String> lines) => lines.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
}

/// A time written by the website's server or a panel: a Timestamp, else a
/// DateTime, epoch milliseconds, an ISO string or a serialized `{_seconds}`
/// map; null when it is none of these.
Timestamp? subscriptionTimestamp(dynamic value) {
  if (value is Timestamp) return value;
  if (value is DateTime) return Timestamp.fromDate(value);
  if (value is int) return Timestamp.fromMillisecondsSinceEpoch(value);
  if (value is String) {
    final DateTime? parsed = DateTime.tryParse(value);
    return parsed == null ? null : Timestamp.fromDate(parsed);
  }
  if (value is Map) {
    final dynamic seconds = value['_seconds'] ?? value['seconds'];
    final dynamic nanos = value['_nanoseconds'] ?? value['nanoseconds'] ?? 0;
    if (seconds is int) return Timestamp(seconds, nanos is int ? nanos : 0);
  }
  return null;
}
