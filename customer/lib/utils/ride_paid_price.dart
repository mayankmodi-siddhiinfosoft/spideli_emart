import 'dart:math' as math;

/// The price a Cab or Intercity ride was paid at (client point 103).
///
/// A payment is worked out from the ride's `subTotal` when Pay Now is tapped.
/// A gateway can take a while, and meanwhile the driver may end the trip and
/// record a different final fare. The price paid is the ride's price from then
/// on: the payment writes it back with the paid state, in the same transaction
/// as the read of the ride as it is stored, so the ride, its receipt and the
/// driver's credit all hold what the customer paid.
abstract final class RidePaidPrice {
  /// The fields to write with the paid state, for a ride [stored] as it is now
  /// and paid on [paidSubTotal]. Empty when the ride already holds that price.
  ///
  /// The traffic block follows: its `final` and `trafficCharge` become the
  /// price paid's, and `finalFollowsTrip: false` says the price holds the
  /// estimated minutes, not the real ones. A ride whose trip end is recorded
  /// at the price paid (paid at the end, as asked) is left as it is.
  static Map<String, dynamic> fields(Map<String, dynamic> stored, double paidSubTotal) {
    if (!paidSubTotal.isFinite || paidSubTotal < 0) return const {};
    final Map<String, dynamic> out = {};
    final double? storedSubTotal = _number(stored['subTotal']);
    if (storedSubTotal == null || !_same(storedSubTotal, paidSubTotal)) out['subTotal'] = paidSubTotal.toString();

    final Object? raw = stored['trafficPricing'];
    if (raw is Map) {
      final bool ended = raw['actualMinutes'] != null;
      final double? recordedFinal = _number(raw['final']);
      final bool endedAtPricePaid = ended && recordedFinal != null && _same(recordedFinal, paidSubTotal);
      if (!endedAtPricePaid) {
        final double paid = _round2(paidSubTotal);
        out['trafficPricing.final'] = paid;
        final double? distancePart = _number(raw['distancePart']);
        if (distancePart != null) out['trafficPricing.trafficCharge'] = _round2(math.max(0, paid - distancePart));
        out['trafficPricing.finalFollowsTrip'] = false;
      }
    }
    return out;
  }

  static bool _same(double a, double b) => (a - b).abs() < 0.005;

  static double? _number(Object? value) {
    if (value == null || value is bool) return null;
    final double? d = value is num ? value.toDouble() : double.tryParse(value.toString().trim());
    return d != null && d.isFinite ? d : null;
  }

  static double _round2(double v) => (v * 100).roundToDouble() / 100;
}
