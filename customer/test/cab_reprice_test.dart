import 'dart:async';

import 'package:customer/controllers/cab_ride_options.dart';
import 'package:customer/controllers/cab_traffic_fare.dart';
import 'package:customer/models/vehicle_type.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// A booking screen's controller, reduced to what the route watcher reads. The
/// pickup at 0,0 stops the traffic lookup at its guard: no network here.
class _Booking extends GetxController with CabRideOptions, CabTrafficFare {
  @override
  final RxDouble distance = 0.0.obs;
  @override
  final RxString bottomSheetType = 'conformRide'.obs;
  @override
  final RxDouble totalAmount = 0.0.obs;
  @override
  final RxList<VehicleType> vehicleTypes = <VehicleType>[].obs;

  bool choosing = true;
  int priced = 0;

  /// Added to the price: what the traffic lookup brings, set by a test.
  double extra = 0;

  /// Gates a test holds open: the traffic lookup and the route fetch.
  Completer<void>? refreshGate;
  Completer<void>? readyGate;

  @override
  Future<void>? routeLoading;

  @override
  bool routeStale = false;

  /// What a route fetch finds: null for none (no connection), else a distance.
  double? routeFound;
  int routeFetches = 0;

  @override
  Future<void> getDirections({bool isStopMarker = false}) async {
    routeFetches++;
    final double? found = routeFound;
    routeStale = found == null;
    if (found != null) distance.value = found;
  }

  @override
  Future<void> refreshTrafficFare() async => refreshGate?.future;

  @override
  Future<void> trafficFareReady() async => readyGate?.future;

  @override
  bool get isChoosingRide => choosing;
  @override
  double get pickupLatitude => 0;
  @override
  double get pickupLongitude => 0;
  @override
  double get dropLatitude => 0;
  @override
  double get dropLongitude => 0;
  @override
  String? get rideRegionId => null;
  @override
  double distancePartOf(VehicleType vehicleType) => distance.value * 10;

  /// The next pricing drops the coupon (as the controllers do when the fare no longer allows it).
  bool dropCoupon = false;

