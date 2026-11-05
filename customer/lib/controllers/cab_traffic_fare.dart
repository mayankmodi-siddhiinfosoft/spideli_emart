import 'package:customer/controllers/cab_ride_options.dart';
import 'package:customer/models/vehicle_type.dart';
import 'package:customer/service/traffic_pricing_service.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/traffic_pricing_rules.dart';
import 'package:get/get.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

/// The Cab fare that follows the traffic (client point 103), shared by the city
/// cab and intercity flows: while the customer is choosing, the minutes with
/// traffic for the route and the busy multiplier, and what the ride records.
/// With no price per minute and no multiplier a fare is exactly today's.
mixin CabTrafficFare on GetxController, CabRideOptions {
  /// The minutes with traffic; null while unknown, or when Google gives none.
  final RxnInt trafficMinutes = RxnInt();
  final Rx<TrafficMultiplier> trafficMultiplier = TrafficMultiplier.none.obs;

  TrafficPricingSettings _trafficSettings = TrafficPricingSettings.off;
  int _trafficRun = 0;
  Future<void>? _trafficLoading;

  // The controllers' own fields.
  RxDouble get distance;
  RxList<VehicleType> get vehicleTypes;
  String? get rideRegionId;
  double distancePartOf(VehicleType vehicleType);
  double get pickupLatitude;
  double get pickupLongitude;
  double get dropLatitude;
  double get dropLongitude;

  /// True while no ride exists yet: a ride under way moves [distance] with the
  /// driver and is never priced again here.
  bool get isChoosingRide;

  /// The region the fare is priced in.
  String? get trafficRegionId => rideRegionId ?? TrafficPricingService.regionAtPoint(pickupLatitude, pickupLongitude);

  double perMinuteOf(VehicleType vehicleType) => vehicleType.perMinuteIn(trafficRegionId);

  /// The cap on the final price in the ride's region, null when it has none.
  double? get trafficCapPercent => _trafficSettings.capFor(TrafficServices.cab);

  /// [distancePart] (the fare as it has always been worked out) with the time
  /// part and the multiplier.
  double trafficFare(double distancePart, VehicleType vehicleType) => TrafficPricingRules.price(
    distancePart: distancePart,
    minutes: trafficMinutes.value?.toDouble(),
    perMinute: perMinuteOf(vehicleType),
    multiplier: trafficMultiplier.value,
  );

  /// What [fare] of [vehicleType] holds on top of the distance: its traffic
  /// charge. 0 when no traffic pricing applies.
  double trafficChargeIn(VehicleType vehicleType, double fare) {
    final double charge = fare - distancePartOf(vehicleType);
    return charge > 0 ? charge : 0;
  }

  /// Follows the route: every new distance asks again, once the route is known.
  void watchTrafficFare() {
    ever<double>(distance, (_) => refreshTrafficFare());
  }

  Future<void> refreshTrafficFare() => _trafficLoading = _refreshTrafficFare();

  /// Waits for the answer still on its way, so a fare accepted right after the
  /// route appeared already has its minutes.
  Future<void> trafficFareReady() async => _trafficLoading;

  Future<void> _refreshTrafficFare() async {
    final int run = ++_trafficRun;
    if (!isChoosingRide) return;
    if (distance.value <= 0 || pickupLatitude == 0 || dropLatitude == 0) {
      trafficMinutes.value = null;
      trafficMultiplier.value = TrafficMultiplier.none;
      return;
    }
    await RegionService.ensureLoaded();
    final String? region = trafficRegionId;
    final TrafficPricingSettings settings = await TrafficPricingService.settings(region);
    if (run != _trafficRun) return;
    _trafficSettings = settings;
    updateTrafficMultiplier();
    // As the website: Google is asked only when a price per minute is set.
    final bool charged = vehicleTypes.any((v) => v.perMinuteIn(region) > 0);
    final int? minutes = charged
        ? await TrafficPricingService.minutes(
            origin: LatLng(pickupLatitude, pickupLongitude),
            destination: LatLng(dropLatitude, dropLongitude),
            stops: stops.map((s) => LatLng(s.lat, s.lng)).toList(),
          )
        : null;
    if (run == _trafficRun) trafficMinutes.value = minutes;
  }

  /// The busy multiplier at this moment: the booking time decides it.
  void updateTrafficMultiplier() {
    trafficMultiplier.value = TrafficPricingService.multiplierAt(
      settings: _trafficSettings,
      service: TrafficServices.cab,
      regionId: trafficRegionId,
      latitude: pickupLatitude,
      longitude: pickupLongitude,
    );
  }

  /// `rides.trafficPricing` for a booking at [estimate]; null when the ride has
  /// neither a price per minute nor traffic pricing in its region.
  Map<String, dynamic>? trafficBlock({required VehicleType vehicleType, required double distancePart, required double estimate}) {
    final double perMinute = perMinuteOf(vehicleType);
    if (!TrafficPricingRules.recorded(settings: _trafficSettings, service: TrafficServices.cab, perMinute: perMinute)) return null;
    return TrafficPricingRules.block(
      distanceKm: distance.value,
      estimatedMinutes: perMinute > 0 ? trafficMinutes.value : null,
      perKm: trafficAmount(vehicleType.delivery_charges_per_km),
      perMinute: perMinute,
      multiplier: trafficMultiplier.value,
      capPercent: trafficCapPercent,
      estimate: estimate,
      trafficCharge: estimate - distancePart,
      distancePart: distancePart,
    );
  }
}
