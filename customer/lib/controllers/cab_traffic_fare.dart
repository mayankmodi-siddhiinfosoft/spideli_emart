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
/// What Confirm Booking finds before it books ([CabTrafficFare.fareReadyForBooking]).
enum BookingFareCheck {
  /// The fare on screen is the fare to book.
  ready,

  /// The fare changed (new route, minutes, busy time, coupon): shown first.
  priceChanged,

  /// The places on screen have no route (still loading, or failed).
  noRoute,
}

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

  /// The booking sheet on screen ('vehicleSelection', 'payment', 'conformRide', ...).
  RxString get bottomSheetType;

  /// Works out the fare of the chosen vehicle: subtotal, coupon, taxes, total.
  void calculateTotalAmount();

  /// The total [calculateTotalAmount] works out.
  RxDouble get totalAmount;

  /// True from the Confirm Booking tap until the ride is written: the booking
  /// works its fare out itself ([fareReadyForBooking]), so a re-price still on
  /// its way must not change it, and a second tap does nothing.
  bool placingOrder = false;

  /// The re-price the route watcher is running, if any.
  Future<void>? _repricing;

  /// The route on screen being worked out (Directions or OSRM), if any.
  Future<void>? get routeLoading;

  /// True while the route on screen does not match its points: its fetch is
  /// still running or failed (no route, no connection, timed out).
  bool get routeStale;

  /// Works the route out again for the points on screen.
  Future<void> getDirections({bool isStopMarker = false});

  /// A message about the fare raised while Confirm Booking worked it out
  /// (e.g. a coupon the new fare no longer allows), shown once its loader
  /// has closed: a toast shown under the loader is dismissed with it.
  String? fareNotice;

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

  /// The sheets that show a fare already worked out by [calculateTotalAmount].
  static const Set<String> _quotedSheets = {'payment', 'conformRide'};

  /// Follows the route: every new distance asks again, once the route is known.
  /// A fare already worked out (the payment and review sheets) is worked out
  /// again for the new route: the review sheet's pickup, destination and stops
  /// can still change, and the subtotal must be the new route's, as the traffic
  /// line and the recorded `trafficPricing` are.
  void watchTrafficFare() {
    ever<double>(distance, (d) => _repricing = _repriceFor(d));
  }

  Future<void> _repriceFor(double d) async {
    try {
      await refreshTrafficFare();
    } catch (_) {
      // No minutes for the new route: it is priced without them.
    }
    if (d != distance.value || placingOrder || !isChoosingRide || !_quotedSheets.contains(bottomSheetType.value)) return;
    calculateTotalAmount();
  }

  /// A route fetch for the points on screen ended. A new route exactly as long
  /// as the old one leaves [distance] unchanged and the watcher silent, so its
  /// minutes and fare are asked for here.
  void routeSettled(double distanceBefore) {
    if (distance.value > 0 && distance.value == distanceBefore) _repricing = _repriceFor(distance.value);
  }

  /// Confirm Booking: waits for a route still being worked out and the
  /// re-price that follows it (a pickup, destination or stop changed on the
  /// review sheet), then works the fare out again, at the booking time.
  /// [BookingFareCheck.priceChanged]: the sheet now shows the new price, and
  /// the customer confirms that one. [BookingFareCheck.noRoute]: the places
  /// on screen have no route yet, so there is no fare to book.
  Future<BookingFareCheck> fareReadyForBooking() async {
    final double shown = totalAmount.value;
    fareNotice = null;
    try {
      // The route requests time out after 10 s; this bound is a backstop.
      await routeLoading?.timeout(const Duration(seconds: 12));
    } catch (_) {
      // Still running or failed: routeStale says so.
    }
    if (routeStale) {
      // The last fetch failed (no connection, timed out): each Confirm asks
      // once more for the places on screen.
      try {
        await getDirections().timeout(const Duration(seconds: 12));
      } catch (_) {
        // Still no route.
      }
    }
    // The fare on screen is for the points routed last, not the ones shown.
    if (routeStale) return BookingFareCheck.noRoute;
    // The watcher's re-price starts as the new distance lands.
    await Future<void>.delayed(Duration.zero);
    try {
      // Bounded (spec F27): the tap must not wait for an answer that never comes.
      await _repricing?.timeout(const Duration(seconds: 12));
      await trafficFareReady().timeout(const Duration(seconds: 12));
    } catch (_) {
      // Priced with the minutes known by now.
    }
    calculateTotalAmount();
    // A coupon dropped just now is a change even if the total came out the same.
    if (fareNotice != null) return BookingFareCheck.priceChanged;
    return (totalAmount.value - shown).abs() < 0.005 ? BookingFareCheck.ready : BookingFareCheck.priceChanged;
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
    // The route may have been cleared meanwhile (a ride that ended resets it).
    if (run == _trafficRun) trafficMinutes.value = pickupLatitude == 0 || dropLatitude == 0 ? null : minutes;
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
