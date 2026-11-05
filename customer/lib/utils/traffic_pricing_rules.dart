/// Prices that follow the traffic (client point 103, APP-SPEC-TRAFFIC-PRICING),
/// as data: a price per minute on top of the price per km, busy-hour and
/// busy-zone multipliers and what an order records. Unit tested in
/// test/traffic_pricing_rules_test.dart; Firestore and Google are read by
/// TrafficPricingService (lib/service/traffic_pricing_service.dart).
///
/// ```
/// price = (distance part as today + minutes x price per minute) x multiplier
/// ```
///
/// With no price per minute and no multiplier a price is exactly today's: a
/// vehicle type, carrier or region without the new fields never changes.
library;

/// The services of `regions/{id}.trafficPricing.services`.
abstract final class TrafficServices {
  static const String cab = 'cab';
  static const String parcel = 'parcel';
  static const String delivery = 'delivery';
}

/// `trafficPricing.multiplierReason` on an order.
abstract final class TrafficReasons {
  static const String busyHour = 'busy_hour';
  static const String busyZone = 'busy_zone';
}

double? _number(Object? value) {
  if (value == null || value is bool) return null;
  final double? d = value is num ? value.toDouble() : double.tryParse(value.toString().trim());
  return d != null && d.isFinite ? d : null;
}

/// A number the admin saved, 0 when it is missing, unreadable or negative.
double trafficAmount(Object? value) {
  final double? d = _number(value);
  return d != null && d > 0 ? d : 0;
}

/// "HH:MM" as minutes since midnight, null when it is not a time.
int? _minutesOf(Object? value) {
  final RegExpMatch? m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch((value ?? '').toString().trim());
  if (m == null) return null;
  final int h = int.parse(m.group(1)!), min = int.parse(m.group(2)!);
  return h < 24 && min < 60 ? h * 60 + min : null;
}

/// One row of `trafficPricing.busyHours`, in the region's local time.
class TrafficBusyHour {
  /// 1 = Monday ... 7 = Sunday, as `DateTime.weekday`.
  final Set<int> days;
  final int start;
  final int end;
  final double multiplier;

  const TrafficBusyHour({required this.days, required this.start, required this.end, required this.multiplier});

  /// A row, or null when its days or times cannot be read.
  static TrafficBusyHour? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final Object? days = raw['days'];
    final int? start = _minutesOf(raw['start']), end = _minutesOf(raw['end']);
    final double? multiplier = _number(raw['multiplier']);
    if (days is! Iterable || start == null || end == null || multiplier == null) return null;
    final Set<int> list = days.map(_number).whereType<double>().map((d) => d.toInt()).where((d) => d >= 1 && d <= 7).toSet();
    return list.isEmpty ? null : TrafficBusyHour(days: list, start: start, end: end, multiplier: multiplier);
  }

  /// [minuteOfDay] on [weekday] falls in this row; the end is not included. An
  /// end earlier than the start runs past midnight, and the part after
  /// midnight belongs to the day it started on: Monday 22:00-02:00 covers
  /// Tuesday 01:00.
  bool contains({required int weekday, required int minuteOfDay}) {
    if (start == end) return false;
    if (start < end) return days.contains(weekday) && minuteOfDay >= start && minuteOfDay < end;
    final int yesterday = weekday == 1 ? 7 : weekday - 1;
    return (days.contains(weekday) && minuteOfDay >= start) || (days.contains(yesterday) && minuteOfDay < end);
  }
}

/// One row of `trafficPricing.busyZones` (the map area is `zone/{zoneId}.area`).
class TrafficBusyZone {
  final String zoneId;
  final double multiplier;

  const TrafficBusyZone({required this.zoneId, required this.multiplier});

  static TrafficBusyZone? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final String id = (raw['zoneId'] ?? '').toString().trim();
    final double? multiplier = _number(raw['multiplier']);
    return id.isEmpty || multiplier == null ? null : TrafficBusyZone(zoneId: id, multiplier: multiplier);
  }
}