  @override
  void calculateTotalAmount() {
    priced++;
    totalAmount.value = distance.value * 10 + extra;
    if (dropCoupon) fareNotice = 'This offer not eligible for this booking';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Future<void> _settle() async {
  for (int i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late _Booking booking;

  setUp(() {
    booking = _Booking()..watchTrafficFare();
  });

  test('a new route on the review sheet re-prices the fare', () async {
    booking.distance.value = 5;
    await _settle();
    expect(booking.priced, 1);
    expect(booking.totalAmount.value, 50);
  });

  test('on the payment sheet too, but never on the vehicle step, after booking, or while a booking is written', () async {
    booking.bottomSheetType.value = 'payment';
    booking.distance.value = 5;
    await _settle();
    expect(booking.priced, 1);

    booking.bottomSheetType.value = 'vehicleSelection';
    booking.distance.value = 6;
    await _settle();
    expect(booking.priced, 1, reason: 'the vehicle step prices each vehicle itself');

    booking.bottomSheetType.value = 'conformRide';
    booking.choosing = false;
    booking.distance.value = 7;
    await _settle();
    expect(booking.priced, 1, reason: 'a ride under way moves the distance with the driver');

    booking.choosing = true;
    booking.placingOrder = true;
    booking.distance.value = 8;
    await _settle();
    expect(booking.priced, 1, reason: 'the booking works its fare out itself');
  });

  test('two route changes in a row: only the last one re-prices', () async {
    booking.distance.value = 5;
    booking.distance.value = 9;
    await _settle();
    expect(booking.priced, 1);
    expect(booking.totalAmount.value, 90);
  });

  test('Confirm Booking waits for the re-price of a new route, then shows its price', () async {
    booking.refreshGate = Completer<void>();
    booking.distance.value = 5; // the new route landed; its minutes are on the way
    await _settle();
    booking.totalAmount.value = 50; // the screen still shows the distance alone
    bool done = false;
    final Future<BookingFareCheck> ready = booking.fareReadyForBooking().then((r) {
      done = true;
      return r;
    });
    await _settle();
    expect(done, isFalse, reason: 'it waits for the re-price');
    booking.extra = 7;
    booking.refreshGate!.complete();
    expect(await ready, BookingFareCheck.priceChanged);
    expect(booking.totalAmount.value, 57);
  });

  test('Confirm Booking waits for the traffic minutes still on their way', () async {
    booking.bottomSheetType.value = 'vehicleSelection';
    booking.distance.value = 5;
    await _settle();
    booking.totalAmount.value = 50;
    booking.readyGate = Completer<void>();
    bool done = false;
    final Future<BookingFareCheck> ready = booking.fareReadyForBooking().then((r) {
      done = true;
      return r;
    });
    await _settle();
    expect(done, isFalse);
    booking.readyGate!.complete();
    expect(await ready, BookingFareCheck.ready);
  });

  test('Confirm Booking waits for a route still being fetched', () async {
    final Completer<void> route = Completer<void>();
    booking.routeLoading = route.future;
    booking.totalAmount.value = 0;
    bool done = false;
    final Future<BookingFareCheck> ready = booking.fareReadyForBooking().then((r) {
      done = true;
      return r;
    });
    await _settle();
    expect(done, isFalse, reason: 'the new pickup, destination or stop is not routed yet');
    booking.distance.value = 8; // the route lands
    route.complete();
    expect(await ready, BookingFareCheck.priceChanged);
    expect(booking.totalAmount.value, 80);
  });

  test('Confirm Booking books nothing while the places on screen have no route', () async {
    booking.bottomSheetType.value = 'vehicleSelection';
    booking.distance.value = 5;
    await _settle();
    booking.totalAmount.value = 50;
    booking.routeStale = true; // the new destination's route failed or timed out
    expect(await booking.fareReadyForBooking(), BookingFareCheck.noRoute);
    expect(booking.routeFetches, 1, reason: 'it asked for the route once more');
    expect(booking.totalAmount.value, 50, reason: 'no fare is worked out for a route there is not');
  });

  test('a route that failed once is fetched again at Confirm, and its fare shown', () async {
    booking.bottomSheetType.value = 'vehicleSelection';
    booking.distance.value = 5;
    await _settle();
    booking.totalAmount.value = 50;
    booking.routeStale = true; // the first fetch timed out
    booking.routeFound = 12; // the connection is back
    booking.placingOrder = true; // as the Confirm handler sets it
    expect(await booking.fareReadyForBooking(), BookingFareCheck.priceChanged);
    expect(booking.totalAmount.value, 120);
    expect(booking.routeStale, isFalse);
    expect(await booking.fareReadyForBooking(), BookingFareCheck.ready, reason: 'the next tap books it');
  });

  test('a coupon dropped at Confirm is shown, even when the total came out the same', () async {
    booking.bottomSheetType.value = 'vehicleSelection';
    booking.distance.value = 5;
    await _settle();
    booking.totalAmount.value = 50;
    booking.dropCoupon = true;
    expect(await booking.fareReadyForBooking(), BookingFareCheck.priceChanged);
    expect(booking.fareNotice, 'This offer not eligible for this booking');
  });

  test('a message raised while the fare is worked out is kept for after the loader', () async {
    booking.bottomSheetType.value = 'vehicleSelection';
    booking.distance.value = 5;
    await _settle();
    booking.fareNotice = 'old';
    booking.totalAmount.value = 50;
    expect(await booking.fareReadyForBooking(), BookingFareCheck.ready);
    expect(booking.fareNotice, isNull, reason: 'only what this check raised is shown');
  });

  test('a new route of exactly the same length is still priced again', () async {
    booking.distance.value = 5;
    await _settle();
    expect(booking.priced, 1);
    booking.routeSettled(5); // a route fetch ended with the same distance
    await _settle();
    expect(booking.priced, 2);
  });

  test('Confirm Booking: a price that changed is shown first, the same price books', () async {
    booking.bottomSheetType.value = 'vehicleSelection';
    booking.distance.value = 5;
    await _settle();
    booking.totalAmount.value = 40; // the price on screen, from an earlier quote
    expect(await booking.fareReadyForBooking(), BookingFareCheck.priceChanged);
    expect(booking.totalAmount.value, 50);
    expect(await booking.fareReadyForBooking(), BookingFareCheck.ready);
  });
}
