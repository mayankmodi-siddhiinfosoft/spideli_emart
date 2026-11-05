/// The "Traffic charge" row of a bill (client point 103): the part of a price
/// the traffic added, from what the order records in `trafficPricing`.
abstract final class TrafficBill {
  /// The traffic charge of an order's `trafficPricing`, what its price holds on
  /// top of the distance. 0 when it has none, as on an order from the website,
  /// or an older one, that records no such figure.
  static double chargeOf(Map<String, dynamic>? block) {
    if (block == null) return 0;
    if (block['trafficCharge'] != null) return _amount(block['trafficCharge']);
    final double? part = _number(block['distancePart']);
    return part == null ? 0 : _amount(_amount(block['final']) - part);
  }

  /// [total] as a bill shows it: the price without traffic and the traffic
  /// charge, rounded to the currency's [decimals], which add up to [total].
  static ({double base, double charge}) split(double total, double charge, {int decimals = 2}) {
    if (charge <= 0 || total <= 0) return (base: total, charge: 0);
    final double shown = double.parse(charge.toStringAsFixed(decimals < 0 ? 0 : decimals));
    if (shown <= 0) return (base: total, charge: 0);
    return shown >= total ? (base: 0, charge: total) : (base: total - shown, charge: shown);
  }

  static double _amount(Object? value) {
    final double? d = _number(value);
    return d != null && d > 0 ? d : 0;
  }

  static double? _number(Object? value) {
    if (value == null || value is bool) return null;
    final double? d = value is num ? value.toDouble() : double.tryParse(value.toString().trim());
    return d != null && d.isFinite ? d : null;
  }
}
