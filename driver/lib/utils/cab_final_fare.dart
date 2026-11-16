/// The final fare of a Cab ride that follows the traffic (client point 103,
/// APP-SPEC-TRAFFIC-PRICING section 4.3). The Customer app records how the fare
/// was reached in `rides/{id}.trafficPricing` when the ride is booked; when the
/// trip ends the Driver app adds the real minutes and the final price:
///
/// ```
/// final = (distance part + real minutes x price per minute) x multiplier
///         at most estimate x (1 + capPercent / 100)
/// ```
///
/// A shorter trip pays its real, lower price. A ride the customer has already
/// paid keeps the price paid: no money moves after a payment.
library;

/// What the end of a trip writes on the ride.
class CabFinalFare {
  /// The whole minutes from the trip's start to its end; null when the ride
  /// has no recorded start.
  final int? actualMinutes;

  /// The ride's `subTotal` from now on.
  final double fare;

  /// False when [fare] did not follow the real minutes: the ride was paid
  /// before the trip ended and keeps the price paid, worked out from the
  /// estimated minutes. Recorded as `finalFollowsTrip`, so the customer's
  /// price note reads the minutes the price holds, not the real ones.
  final bool followsTrip;

  const CabFinalFare({required this.actualMinutes, required this.fare, this.followsTrip = true});

  /// The final fare of a ride with the [block] `trafficPricing`, [fare] being
  /// its `subTotal` so far. [discount] is the coupon recorded at booking: the
  /// fare never goes below it, so a total can never be negative. Null when the
  /// ride has no block: it is priced as it always was.
  static CabFinalFare? workOut({
    required Map<String, dynamic>? block,
    required double fare,
    required DateTime? startedAt,
    required DateTime endedAt,
    required bool paid,
    double discount = 0,
  }) {
    if (block == null) return null;
    final int? minutes = startedAt == null ? null : realMinutes(startedAt, endedAt);
    final double perMinute = _amount(block['perMinute']);
    // No real minutes, no time charged, or paid already: the fare stays.
    if (minutes == null || perMinute <= 0 || paid) return CabFinalFare(actualMinutes: minutes, fare: fare, followsTrip: !paid);

    final double multiplier = _multiplier(block['multiplier']);
    final double estimate = _amount(block['estimate']);
    double price = (_distancePart(block, multiplier, perMinute) + minutes * perMinute) * multiplier;
    final double? cap = _capPercent(block['capPercent']);
    if (cap != null && estimate > 0) {
      final double most = estimate * (1 + cap / 100);
      if (price > most) price = most;
    }
    if (price < discount) price = discount;
    return CabFinalFare(actualMinutes: minutes, fare: _round2(price));
  }

  /// `trafficPricing` after the trip: the real minutes, the final price, the
  /// traffic charge inside it, and whether that price followed the real
  /// minutes ([followsTrip]).
  Map<String, dynamic> applyTo(Map<String, dynamic> block) {
    final double multiplier = _multiplier(block['multiplier']);
    final double charge = fare - _distancePart(block, multiplier, _amount(block['perMinute']));
    return {...block, 'actualMinutes': actualMinutes, 'final': _round2(fare), 'trafficCharge': charge > 0 ? _round2(charge) : 0.0, 'finalFollowsTrip': followsTrip};
  }

  /// The whole minutes between the trip's start and end, never negative.
  static int realMinutes(DateTime startedAt, DateTime endedAt) {
    final int seconds = endedAt.difference(startedAt).inSeconds;
    return seconds <= 0 ? 0 : (seconds / 60).round();
  }

  /// The distance part the ride was booked with. A block without it reads it
  /// back from the estimate.
  static double _distancePart(Map<String, dynamic> block, double multiplier, double perMinute) {
    final double? kept = _number(block['distancePart']);
    if (kept != null && kept >= 0) return kept;
    final double part = _amount(block['estimate']) / multiplier - _amount(block['estimatedMinutes']) * perMinute;
    return part > 0 ? part : 0;
  }

  static double _multiplier(Object? value) {
    final double m = _amount(value);
    return m > 1 ? m : 1;
  }

  static double? _capPercent(Object? value) {
    final double? cap = _number(value);
    return cap != null && cap >= 0 ? cap : null;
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

  static double _round2(double v) => (v * 100).roundToDouble() / 100;
}
