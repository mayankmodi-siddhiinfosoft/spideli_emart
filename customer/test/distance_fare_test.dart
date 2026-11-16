import 'package:customer/models/vehicle_type.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/utils/distance_fare.dart';
import 'package:customer/utils/traffic_pricing_rules.dart';
import 'package:flutter_test/flutter_test.dart';

/// A price that depends on the distance: the minimum is a floor, so a longer
/// ride or delivery never costs less than a shorter one.
void main() {
  // As on the Xiaomi: a minimum of 30 up to 3 km, then 3 per km.
  VehicleType convertible({num? perKm = 3, num? minimum = 30, num? withinKm = 3}) =>
      VehicleType(delivery_charges_per_km: perKm, minimum_delivery_charges: minimum, minimum_delivery_charges_within_km: withinKm);

  test('up to the minimum distance the ride pays the minimum fare', () {
    expect(DistanceFare.ofVehicle(convertible(), 2.64), 30);
    expect(DistanceFare.ofVehicle(convertible(), 3), 30, reason: 'the minimum distance itself is still covered');
  });

  test('a longer ride whose price per km comes to less pays the minimum, never less', () {
    // It used to be 3.31 x 3 = 9.93: cheaper than the 2.64 km ride's 30.
    expect(DistanceFare.ofVehicle(convertible(), 3.31), 30);
    expect(DistanceFare.ofVehicle(convertible(), 9.99), 30);
  });

  test('once the price per km comes to more than the minimum, the ride pays per km', () {
    expect(DistanceFare.ofVehicle(convertible(), 10), 30);
    expect(DistanceFare.ofVehicle(convertible(), 12), 36);
    expect(DistanceFare.ofVehicle(convertible(perKm: 15), 4), 60, reason: 'past the minimum distance at once');
  });

  test('the fare never goes down as the distance goes up', () {
    for (final VehicleType v in [
      convertible(),
      convertible(perKm: 15),
      convertible(perKm: 0),
      convertible(withinKm: 0),
      convertible(minimum: 0),
      convertible(perKm: 4.63, minimum: 15.33, withinKm: 5),
    ]) {
      double previous = -1;
      for (int tenths = 0; tenths <= 300; tenths++) {
        final double fare = DistanceFare.ofVehicle(v, tenths / 10);
        expect(fare, greaterThanOrEqualTo(previous), reason: '${v.toJson()} at ${tenths / 10} km');
        previous = fare;
      }
    }
  });

  test('a vehicle with no minimum fare pays per km from the first km', () {
    expect(DistanceFare.ofVehicle(convertible(minimum: 0, withinKm: 0), 3.31), closeTo(9.93, 1e-9));
    expect(DistanceFare.ofVehicle(VehicleType(delivery_charges_per_km: 3), 3.31), closeTo(9.93, 1e-9), reason: 'prices left out read as 0');
  });

  test('a ride with no route yet (0 km) shows the minimum fare, as before', () {
    expect(DistanceFare.ofVehicle(convertible(), 0), 30);
    expect(DistanceFare.ofVehicle(VehicleType(), 0), 0);
  });

  test('a vehicle read from Firestore with prices left out reads them as 0', () {
    final VehicleType stored = VehicleType.fromJson({'id': 'v1', 'delivery_charges_per_km': 3});
    expect(DistanceFare.ofVehicle(stored, 3.31), closeTo(9.93, 1e-9));
  });

  test('the busy multiplier and the time part apply on top of the floored distance part', () {
    final double part = DistanceFare.ofVehicle(convertible(), 3.31);
    // The ride on the Xiaomi: Busy area x1.5, no price per minute.
    expect(TrafficPricingRules.price(distancePart: part, multiplier: const TrafficMultiplier(1.5, TrafficReasons.busyZone)), 45);
    expect(TrafficPricingRules.price(distancePart: part, minutes: 10, perMinute: 2, multiplier: const TrafficMultiplier(1.5, TrafficReasons.busyZone)), 75);
  });
  group('a store order\'s delivery fee', () {
    // settings/DeliveryCharge or a store's own: 500 up to 5 km, then 50 per km.
    DeliveryCharge charge({num? perKm = 50, num? minimum = 500, num? withinKm = 5}) =>
        DeliveryCharge(deliveryChargesPerKm: perKm, minimumDeliveryCharges: minimum, minimumDeliveryChargesWithinKm: withinKm);

    test('up to the minimum distance it is the minimum delivery charge, as before', () {
      expect(DistanceFare.ofDelivery(charge(), 0), 500);
      expect(DistanceFare.ofDelivery(charge(), 5), 500);
    });

    test('a longer delivery whose price per km comes to less pays the minimum, never less', () {
      // It used to be 5.56 x 50 = 278: cheaper than the 500 of a 4 km delivery.
      expect(DistanceFare.ofDelivery(charge(), 5.56), 500);
      expect(DistanceFare.ofDelivery(charge(), 12), 600, reason: 'per km once that comes to more');
    });

    test('a price per km above the minimum is charged per km from the minimum distance on, as before', () {
      expect(DistanceFare.ofDelivery(charge(perKm: 100, minimum: 200, withinKm: 1), 5.56), closeTo(556, 1e-9));
    });

    test('settings saved without a minimum charge per km from the start, as before', () {
      expect(DistanceFare.ofDelivery(DeliveryCharge.fromJson({'delivery_charges_per_km': 10}), 3), 30);
      expect(DistanceFare.ofDelivery(DeliveryCharge(), 3), 0);
    });

    test('the fee never goes down as the distance goes up', () {
      for (final DeliveryCharge c in [charge(), charge(perKm: 100), charge(perKm: 0), charge(withinKm: 0), charge(minimum: 0)]) {
        double previous = -1;
        for (int tenths = 0; tenths <= 300; tenths++) {
          final double fee = DistanceFare.ofDelivery(c, tenths / 10);
          expect(fee, greaterThanOrEqualTo(previous), reason: '${c.toJson()} at ${tenths / 10} km');
          previous = fee;
        }
      }
    });
  });
}
