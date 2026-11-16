import 'package:customer/models/vehicle_type.dart';
import 'package:customer/models/vendor_model.dart';

/// A price that depends on the distance alone: the distance part of a Cab or
/// Intercity fare, or a store order's delivery fee.
///
/// Up to `minimum_delivery_charges_within_km` it is the flat
/// `minimum_delivery_charges`. Beyond it, `delivery_charges_per_km` x the
/// distance, but never less than that minimum: a longer ride or delivery never
/// costs less than a shorter one, whatever the prices are.
class DistanceFare {
  DistanceFare._();

  static double of({required num? perKm, required num? minimum, required num? withinKm, required double distanceKm}) {
    final double floor = _number(minimum);
    if (distanceKm <= _number(withinKm)) return floor;
    final double byDistance = _number(perKm) * distanceKm;
    return byDistance > floor ? byDistance : floor;
  }

  /// The distance part of a Cab or Intercity fare, before the time part and
  /// the busy multiplier (client point 103).
  static double ofVehicle(VehicleType vehicleType, double distanceKm) => of(
    perKm: vehicleType.delivery_charges_per_km,
    minimum: vehicleType.minimum_delivery_charges,
    withinKm: vehicleType.minimum_delivery_charges_within_km,
    distanceKm: distanceKm,
  );

  /// A store order's delivery fee from `settings/DeliveryCharge` or the
  /// store's own delivery charge.
  static double ofDelivery(DeliveryCharge charge, double distanceKm) => of(
    perKm: charge.deliveryChargesPerKm,
    minimum: charge.minimumDeliveryCharges,
    withinKm: charge.minimumDeliveryChargesWithinKm,
    distanceKm: distanceKm,
  );

  static double _number(num? value) => value?.toDouble() ?? 0.0;
}