/// `regions/{id}.trafficPricing` as the admin panel saves it. Missing or
/// `enabled` not true: off, none of it applies.
class TrafficPricingSettings {
  final bool enabled;
  final Set<String> services;

  /// Cab: the final price is at most the estimate + this percentage; null = no
  /// cap.
  final double? capPercent;
  final List<TrafficBusyHour> busyHours;
  final List<TrafficBusyZone> busyZones;

  const TrafficPricingSettings({this.enabled = false, this.services = const {}, this.capPercent, this.busyHours = const [], this.busyZones = const []});

  static const TrafficPricingSettings off = TrafficPricingSettings();

  factory TrafficPricingSettings.fromJson(Object? raw) {
    if (raw is! Map) return off;
    final Object? services = raw['services'], hours = raw['busyHours'], zones = raw['busyZones'];
    final double? cap = _number(raw['capPercent']);
    return TrafficPricingSettings(
      enabled: raw['enabled'] == true,
      services: services is Iterable ? services.map((s) => s.toString()).toSet() : const {},
      capPercent: cap != null && cap >= 0 ? cap : null,
      busyHours: hours is Iterable ? hours.map(TrafficBusyHour.fromJson).whereType<TrafficBusyHour>().toList(growable: false) : const [],
      busyZones: zones is Iterable ? zones.map(TrafficBusyZone.fromJson).whereType<TrafficBusyZone>().toList(growable: false) : const [],
    );
  }

  bool appliesTo(String service) => enabled && services.contains(service);

  /// The cap of [service]; null when it is off there or has none.
  double? capFor(String service) => appliesTo(service) ? capPercent : null;
}

/// A price as a bill shows it: the price without traffic ([base]) and the
/// traffic charge ([charge]), which always add up to the price.
class TrafficBillSplit {
  final double base;
  final double charge;

  const TrafficBillSplit(this.base, this.charge);

  /// [total] with its [charge] taken out. The charge is rounded to the
  /// currency's [decimals] and the base is what remains, so the two amounts on
  /// the bill add up to the amount the customer pays.
  factory TrafficBillSplit.of(double total, double charge, {int decimals = 2}) {
    if (charge <= 0 || total <= 0) return TrafficBillSplit(total, 0);
    final double shown = double.parse(charge.toStringAsFixed(decimals < 0 ? 0 : decimals));
    if (shown <= 0) return TrafficBillSplit(total, 0);
    return shown >= total ? TrafficBillSplit(0, total) : TrafficBillSplit(total - shown, shown);
  }
}

/// The multiplier on a price, and why.
class TrafficMultiplier {
  final double value;

  /// [TrafficReasons], null when none applies.
  final String? reason;

  const TrafficMultiplier(this.value, this.reason);

  static const TrafficMultiplier none = TrafficMultiplier(1, null);

  bool get applies => value > 1;

  @override
  bool operator ==(Object other) => other is TrafficMultiplier && other.value == value && other.reason == reason;

  @override
  int get hashCode => Object.hash(value, reason);

  @override
  String toString() => 'TrafficMultiplier($value, $reason)';
}

abstract final class TrafficPricingRules {
  /// The multiplier of [service] at the booking time ([weekday], [minuteOfDay]
  /// in the region's local time) for a pickup [inZone] tells about: the higher
  /// of the busy hour and the busy zone, never both together. 1 when none
  /// applies, or when the region's traffic pricing is off for the service.
  static TrafficMultiplier multiplier({
    required TrafficPricingSettings settings,
    required String service,
    required int weekday,
    required int minuteOfDay,
    required bool Function(String zoneId) inZone,
  }) {
    if (!settings.appliesTo(service)) return TrafficMultiplier.none;
    double hour = 1;
    for (final TrafficBusyHour h in settings.busyHours) {
      if (h.multiplier > hour && h.contains(weekday: weekday, minuteOfDay: minuteOfDay)) hour = h.multiplier;
    }
    double zone = 1;
    for (final TrafficBusyZone z in settings.busyZones) {
      if (z.multiplier > zone && inZone(z.zoneId)) zone = z.multiplier;
    }
    if (hour <= 1 && zone <= 1) return TrafficMultiplier.none;
    return hour >= zone ? TrafficMultiplier(hour, TrafficReasons.busyHour) : TrafficMultiplier(zone, TrafficReasons.busyZone);
  }

  /// (distance part + minutes x price per minute) x multiplier, to 2 decimals.
  /// With no time part and no multiplier: [distancePart], untouched.
  static double price({required double distancePart, double? minutes, double perMinute = 0, TrafficMultiplier multiplier = TrafficMultiplier.none}) {
    final double time = timePart(minutes, perMinute);
    if (time <= 0 && !multiplier.applies) return distancePart;
    return round2((distancePart + time) * multiplier.value);
  }

  /// Minutes x price per minute; 0 when Google gave no minutes.
  static double timePart(double? minutes, double perMinute) => minutes != null && minutes > 0 && perMinute > 0 ? minutes * perMinute : 0;

  /// The minutes with traffic of a Routes API answer: `routes[0].duration`
  /// ("1234s") in whole minutes. Null when it holds no route.
  static int? minutesFromRoutes(Object? body) {
    if (body is! Map) return null;
    final Object? routes = body['routes'];
    if (routes is! List || routes.isEmpty || routes.first is! Map) return null;
    final RegExpMatch? m = RegExp(r'^(\d+(?:\.\d+)?)s$').firstMatch(((routes.first as Map)['duration'] ?? '').toString().trim());
    if (m == null) return null;
    return (double.parse(m.group(1)!) / 60).round();
  }

  /// An order records the block only when a price per minute is set or the
  /// region's traffic pricing is on for the service.
  static bool recorded({required TrafficPricingSettings settings, required String service, required double perMinute}) => perMinute > 0 || settings.appliesTo(service);

  /// `trafficPricing` on rides, parcel_orders and vendor_orders (spec section
  /// 5). [distancePart] goes with a Cab ride: the Driver app works out the final
  /// price from it.
  static Map<String, dynamic> block({
    required double distanceKm,
    required int? estimatedMinutes,
    required double perKm,
    required double perMinute,
    required TrafficMultiplier multiplier,
    required double estimate,
    required double trafficCharge,
    double? capPercent,
    double? distancePart,
  }) => {
    'distanceKm': round2(distanceKm),
    'estimatedMinutes': estimatedMinutes,
    'actualMinutes': null,
    'perKm': perKm,
    'perMinute': perMinute,
    'multiplier': multiplier.value,
    'multiplierReason': multiplier.reason,
    'capPercent': capPercent,
    'estimate': round2(estimate),
    'final': round2(estimate),
    'trafficCharge': trafficCharge > 0 ? round2(trafficCharge) : 0.0,
    if (distancePart != null) 'distancePart': round2(distancePart),
  };

  /// The traffic charge of an order's `trafficPricing`: what the price holds on
  /// top of the distance. 0 when it has none, as on an order from the website,
  /// or an older one, that records no such figure.
  static double chargeOf(Map<String, dynamic>? block) {
    if (block == null) return 0;
    if (block['trafficCharge'] != null) return trafficAmount(block['trafficCharge']);
    final double? part = _number(block['distancePart']);
    return part == null ? 0 : trafficAmount(trafficAmount(block['final']) - part);
  }

  /// A multiplier as the customer reads it: 1.2, 1.25, 2.
  static String multiplierLabel(double value) {
    final String s = value.toStringAsFixed(2);
    return s.replaceFirst(RegExp(r'\.?0+$'), '');
  }

  static double round2(double v) => (v * 100).roundToDouble() / 100;
}
