import 'package:customer/utils/maintenance_mode.dart';
import 'package:customer/utils/booking_attempt.dart';
import 'package:customer/utils/booking_payment.dart';
import 'package:customer/utils/gateway_request.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:customer/utils/address_format.dart';
import 'package:customer/payment/create_razor_pay_order_model.dart';
import 'package:customer/payment/rozorpay_conroller.dart';
import 'package:customer/utils/gateway_charge.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/utils/region_service.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'dart:math' as math;
import 'dart:math' as maths;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/collection_name.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/cab_ride_options.dart';
import 'package:customer/controllers/cab_traffic_fare.dart';
import 'package:customer/models/cab_order_model.dart';
import 'package:customer/models/coupon_model.dart';
import 'package:customer/models/payment_model/cod_setting_model.dart';
import 'package:customer/models/payment_model/flutter_wave_model.dart';
import 'package:customer/models/payment_model/hosted_gateway_settings.dart';
import 'package:customer/models/payment_model/mercado_pago_model.dart';
import 'package:customer/models/payment_model/mid_trans.dart';
import 'package:customer/models/payment_model/orange_money.dart';
import 'package:customer/models/payment_model/pay_fast_model.dart';
import 'package:customer/models/payment_model/pay_stack_model.dart';
import 'package:customer/models/payment_model/paypal_model.dart';
import 'package:customer/models/payment_model/paytm_model.dart';
import 'package:customer/models/payment_model/razorpay_model.dart';
import 'package:customer/models/payment_model/stripe_model.dart';
import 'package:customer/models/payment_model/wallet_setting_model.dart';
import 'package:customer/models/payment_model/xendit.dart';
import 'package:customer/models/popular_destination.dart';
import 'package:customer/models/tax_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/vehicle_type.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/payment/mercado_pago_screen.dart';
import 'package:customer/payment/pay_fast_screen.dart';
import 'package:customer/payment/get_paytm_txt_token.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateway_checkout.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateways.dart';
import 'package:customer/payment/midtrans_screen.dart';
import 'package:customer/payment/orange_pay_screen.dart';
import 'package:customer/payment/paystack/pay_stack_screen.dart';
import 'package:customer/payment/paystack/pay_stack_url_model.dart';
import 'package:customer/payment/paystack/paystack_url_genrater.dart';
import 'package:customer/payment/stripe_failed_model.dart';
import 'package:customer/payment/xendit_model.dart';
import 'package:customer/payment/xendit_screen.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/platform_fee_charge.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/wallet_checkout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart' as flutterMap;
import 'package:flutter_paypal/flutter_paypal.dart';
import 'package:flutter_polyline_points/flutter_polyline_points.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:get/get.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart' as latlong;
import 'package:location/location.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:uuid/uuid.dart';

import '../screen_ui/multi_vendor_service/wallet_screen/wallet_screen.dart';
import '../themes/app_them_data.dart';
import 'package:customer/utils/external_wallet.dart';
import 'package:customer/utils/distance_fare.dart';

class IntercityHomeController extends GetxController with CabRideOptions, CabTrafficFare {
  RxList<PopularDestination> popularDestination = <PopularDestination>[].obs;

  late GoogleMapController mapController;
  final flutterMap.MapController mapOsmController = flutterMap.MapController();

  final Rx<TextEditingController> sourceTextEditController = TextEditingController().obs;
  final Rx<TextEditingController> destinationTextEditController = TextEditingController().obs;

  final Rx<TextEditingController> couponCodeTextEditController = TextEditingController().obs;

  final Rx<Location> currentLocation = Location().obs;

  final RxSet<Marker> markers = <Marker>{}.obs;
  final RxList<flutterMap.Marker> osmMarker = <flutterMap.Marker>[].obs;
  final RxList<latlong.LatLng> routePoints = <latlong.LatLng>[].obs;

  final Rx<LatLng> currentPosition = LatLng(23.0225, 72.5714).obs;

  final Rx<LatLng> departureLatLong = const LatLng(0.0, 0.0).obs;
  final Rx<LatLng> destinationLatLong = const LatLng(0.0, 0.0).obs;
  final Rx<latlong.LatLng> departureLatLongOsm = latlong.LatLng(0.0, 0.0).obs;
  final Rx<latlong.LatLng> destinationLatLongOsm = latlong.LatLng(0.0, 0.0).obs;

  final RxBool isLoading = true.obs;

  @override
  final RxDouble distance = 0.0.obs;
  final RxString duration = ''.obs;

  BitmapDescriptor? departureIcon, destinationIcon, taxiIcon, stopIcon;
  Widget? departureIconOsm, destinationIconOsm, taxiIconOsm, stopIconOsm;

  RxList<TaxModel> taxList = <TaxModel>[].obs;
  @override
  RxList<VehicleType> vehicleTypes = <VehicleType>[].obs;
  Rx<VehicleType> selectedVehicleType = VehicleType().obs;

  Rx<UserModel> userModel = UserModel().obs;
  Rx<UserModel> driverModel = UserModel().obs;
  Rx<CabOrderModel> currentOrder = CabOrderModel().obs;

  final RxString selectedPaymentMethod = ''.obs;
  @override
  final RxString bottomSheetType = 'location'.obs;

  RxDouble subTotal = 0.0.obs;
  RxDouble discount = 0.0.obs;
  RxDouble taxAmount = 0.0.obs;
  @override
  RxDouble totalAmount = 0.0.obs;
  RxDouble orderTaxAmount = 0.0.obs;
  RxDouble platformTaxAmount = 0.0.obs;

  /// The platform fee in [totalAmount] (0 when not charged).
  RxDouble platformFee = 0.0.obs;

  bool isOsmMapReady = false;

  Rx<CouponModel> selectedCouponModel = CouponModel().obs;

  @override
  void onInit() {
    super.onInit();
    watchTrafficFare();
    initData();
  }

  Future<void> initData() async {
    if (Constant.selectedMapType == 'osm') {
      mapOsmController;
    }

    await setIcons();
    await FireStoreUtils.getPopularDestination().then((value) {
      popularDestination.value = value;
    });
    await getVehicleType();
    isLoading.value = false;
  }

  RxList<CouponModel> cabCouponList = <CouponModel>[].obs;

  Future<void> getVehicleType() async {
    final vehicleList = await FireStoreUtils.getVehicleType();
    vehicleTypes.value = vehicleList;
    if (vehicleTypes.isNotEmpty) {
      selectedVehicleType.value = vehicleTypes.first;
    }
    // A route chosen before the vehicle types arrived has no minutes yet.
    unawaited(refreshTrafficFare());

    await getPaymentSettings(regionId: rideRegionId);

    await _userSub?.cancel();
    _userSub = FireStoreUtils.fireStore.collection(CollectionName.users).doc(FireStoreUtils.getCurrentUid()).snapshots().listen((userSnapshot) async {
      if (!userSnapshot.exists) return;

      userModel.value = UserModel.fromJson(userSnapshot.data()!);

      if (userModel.value.inProgressOrderID != null && userModel.value.inProgressOrderID!.isNotEmpty) {
        String? validRideId;

        for (final dynamic raw in userModel.value.inProgressOrderID!) {
          final String id = (raw ?? '').toString();
          // A ride that ended without a trip is being dropped from the list.
          if (id.isEmpty || id == _endedRideId) continue;
          final rideDoc = await FireStoreUtils.fireStore.collection(CollectionName.rides).doc(id).get();

          if (rideDoc.exists && (rideDoc.data()?['rideType'] ?? '').toString().toLowerCase() == "intercity") {
            // The matching ride, not simply the first id of the list.
            validRideId = id;
            break;
          }
        }

        // No intercity ride among them: follow nothing (never `doc(null)`, which
        // is a brand new auto-id document).
        _followRide(validRideId);
      } else {
        _followRide(null);
        bottomSheetType.value = 'location';
        if (Constant.currentLocation != null) {
          setDepartureMarker(Constant.currentLocation!.latitude, Constant.currentLocation!.longitude);
          searchPlaceNameOSM();
        }
      }
    });

    final coupons = await FireStoreUtils.getCabCoupon();
    cabCouponList.value = coupons;
  }

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _userSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _rideSub;
  String? _rideSubId;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _rideDriverSub;
  String? _rideDriverSubId;

  /// The ride that ended without a trip and is being dropped from
  /// `inProgressOrderID` (handled once).
  String? _endedRideId;

  /// The ride id and payment method its last snapshot stored.
  String? _storedPaymentMethod;

  /// Follows one ride document (null: none). Re-following the same id is a
  /// no-op, so a change to the user document does not stack listeners.
  void _followRide(String? rideId) {
    if (rideId != null && rideId == _rideSubId && _rideSub != null) return;
    _rideSub?.cancel();
    _rideSub = null;
    _rideSubId = rideId;
    if (rideId == null) {
      _followRideDriver(null);
      return;
    }
    _rideSub = FireStoreUtils.fireStore.collection(CollectionName.rides).doc(rideId).snapshots().listen((rideSnapshot) async {
      if (!rideSnapshot.exists) return;

      final rideData = rideSnapshot.data()!;
      currentOrder.value = CabOrderModel.fromJson(rideData);
      final status = currentOrder.value.status;

      if (status == Constant.driverAccepted || status == Constant.orderInTransit) {
        // A driver is on the ride: make sure `rides.regionId` holds the
        // DRIVER's region, filling it only when the Driver app left it
        // empty (never replacing one that is already there).
        currentOrder.value.regionId = await FireStoreUtils.ensureRideRegion(
          collection: CollectionName.rides,
          orderId: currentOrder.value.id,
          driverId: currentOrder.value.driverId,
          currentRegionId: currentOrder.value.regionId,
        );
        // An assigned-but-empty driverId is not an assignment: `doc('')`
        // throws ArgumentError from inside this ride listener, and
        // `doc(null)` would quietly follow a brand new auto-id document.
        _followRideDriver((currentOrder.value.driverId ?? '').trim());
      } else {
        // Back with the dispatch ("Driver Rejected" nulls driverId) or over:
        // the previous driver is no longer followed.
        _followRideDriver(null);
      }

      print("Current Ride Status: $status");
      if (status == Constant.orderPlaced || status == Constant.driverPending || status == Constant.driverRejected || (status == Constant.orderAccepted && currentOrder.value.driverId == null)) {
        bottomSheetType.value = 'waitingForDriver';
      } else if (status == Constant.driverAccepted || status == Constant.orderInTransit) {
        bottomSheetType.value = 'driverDetails';
        sourceTextEditController.value.text = displayAddress(currentOrder.value.sourceLocationName);
        destinationTextEditController.value.text = displayAddress(currentOrder.value.destinationLocationName);
        // The stored method only when it changed on this ride: a Change made
        // on the screen (stored only once paid) survives unrelated ride writes
        // such as the driver's trip end.
        final String storedMethod = '${currentOrder.value.id}|${currentOrder.value.paymentMethod ?? ''}';
        if (storedMethod != _storedPaymentMethod) {
          _storedPaymentMethod = storedMethod;
          selectedPaymentMethod.value = currentOrder.value.paymentMethod ?? '';
        }
        calculateTotalAmountAfterAccept();
      } else if (status == Constant.orderCompleted) {
        userModel.value.inProgressOrderID!.remove(rideId);
        await FireStoreUtils.updateUser(userModel.value);
        bottomSheetType.value = 'location';
        Get.back();
      } else if (status == Constant.orderCancelled || status == Constant.orderRejected) {
        await _rideEnded(rideId);
      }
    });
  }

  /// Follows the accepted driver's position (null / '': none).
  void _followRideDriver(String? driverId) {
    final String id = (driverId ?? '').trim();
    if (id.isNotEmpty && id == _rideDriverSubId && _rideDriverSub != null) return;
    _rideDriverSub?.cancel();
    _rideDriverSub = null;
    _rideDriverSubId = id.isEmpty ? null : id;
    if (id.isEmpty) return;
    _rideDriverSub = FireStoreUtils.fireStore.collection(CollectionName.users).doc(id).snapshots().listen((event) async {
      if (event.exists && event.data() != null) {
        UserModel driverModel0 = UserModel.fromJson(event.data()!);
        driverModel.value = driverModel0;
        await refreshPaymentRegion();
        await updateDriverRoute(driverModel0);
      }
    });
  }

  /// The ride ended without a trip while the customer was waiting on it: the
  /// dispatch auto-cancelled it (no driver accepted it within
  /// `orderAutoCancelDuration`) or the panel cancelled / rejected it. Leaves
  /// the "Waiting for driver" sheet and drops the ride from
  /// `inProgressOrderID`, so the screen no longer attaches to it.
  Future<void> _rideEnded(String rideId) async {
    if (_endedRideId == rideId) return;
    _endedRideId = rideId;
    _followRide(null);
    final CabOrderModel ended = currentOrder.value;
    // The screen is back to choosing a ride: the ended one must not price the
    // next (its region, its route's minutes) nor send Continue to its driver.
    currentOrder.value = CabOrderModel();
    driverModel.value = UserModel();
    // The customer's own cancel resets the screen and says so itself.
    if (ended.cancelledBy != 'customer') {
      ShowToastDialog.showToast(CabRideCancellation.endedMessage(ended));
      resetRideOptions();
      polyLines.clear();
      markers.clear();
      osmMarker.clear();
      routePoints.clear();
      sourceTextEditController.value.clear();
      destinationTextEditController.value.clear();
      departureLatLong.value = const LatLng(0.0, 0.0);
      destinationLatLong.value = const LatLng(0.0, 0.0);
      departureLatLongOsm.value = latlong.LatLng(0.0, 0.0);
      destinationLatLongOsm.value = latlong.LatLng(0.0, 0.0);
      bottomSheetType.value = 'location';
      // The route's measures too: the same route chosen again then changes
      // the distance, and its traffic minutes are asked for again.
      distance.value = 0.0;
      duration.value = '';
    }
    // The traffic fare follows the screen's route now (none after a reset).
    unawaited(refreshTrafficFare());
    userModel.value.inProgressOrderID?.remove(rideId);
    await FireStoreUtils.removeInProgressOrder(rideId);
  }

  @override
  void onClose() {
    _userSub?.cancel();
    _rideSub?.cancel();
    _rideDriverSub?.cancel();
    super.onClose();
  }

  Future<void> updateDriverRoute(UserModel driverModel) async {
    try {
      final order = currentOrder.value;

      final driverLat = driverModel.location!.latitude ?? 0.0;
      final driverLng = driverModel.location!.longitude ?? 0.0;

      if (driverLat == 0.0 || driverLng == 0.0) return;

      // Get pickup and destination
      final pickupLat = order.sourceLocation?.latitude ?? 0.0;
      final pickupLng = order.sourceLocation?.longitude ?? 0.0;
      final destLat = order.destinationLocation?.latitude ?? 0.0;
      final destLng = order.destinationLocation?.longitude ?? 0.0;

      if (Constant.selectedMapType == 'osm') {
        /// For OpenStreetMap
        routePoints.clear();

        if (order.status == Constant.driverAccepted) {
          // DRIVER → PICKUP
          await fetchRouteWithWaypoints([latlong.LatLng(driverLat, driverLng), latlong.LatLng(pickupLat, pickupLng)]);
        } else if (order.status == Constant.orderInTransit) {
          // PICKUP → (unreached stops) → DESTINATION
          await fetchRouteWithWaypoints([latlong.LatLng(pickupLat, pickupLng), ...unreachedStopPoints(order).map((p) => latlong.LatLng(p.latitude, p.longitude)), latlong.LatLng(destLat, destLng)]);
        }
        updateRouteMarkers(driverModel);
      } else {
        /// For Google Maps
        if (order.status == Constant.driverAccepted) {
          await fetchGoogleRouteBetween(LatLng(driverLat, driverLng), LatLng(pickupLat, pickupLng));
        } else if (order.status == Constant.orderInTransit) {
          await fetchGoogleRouteBetween(LatLng(pickupLat, pickupLng), LatLng(destLat, destLng), waypoints: unreachedStopPoints(order));
        }
        updateRouteMarkers(driverModel);
      }
    } catch (e) {
      print("Error in updateDriverRoute: $e");
    }
  }

  Future<void> updateRouteMarkers(UserModel driverModel) async {
    try {
      final order = currentOrder.value;
      if (order.driver == null || driverModel.location == null) return;

      final driverLat = driverModel.location!.latitude ?? 0.0;
      final driverLng = driverModel.location!.longitude ?? 0.0;
      final pickupLat = order.sourceLocation?.latitude ?? 0.0;
      final pickupLng = order.sourceLocation?.longitude ?? 0.0;
      final destLat = order.destinationLocation?.latitude ?? 0.0;
      final destLng = order.destinationLocation?.longitude ?? 0.0;

      markers.clear();
      osmMarker.clear();

      final departureBytes = await Constant().getBytesFromAsset('assets/images/location_black3x.png', 50);
      final destinationBytes = await Constant().getBytesFromAsset('assets/images/location_orange3x.png', 50);
      final driverBytesRaw =
          (Constant.sectionConstantModel?.markerIcon?.isNotEmpty ?? false)
              ? await Constant().getBytesFromUrl(Constant.sectionConstantModel!.markerIcon!, width: 120)
              : await Constant().getBytesFromAsset('assets/images/ic_cab.png', 50);

      departureIcon = BitmapDescriptor.fromBytes(departureBytes);
      destinationIcon = BitmapDescriptor.fromBytes(destinationBytes);
      taxiIcon = BitmapDescriptor.fromBytes(driverBytesRaw);

      if (Constant.selectedMapType == 'osm') {
        if (order.status == Constant.driverAccepted) {
          osmMarker.addAll([
            flutterMap.Marker(point: latlong.LatLng(pickupLat, pickupLng), width: 40, height: 40, child: Image.asset('assets/images/location_black3x.png', width: 40)),
            flutterMap.Marker(
              point: latlong.LatLng(driverLat, driverLng),
              width: 45,
              height: 45,
              rotate: true,
              child: CachedNetworkImage(
                width: 50,
                height: 50,
                imageUrl: Constant.sectionConstantModel!.markerIcon.toString(),
                placeholder: (context, url) => Constant.loader(),
                errorWidget: (context, url, error) => SizedBox(width: 30, height: 30, child: CircularProgressIndicator(strokeWidth: 2)),
              ),
            ),
          ]);
        } else if (order.status == Constant.orderInTransit) {
          osmMarker.addAll([
            flutterMap.Marker(point: latlong.LatLng(destLat, destLng), width: 40, height: 40, child: Image.asset('assets/images/location_orange3x.png', width: 40)),
            flutterMap.Marker(
              point: latlong.LatLng(driverLat, driverLng),
              width: 45,
              height: 45,
              rotate: true,
              child: CachedNetworkImage(
                width: 50,
                height: 50,
                imageUrl: Constant.sectionConstantModel!.markerIcon.toString(),
                placeholder: (context, url) => Constant.loader(),
                errorWidget: (context, url, error) => SizedBox(width: 30, height: 30, child: CircularProgressIndicator(strokeWidth: 2)),
              ),
            ),
          ]);
        }
      } else {
        if (order.status == Constant.driverAccepted) {
          markers.addAll([
            Marker(
              markerId: const MarkerId("pickup"),
              position: LatLng(pickupLat, pickupLng),
              infoWindow: InfoWindow(title: "Pickup Location".tr),
              icon: departureIcon ?? BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueGreen),
            ),
            Marker(markerId: const MarkerId("driver"), position: LatLng(driverLat, driverLng), infoWindow: InfoWindow(title: "Driver at Pickup".tr), icon: taxiIcon ?? BitmapDescriptor.defaultMarker),
          ]);
        } else if (order.status == Constant.orderInTransit) {
          markers.addAll([
            Marker(
              markerId: const MarkerId("destination"),
              position: LatLng(destLat, destLng),
              infoWindow: InfoWindow(title: "Destination Location".tr),
              icon: destinationIcon ?? BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed),
            ),
            Marker(markerId: const MarkerId("driver"), position: LatLng(driverLat, driverLng), infoWindow: InfoWindow(title: "Driver Location".tr), icon: taxiIcon ?? BitmapDescriptor.defaultMarker),
          ]);
        }
      }

      update();
    } catch (e) {
      print("❌ Error in updateRouteMarkers: $e");
    }
  }

  /// Stops of a live ride the driver has not reached yet, in order.
  List<LatLng> unreachedStopPoints(CabOrderModel order) {
    return order.orderedStops
        .where((s) => s['reached'] != true && s['lat'] is num && s['lng'] is num)
        .map((s) => LatLng((s['lat'] as num).toDouble(), (s['lng'] as num).toDouble()))
        .toList();
  }

  Future<void> fetchGoogleRouteBetween(LatLng originPoint, LatLng destPoint, {List<LatLng> waypoints = const []}) async {
    final origin = '${originPoint.latitude},${originPoint.longitude}';
    final destination = '${destPoint.latitude},${destPoint.longitude}';
    final waypointsParam = waypoints.isEmpty ? '' : '&waypoints=${Uri.encodeComponent(waypoints.map((p) => '${p.latitude},${p.longitude}').join('|'))}';
    final url = Uri.parse(
      'https://maps.googleapis.com/maps/api/directions/json'
      '?origin=$origin&destination=$destination$waypointsParam'
      '&mode=driving&key=${Constant.mapAPIKey}',
    );

    try {
      final response = await http.get(url);
      final data = json.decode(response.body);

      if (data['status'] == 'OK') {
        final route = data['routes'][0];
        final encodedPolyline = route['overview_polyline']['points'];
        final decodedPoints = PolylinePoints.decodePolyline(encodedPolyline);
        final coordinates = decodedPoints.map((e) => LatLng(e.latitude, e.longitude)).toList();

        addPolyLine(coordinates);

        // Distance + duration update (all legs: through the stops)
        num meters = 0;
        num seconds = 0;
        for (final leg in route['legs'] as List) {
          meters += leg['distance']['value'];
          seconds += leg['duration']['value'];
        }
        final totalDistance = meters / 1000.0;
        final totalDuration = seconds / 60.0;

        distance.value = totalDistance;
        duration.value = '${totalDuration.toStringAsFixed(0)} min';
      } else {
        print('Google Directions API error: ${data['status']}');
      }
    } catch (e) {
      print("Error fetching driver route: $e");
    }
  }

  void calculateTotalAmountAfterAccept() {
    // Values reset, never new Rx objects: a sheet already built listens to these.
    taxAmount.value = 0.0;
    discount.value = 0.0;
    orderTaxAmount.value = 0.0;
    platformTaxAmount.value = 0.0;
    subTotal.value = double.parse(currentOrder.value.subTotal.toString());
    discount.value = double.parse(currentOrder.value.discount ?? '0.0');

    for (var taxElement in Constant.orderProductTaxList ?? []) {
      orderTaxAmount.value += Constant.calculateTax(amount: (subTotal.value - discount.value).toString(), taxModel: taxElement);
    }

    // The platform fee (and its taxes) the ride recorded when it was booked.
    final PlatformFeeCharge platformCharge = PlatformFeeCharge.recorded(currentOrder.value.platformFee, currentOrder.value.platformTax);
    platformFee.value = platformCharge.fee;
    platformTaxAmount.value = platformCharge.taxAmount();
    taxAmount.value = orderTaxAmount.value + platformTaxAmount.value;
    totalAmount.value = (subTotal.value - discount.value) + platformFee.value + taxAmount.value;
    update();
  }

  @override
  void calculateTotalAmount() {
    // Values reset, never new Rx objects: the review sheet already built
    // listens to these, and a new route re-prices it while it is open.
    subTotal.value = 0.0;
    taxAmount.value = 0.0;
    discount.value = 0.0;
    totalAmount.value = 0.0;
    platformTaxAmount.value = 0.0;
    orderTaxAmount.value = 0.0;
    // The booking time decides the busy multiplier.
    updateTrafficMultiplier();
    subTotal.value = getAmount(selectedVehicleType.value);

    if (selectedCouponModel.value.id != null) {
      discount.value = Constant.calculateDiscount(amount: subTotal.value.toString(), offerModel: selectedCouponModel.value);
      // A coupon must leave something to pay: a cheaper vehicle or a shorter
      // route can bring the fare under it, as the coupon check on the sheet says.
      if (discount.value >= subTotal.value) {
        selectedCouponModel.value = CouponModel();
        couponCodeTextEditController.value.clear();
        discount.value = 0.0;
        fareNotice = "This offer not eligible for this booking";
        ShowToastDialog.showToast("This offer not eligible for this booking".tr);
      }
    }

    for (var taxElement in Constant.orderProductTaxList ?? []) {
      orderTaxAmount.value += Constant.calculateTax(amount: (subTotal.value - discount.value).toString(), taxModel: taxElement);
    }

    // Platform fee and its taxes only while the admin has it enabled.
    final PlatformFeeCharge platformCharge = PlatformFeeCharge.current();
    platformFee.value = platformCharge.fee;
    platformTaxAmount.value = platformCharge.taxAmount();
    taxAmount.value = orderTaxAmount.value + platformTaxAmount.value;
    totalAmount.value = (subTotal.value - discount.value) + platformFee.value + taxAmount.value;

    update();
  }

  /// What Pay Now charges, kept when the payment starts ([startPayment]): the
  /// ride, the method, the total and the `subTotal` it was worked out from.
  /// While a gateway is open the ride's snapshots can change the screen's
  /// method and total (the driver ends the trip) or end the ride; the payment
  /// completes with what was charged, and the price paid stays the ride's
  /// price ([RidePaidPrice]).
  ({CabOrderModel ride, String method, double total, double subTotal})? _charged;

  /// True while a payment is being recorded ([completeOrder]): Pay Now is
  /// hidden and does nothing.
  final RxBool paying = false.obs;

  /// Pay Now: keeps what this payment charges. Every Pay Now calls it, so a
  /// payment cancelled at its gateway is replaced by the next one. False (the
  /// customer is told) when this ride is paid and only its record is to come.
  bool startPayment() {
    if (BookingPayment.blocked(BookingPayment.rideScope(currentOrder.value.id))) return false;
    _charged = (ride: currentOrder.value, method: selectedPaymentMethod.value, total: totalAmount.value, subTotal: subTotal.value);
    return true;
  }

  /// Once a ride is paid, whenever that is known: it is no longer in progress.
  Future<void> _afterPaid() => TransactionGuard.after(() async {
        userModel.value.inProgressOrderID ??= [];
        userModel.value.inProgressOrderID!.clear();
        await FireStoreUtils.updateUser(userModel.value);
      });

  Future<void> completeOrder() async {
    // One payment at a time.
    if (paying.value) return;
    final charged = _charged;
    _charged = null;
    final CabOrderModel ride = charged?.ride ?? currentOrder.value;
    final String method = charged?.method ?? selectedPaymentMethod.value;
    final String scope = BookingPayment.rideScope(ride.id);
    final int mark = TransactionGuard.mark();
    // Pay Now stays hidden until the payment is recorded (a transaction:
    // the ride's snapshot shows it paid only once the server has it), so
    // a second tap can never start a second charge.
    paying.value = true;
    ShowToastDialog.showLoader("Please wait...".tr);
    try {
      if (method == PaymentGateway.cod.name) {
        final String? methodBefore = ride.paymentMethod;
        try {
          await BookingPayment.requireUnpaid(scope);
          ride.paymentMethod = method;
          await FireStoreUtils.updateRidePayment(ride);
        } catch (e) {
          ride.paymentMethod = methodBefore;
          BookingPayment.tell(e);
          return;
        }
        ShowToastDialog.closeLoader();
        ShowToastDialog.showToast("Payment method changed".tr);
        if (TransactionGuard.leftSince(mark)) return;
        Get.back();
        Get.back();
        return;
      }

      // The amount charged and the price it was worked out from.
      final double paidTotal = charged?.total ?? totalAmount.value;
      final double paidSubTotal = charged?.subTotal ?? subTotal.value;
      ride.paymentStatus = true;
      // rides.regionId = the driver's region (the Driver app writes it on accept too).
      ride.regionId ??= (driverModel.value.regionId?.isNotEmpty == true ? driverModel.value.regionId : null);
      ride.paymentMethod = method;
      // The ride on screen too, when it is still this one.
      if (currentOrder.value.id == ride.id) currentOrder.value.paymentStatus = true;

      if (method == PaymentGateway.wallet.name) {
        // The debit, its wallet row and the ride's paid state in ONE
        // transaction (WalletCheckout): never money taken on an unpaid ride,
        // nor twice for one ride (the same row on every attempt).
        WalletTransactionModel transactionModel = WalletTransactionModel(
          id: AttemptIds.of(scope, Constant.getUuid),
          amount: paidTotal,
          date: Timestamp.now(),
          paymentMethod: PaymentGateway.wallet.name,
          transactionUser: "customer",
          userId: FireStoreUtils.getCurrentUid(),
          isTopup: false,
          orderId: ride.id,
          regionId: ride.regionId,
          note: "Cab Amount debited".tr,
          paymentStatus: "success",
          serviceType: Constant.parcelServiceType,
        );
        final PaidOnce once = PaidOnce();
        final WalletPayOutcome outcome = await WalletCheckout.pay(
          commit: () => FireStoreUtils.payFromWallet(
            amount: paidTotal,
            userId: FireStoreUtils.getCurrentUid(),
            walletTransaction: transactionModel,
            orderWrites: [once.refuse(FireStoreUtils.ridePaymentWrite(ride, paidSubTotal: paidSubTotal))],
            scope: scope,
            label: 'Ride',
            checks: paidTotal > 0 ? const [] : [BookingPayment.paid(CollectionName.rides, ride.id)],
            onLate: _afterPaid,
          ),
        );
        if (once.alreadyPaid) {
          ShowToastDialog.closeLoader();
          TransactionGuard.show(AlreadyDoneException(scope));
          if (!TransactionGuard.leftSince(mark)) Get.back();
          return;
        }
        if (outcome != WalletPayOutcome.paid) {
          ride.paymentStatus = false;
          if (currentOrder.value.id == ride.id) currentOrder.value.paymentStatus = false;
          ShowToastDialog.closeLoader();
          WalletCheckout.showFailure(outcome);
          return;
        }
      } else {
        try {
          await BookingPayment.recordRide(ride, paidSubTotal: paidSubTotal, onLate: _afterPaid);
        } catch (e) {
          // The gateway has the money: the app saves the payment by itself.
          ShowToastDialog.closeLoader();
          if (!TransactionGuard.leftSince(mark)) Get.back();
          TransactionGuard.show(e is TransactionBusyException ? e : const UnconfirmedException(paid: true));
          return;
        }
      }

      unawaited(_afterPaid());
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast("Payment successfully".tr);
      if (!TransactionGuard.leftSince(mark)) Get.back();
    } catch (e) {
      log('ride payment: $e');
      ShowToastDialog.closeLoader();
      TransactionGuard.show(e);
    } finally {
      paying.value = false;
    }
  }

  /// One ride booked at a time, whatever the taps: the same id on every
  /// attempt of it until its result is known ([BookingAttempt]).
  static const String _bookingScope = '${BookingAttempt.rides}intercity';

  Future<void> placeOrder() async {
    DestinationLocation sourceLocation = DestinationLocation(
      latitude: Constant.selectedMapType == 'osm' ? departureLatLongOsm.value.latitude : departureLatLong.value.latitude,
      longitude: Constant.selectedMapType == 'osm' ? departureLatLongOsm.value.longitude : departureLatLong.value.longitude,
    );

    DestinationLocation destinationLocation = DestinationLocation(
      latitude: Constant.selectedMapType == 'osm' ? destinationLatLongOsm.value.latitude : destinationLatLong.value.latitude,
      longitude: Constant.selectedMapType == 'osm' ? destinationLatLongOsm.value.longitude : destinationLatLong.value.longitude,
    );

    CabOrderModel orderModel = CabOrderModel();
    // rides.regionId at creation: the region the pickup resolves to, if known
    // (the Driver app writes the driver's region on accept).
    orderModel.regionId = RegionService.regionAt(sourceLocation.latitude, sourceLocation.longitude);
    orderModel.distance = distance.value.toString();
    orderModel.duration = duration.value;
    orderModel.vehicleId = selectedVehicleType.value.id;
    orderModel.vehicleType = selectedVehicleType.value;
    orderModel.authorID = FireStoreUtils.getCurrentUid();
    orderModel.sourceLocationName = sourceTextEditController.value.text;
    orderModel.destinationLocationName = destinationTextEditController.value.text;

    orderModel.sourceLocation = sourceLocation;
    orderModel.destinationLocation = destinationLocation;
    orderModel.author = userModel.value;
    orderModel.subTotal = subTotal.value.toString();
    orderModel.discount = discount.value.toString();
    orderModel.couponCode = selectedCouponModel.value.code;
    orderModel.couponId = selectedCouponModel.value.id;

    orderModel.taxSetting = Constant.orderProductTaxList;
    // Recorded as charged (it was not written at all before, while the
    // payment added the current fee): "0.0" / [] when the fee is disabled.
    final PlatformFeeCharge platformCharge = PlatformFeeCharge.current();
    orderModel.platformFee = platformCharge.feeField;
    orderModel.platformTax = platformCharge.taxes;
    orderModel.adminCommissionType =
        Constant.sectionConstantModel!.adminCommision != null && Constant.sectionConstantModel!.adminCommision!.isEnabled == true
            ? Constant.sectionConstantModel!.adminCommision!.commissionType.toString()
            : null;
    orderModel.adminCommission =
        Constant.sectionConstantModel!.adminCommision != null && Constant.sectionConstantModel!.adminCommision!.isEnabled == true
            ? Constant.sectionConstantModel!.adminCommision!.amount.toString()
            : null;
    orderModel.couponCode = couponCodeTextEditController.value.text;
    orderModel.paymentMethod = selectedPaymentMethod.value;
    orderModel.paymentStatus = false;
    orderModel.triggerDelevery = Timestamp.now();
    orderModel.tipAmount = "0.0";
    orderModel.scheduleReturnDateTime = Timestamp.now();
    orderModel.rideType = 'intercity';
    orderModel.roundTrip = false;
    orderModel.sectionId = Constant.sectionConstantModel!.id;
    orderModel.createdAt = Timestamp.now();
    orderModel.otpCode = (maths.Random().nextInt(9000) + 1000).toString(); // Generate a 4-digit OTP
    orderModel.status = Constant.orderPlaced;
    orderModel.scheduleDateTime = Timestamp.now();
    // Stops, passengers, instructions, written-only, rider (spec 4.8).
    applyRideOptions(orderModel);
    final Map<String, dynamic>? trafficPricing = trafficBlock(vehicleType: selectedVehicleType.value, distancePart: distancePartOf(selectedVehicleType.value), estimate: subTotal.value);
    ShowToastDialog.showLoader("Please wait".tr);
    // After the booking is saved, whenever that is known: the customer's
    // region and ride in progress, then the booking email (not waited for).
    Future<void> afterSaved() async {
      await TransactionGuard.after(() async {
        await FireStoreUtils.addCustomerRegion(orderModel.regionId);
        userModel.value.inProgressOrderID ??= [];
        if (!userModel.value.inProgressOrderID!.contains(orderModel.id)) userModel.value.inProgressOrderID!.add(orderModel.id);
        await FireStoreUtils.updateUser(userModel.value);
      });
      unawaited(TransactionGuard.after(() => FireStoreUtils.sendCabBookEmail(orderModel: orderModel)));
      bottomSheetType.value = 'waitingForDriver';
    }

    // Creation write: the model's fields plus `stops` (which toJson leaves out
    // so later customer-side updates never undo a stop the driver reached).
    try {
      // Another ride than one whose result is not known yet is not sent.
      orderModel.id = await BookingAttempt.begin(
        _bookingScope,
        BookingAttempt.sign([
          sourceLocation.latitude,
          sourceLocation.longitude,
          destinationLocation.latitude,
          destinationLocation.longitude,
          [for (final stop in stops) [stop.lat, stop.lng]],
          orderModel.vehicleId,
          orderModel.subTotal,
          orderModel.discount,
          orderModel.couponId,
          orderModel.paymentMethod,
          orderModel.passengers,
          orderModel.instructions,
          orderModel.writtenCommunicationOnly,
          orderModel.rideFor,
        ]),
        const Uuid().v4,
      );
      final ref = FireStoreUtils.fireStore.collection(CollectionName.rides).doc(orderModel.id);
      await FireStoreUtils.saveOnline(
        [
          WalletOrderWrite.create(ref, {
            ...orderModel.toJson(),
            if (orderModel.stops != null) 'stops': orderModel.stops,
            if (trafficPricing != null) 'trafficPricing': trafficPricing,
          }),
        ],
        scope: _bookingScope,
        id: orderModel.id!,
        label: 'Ride',
        onLate: afterSaved,
      );
    } catch (e) {
      BookingPayment.tell(e);
      return;
    }
    await afterSaved();
    ShowToastDialog.closeLoader();
  }

  /// The fare of [vehicleType]: the distance part, with the time part and the
  /// busy multiplier when the admin set them (client point 103).
  double getAmount(VehicleType vehicleType) => trafficFare(distancePartOf(vehicleType), vehicleType);

  /// The fare as it depends on the distance alone, at least the vehicle's
  /// minimum fare ([DistanceFare]).
  @override
  double distancePartOf(VehicleType vehicleType) => DistanceFare.ofVehicle(vehicleType, distance.value);

  void setDepartureMarker(double lat, double long) {
    if (Constant.selectedMapType == 'osm') {
      _setOsmMarker(lat, long, isDeparture: true);
    } else {
      _setGoogleMarker(lat, long, isDeparture: true);
    }
  }

  void setDestinationMarker(double lat, double lng) {
    if (Constant.selectedMapType == 'osm') {
      _setOsmMarker(lat, lng, isDeparture: false);
    } else {
      _setGoogleMarker(lat, lng, isDeparture: false);
    }
  }

  void setStopMarker(double lat, double lng, int index) {
    if (Constant.selectedMapType == 'osm') {
      // Add new stop marker without clearing
      osmMarker.add(flutterMap.Marker(point: latlong.LatLng(lat, lng), width: 40, height: 40, child: stopIconOsm!));

      getDirections(isStopMarker: true);
    } else {
      final markerId = MarkerId('Stop $index');

      markers.removeWhere((marker) => marker.markerId == markerId);
      markers.add(Marker(markerId: markerId, infoWindow: InfoWindow(title: 'Stop ${String.fromCharCode(index + 65)}'), position: LatLng(lat, lng), icon: stopIcon!));

      getDirections();
    }
  }

  void _setOsmMarker(double lat, double lng, {required bool isDeparture}) {
    final marker = flutterMap.Marker(point: latlong.LatLng(lat, lng), width: 40, height: 40, child: isDeparture ? departureIconOsm! : destinationIconOsm!);
    if (isDeparture) {
      departureLatLongOsm.value = latlong.LatLng(lat, lng);
    } else {
      destinationLatLongOsm.value = latlong.LatLng(lat, lng);
    }
    osmMarker.add(marker);
    if (departureLatLongOsm.value.latitude != 0 && destinationLatLongOsm.value.latitude != 0) {
      getDirections();
      animateToSource(lat, lng);
    }
  }

  void _setGoogleMarker(double lat, double lng, {required bool isDeparture}) {
    final LatLng pos = LatLng(lat, lng);
    final markerId = MarkerId(isDeparture ? 'Departure' : 'Destination');
    final icon = isDeparture ? departureIcon! : destinationIcon!;
    final title = isDeparture ? 'Departure'.tr : 'Destination'.tr;

    if (isDeparture) {
      departureLatLong.value = pos;
    } else {
      destinationLatLong.value = pos;
    }

    // Remove only the matching departure/destination marker
    markers.removeWhere((marker) => marker.markerId == markerId);

    // Add new marker
    markers.add(Marker(markerId: markerId, position: pos, icon: icon, infoWindow: InfoWindow(title: title)));

    mapController.animateCamera(CameraUpdate.newLatLngZoom(pos, 14));

    if (departureLatLong.value.latitude != 0 && destinationLatLong.value.latitude != 0) {
      getDirections();
    } else {
      mapController.animateCamera(CameraUpdate.newCameraPosition(CameraPosition(target: LatLng(lat, lng), zoom: 14)));
    }
  }

  /// The route on screen being worked out (Directions or OSRM), if any:
  /// Confirm Booking waits for it ([fareReadyForBooking]).
  @override
  Future<void>? routeLoading;

  /// Works the route out again for the points on screen; [routeLoading] until
  /// it is done.
  @override
  bool routeStale = false;

  /// The latest route fetch: an earlier one that ends later does not decide [routeStale].
  int _routeRun = 0;

  @override
  Future<void> getDirections({bool isStopMarker = false}) {
    final double before = distance.value;
    final int run = ++_routeRun;
    routeStale = true;
    // Re-priced as the new distance lands (the watcher), or here when a route
    // was applied with exactly the same length; never when none was found.
    final Future<void> route = _getDirections(isStopMarker: isStopMarker, run: run).then((applied) {
      if (run == _routeRun) routeStale = !applied;
      if (applied) routeSettled(before);
    }, onError: (Object e) {
      // Still stale: the places on screen have no route.
      log("getDirections failed: $e");
    });
    routeLoading = route;
    return route;
  }

  /// [run]: this fetch's number; a fetch that is no longer the latest
  /// applies nothing (a slow answer for older points never overwrites a newer route).
  Future<bool> _getDirections({bool isStopMarker = false, required int run}) async {
    if (Constant.selectedMapType == 'osm') {
      final wayPoints = <latlong.LatLng>[];

      // Only add valid source
      if (departureLatLongOsm.value.latitude != 0.0 && departureLatLongOsm.value.longitude != 0.0) {
        wayPoints.add(departureLatLongOsm.value);
      }

      // Stops A, B, … in order (spec 4.8): the route, distance and fare go
      // through them.
      wayPoints.addAll(stops.map((s) => latlong.LatLng(s.lat, s.lng)));

      // Only add valid destination
      if (destinationLatLongOsm.value.latitude != 0.0 && destinationLatLongOsm.value.longitude != 0.0) {
        wayPoints.add(destinationLatLongOsm.value);
      }

      if (!isStopMarker) osmMarker.clear();

      // Add source marker
      if (departureLatLongOsm.value.latitude != 0.0 && departureLatLongOsm.value.longitude != 0.0) {
        osmMarker.add(flutterMap.Marker(point: departureLatLongOsm.value, width: 40, height: 40, child: departureIconOsm!));
      }

      // Add destination marker
      if (destinationLatLongOsm.value.latitude != 0.0 && destinationLatLongOsm.value.longitude != 0.0) {
        osmMarker.add(flutterMap.Marker(point: destinationLatLongOsm.value, width: 40, height: 40, child: destinationIconOsm!));
      }

      // Stop markers
      for (int i = 0; i < stops.length; i++) {
        osmMarker.add(flutterMap.Marker(point: latlong.LatLng(stops[i].lat, stops[i].lng), width: 30, height: 30, child: _stopBadge(i)));
      }

      final hasSource = departureLatLongOsm.value.latitude != 0.0 && departureLatLongOsm.value.longitude != 0.0;
      final hasDestination = destinationLatLongOsm.value.latitude != 0.0 && destinationLatLongOsm.value.longitude != 0.0;
      if (hasSource && hasDestination && wayPoints.length >= 2) {
        return fetchRouteWithWaypoints(wayPoints, isLatest: () => run == _routeRun);
      }
      return false;
    } else {
      // Google Maps path
      markers.removeWhere((marker) => marker.markerId.value.startsWith('Stop '));
      for (int i = 0; i < stops.length; i++) {
        markers.add(
          Marker(
            markerId: MarkerId('Stop $i'),
            infoWindow: InfoWindow(title: '${'Stop'.tr} ${CabRideOptions.stopLabel(i)}'),
            position: LatLng(stops[i].lat, stops[i].lng),
            icon: stopIcon ?? BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueOrange),
          ),
        );
      }
      return fetchGoogleRouteWithWaypoints(isLatest: () => run == _routeRun);
    }
  }

  @override
  void onStopsChanged() {
    getDirections();
  }

  Widget _stopBadge(int index) {
    return Container(
      decoration: BoxDecoration(color: AppThemeData.primary300, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2)),
      alignment: Alignment.center,
      child: Text(CabRideOptions.stopLabel(index), style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
    );
  }

  /// The Google route for the points on screen. True when it was applied
  /// (distance, duration and the polyline set), false when there is none.
  ///
  /// [isLatest]: false once a newer route was asked for; its answer is then
  /// dropped.
  Future<bool> fetchGoogleRouteWithWaypoints({bool Function()? isLatest}) async {
    if (departureLatLong.value.latitude == 0.0 || destinationLatLong.value.latitude == 0.0) return false;

    final origin = '${departureLatLong.value.latitude},${departureLatLong.value.longitude}';
    final destination = '${destinationLatLong.value.latitude},${destinationLatLong.value.longitude}';

    final url = Uri.parse(
      'https://maps.googleapis.com/maps/api/directions/json'
      '?origin=$origin&destination=$destination$googleWaypointsParam'
      '&mode=driving&key=${Constant.mapAPIKey}',
    );

    try {
      // Bounded: Confirm Booking waits for this route.
      final response = await http.get(url).timeout(const Duration(seconds: 10));
      if (isLatest != null && !isLatest()) return false;
      final data = json.decode(response.body);
      log("=======>$data");
      if (data['status'] == 'OK') {
        final route = data['routes'][0];
        final legs = route['legs'] as List;

        // Polyline
        final encodedPolyline = route['overview_polyline']['points'];
        final decodedPoints = PolylinePoints.decodePolyline(encodedPolyline);
        final coordinates = decodedPoints.map((e) => LatLng(e.latitude, e.longitude)).toList();

        addPolyLine(coordinates);

        // Distance & Duration
        num totalDistance = 0;
        num totalDuration = 0;
        for (var leg in legs) {
          totalDistance += leg['distance']['value']!; // meters
          totalDuration += leg['duration']['value']!; // seconds
        }

        // Convert distance to KM or Miles
        if (Constant.distanceType.toLowerCase() == "KM".toLowerCase()) {
          distance.value = totalDistance / 1000.0;
        } else {
          distance.value = totalDistance / 1609.34;
        }

        // Format duration
        final hours = totalDuration ~/ 3600;
        final minutes = ((totalDuration % 3600) / 60).round();
        duration.value = '${hours}h ${minutes}m';
        return true;
      } else {
        print('Google Directions API Error: ${data['status']}');
      }
    } catch (e) {
      print("Google route fetch error: $e");
    }
    return false;
  }

  /// The OSRM route through [points]. True when it was applied (distance,
  /// duration and the polyline set), false when there is none.
  ///
  /// [isLatest]: false once a newer route was asked for; its answer is then
  /// dropped.
  Future<bool> fetchRouteWithWaypoints(List<latlong.LatLng> points, {bool Function()? isLatest}) async {
    final coordinates = points.map((p) => '${p.longitude},${p.latitude}').join(';');
    final url = Uri.parse('https://router.project-osrm.org/route/v1/driving/$coordinates?overview=full&geometries=geojson');

    try {
      // Bounded: Confirm Booking waits for this route.
      final response = await http.get(url).timeout(const Duration(seconds: 10));
      if (isLatest != null && !isLatest()) return false;
      if (response.statusCode == 200) {
        final decoded = json.decode(response.body);
        final geometry = decoded['routes'][0]['geometry']['coordinates'] as List;
        final dist = decoded['routes'][0]['distance'];
        final dur = decoded['routes'][0]['duration'];

        routePoints.clear();
        routePoints.addAll(geometry.map((coord) => latlong.LatLng(coord[1], coord[0])));

        if (Constant.distanceType.toLowerCase() == "KM".toLowerCase()) {
          distance.value = dist / 1000.00;
        } else {
          distance.value = dist / 1609.34;
        }

        final hours = dur ~/ 3600;
        final minutes = ((dur % 3600) / 60).round();
        duration.value = '${hours}h ${minutes}m';

        // Zoom to fit polyline after drawing
        zoomToPolylineOSM();
        return true;
      } else {
        print("Failed to get route: ${response.body}");
      }
    } catch (e) {
      print("Route fetch error: $e");
    }
    return false;
  }

  void zoomToPolylineOSM() {
    if (routePoints.isEmpty) return;
    // LatLngBounds requires at least two points
    final bounds = flutterMap.LatLngBounds(routePoints.first, routePoints.first);
    for (final point in routePoints) {
      bounds.extend(point);
    }
    final center = bounds.center;
    // Calculate zoom level to fit all points
    double zoom = getBoundsZoomLevel(bounds);
    mapOsmController.move(center, zoom);
  }

  double getBoundsZoomLevel(flutterMap.LatLngBounds bounds) {
    // Simple heuristic: zoom out for larger bounds
    final latDiff = (bounds.northEast.latitude - bounds.southWest.latitude).abs();
    final lngDiff = (bounds.northEast.longitude - bounds.southWest.longitude).abs();
    double maxDiff = math.max(latDiff, lngDiff);
    if (maxDiff < 0.005) return 18.0;
    if (maxDiff < 0.01) return 16.0;
    if (maxDiff < 0.05) return 14.0;
    if (maxDiff < 0.1) return 12.0;
    if (maxDiff < 0.5) return 10.0;
    return 8.0;
  }

  void addPolyLine(List<LatLng> points) {
    final id = const PolylineId("poly");
    final polyline = Polyline(polylineId: id, color: AppThemeData.primary300, points: points, width: 6, geodesic: true);
    polyLines[id] = polyline;

    if (points.length >= 2) {
      // Zoom to fit all polyline points
      updateCameraLocationToFitPolyline(points, mapController);
    }
  }

  Future<void> updateCameraLocationToFitPolyline(List<LatLng> points, GoogleMapController? mapController) async {
    if (mapController == null || points.isEmpty) return;
    double minLat = points.first.latitude, maxLat = points.first.latitude;
    double minLng = points.first.longitude, maxLng = points.first.longitude;
    for (final p in points) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }
    final bounds = LatLngBounds(southwest: LatLng(minLat, minLng), northeast: LatLng(maxLat, maxLng));
    final cameraUpdate = CameraUpdate.newLatLngBounds(bounds, 50);
    await checkCameraLocation(cameraUpdate, mapController);
  }

  Future<void> animateToSource(double lat, double long) async {
    final hasBothCoords = departureLatLongOsm.value.latitude != 0.0 && destinationLatLongOsm.value.latitude != 0.0;

    if (hasBothCoords) {
      await calculateZoomLevel(source: departureLatLongOsm.value, destination: destinationLatLongOsm.value);
    } else {
      mapOsmController.move(latlong.LatLng(lat, long), 10);
    }
  }

  RxMap<PolylineId, Polyline> polyLines = <PolylineId, Polyline>{}.obs;

  Future<void> calculateZoomLevel({required latlong.LatLng source, required latlong.LatLng destination, double paddingFraction = 0.001}) async {
    final bounds = flutterMap.LatLngBounds.fromPoints([source, destination]);
    final screenSize = Size(Get.width, Get.height * 0.5);
    const double worldDimension = 256.0;
    const double maxZoom = 10.0;

    double latToRad(double lat) => math.log((1 + math.sin(lat * math.pi / 180)) / (1 - math.sin(lat * math.pi / 180))) / 2;

    double computeZoom(double screenPx, double worldPx, double fraction) => math.log(screenPx / worldPx / fraction) / math.ln2;

    final north = bounds.northEast.latitude;
    final south = bounds.southWest.latitude;
    final east = bounds.northEast.longitude;
    final west = bounds.southWest.longitude;

    final latDelta = (north - south).abs();
    final lngDelta = (east - west).abs();

    final center = bounds.center;

    if (latDelta < 1e-6 || lngDelta < 1e-6) {
      mapOsmController.move(center, maxZoom);
    } else {
      final latFraction = (latToRad(north) - latToRad(south)) / math.pi;
      final lngFraction = ((east - west + 360) % 360) / 360;

      final latZoom = computeZoom(screenSize.height, worldDimension, latFraction + paddingFraction);
      final lngZoom = computeZoom(screenSize.width, worldDimension, lngFraction + paddingFraction);

      final zoomLevel = math.min(latZoom, lngZoom).clamp(0.0, maxZoom);
      mapOsmController.move(center, zoomLevel);
    }
  }

  Future<void> updateCameraLocation(LatLng source, LatLng destination, GoogleMapController? mapController) async {
    if (mapController == null) return;

    final bounds = LatLngBounds(
      southwest: LatLng(math.min(source.latitude, destination.latitude), math.min(source.longitude, destination.longitude)),
      northeast: LatLng(math.max(source.latitude, destination.latitude), math.max(source.longitude, destination.longitude)),
    );

    final cameraUpdate = CameraUpdate.newLatLngBounds(bounds, 90);
    await checkCameraLocation(cameraUpdate, mapController);
  }

  Future<void> checkCameraLocation(CameraUpdate cameraUpdate, GoogleMapController mapController) async {
    await mapController.animateCamera(cameraUpdate);
    final l1 = await mapController.getVisibleRegion();
    final l2 = await mapController.getVisibleRegion();

    if (l1.southwest.latitude == -90 || l2.southwest.latitude == -90) {
      await checkCameraLocation(cameraUpdate, mapController);
    }
  }

  Future<void> setIcons() async {
    try {
      if (Constant.selectedMapType == 'osm') {
        departureIconOsm = Image.asset("assets/icons/pickup.png", width: 30, height: 30);
        destinationIconOsm = Image.asset("assets/icons/dropoff.png", width: 30, height: 30);
        taxiIconOsm = Image.asset("assets/icons/ic_taxi.png", width: 30, height: 30);
        stopIconOsm = Image.asset("assets/icons/location.png", width: 26, height: 26);
      } else {
        const config = ImageConfiguration(size: Size(48, 48));
        departureIcon = await BitmapDescriptor.fromAssetImage(config, "assets/icons/pickup.png");
        destinationIcon = await BitmapDescriptor.fromAssetImage(config, "assets/icons/dropoff.png");
        taxiIcon = await BitmapDescriptor.fromAssetImage(config, "assets/icons/ic_taxi.png");
        stopIcon = await BitmapDescriptor.fromAssetImage(config, "assets/icons/location.png");
      }
    } catch (e) {
      print('Error loading icons: $e');
    }
  }

  void clearMapDataIfLocationsRemoved() {
    final isSourceEmpty = departureLatLongOsm.value.latitude == 0.0 && departureLatLongOsm.value.longitude == 0.0;
    final isDestinationEmpty = destinationLatLongOsm.value.latitude == 0.0 && destinationLatLongOsm.value.longitude == 0.0;

    if (isSourceEmpty || isDestinationEmpty) {
      // Clear polylines
      polyLines.clear();

      // Clear OSM markers (if using OSM)
      osmMarker.clear();

      // Clear Google markers (if using Google Maps)
      markers.clear();

      // Clear route points (optional)
      routePoints.clear();

      // Reset distance and duration values
      distance.value = 0.0;
      duration.value = '';
    }
  }

  void removeSource() {
    // Clear departure location and related data
    departureLatLongOsm.value = latlong.LatLng(0.0, 0.0);
    departureLatLong.value = const LatLng(0.0, 0.0);
    sourceTextEditController.value.clear();

    // Remove marker
    if (Constant.selectedMapType == 'osm') {
      osmMarker.removeWhere((marker) => marker.point == departureLatLongOsm.value);
    } else {
      markers.removeWhere((marker) => marker.markerId.value == 'Departure');
    }

    // Clear polylines and route info if needed
    clearMapDataIfLocationsRemoved();
    update();
  }

  void removeDestination() {
    destinationLatLongOsm.value = latlong.LatLng(0.0, 0.0);
    destinationLatLong.value = const LatLng(0.0, 0.0);
    destinationTextEditController.value.clear();

    if (Constant.selectedMapType == 'osm') {
      osmMarker.removeWhere((marker) => marker.point == destinationLatLongOsm.value);
    } else {
      markers.removeWhere((marker) => marker.markerId.value == 'Destination');
    }

    clearMapDataIfLocationsRemoved();
    update();
  }

  Future<void> searchPlaceNameOSM() async {
    final url = Uri.parse('https://nominatim.openstreetmap.org/reverse?lat=${departureLatLongOsm.value.latitude}&lon=${departureLatLongOsm.value.longitude}&format=json');

    final response = await http.get(url, headers: {'User-Agent': 'FlutterMapApp/1.0 (menil.siddhiinfosoft@gmail.com)'});

    if (response.statusCode == 200) {
      log("response.body :: ${response.body}");
      Map<String, dynamic> data = json.decode(response.body);
      sourceTextEditController.value.text = data['display_name'] ?? '';
    }
  }

  Future<void> searchPlaceNameGoogle() async {
    final lat = departureLatLong.value.latitude;
    final lng = departureLatLong.value.longitude;

    final url = Uri.parse('https://maps.googleapis.com/maps/api/geocode/json?latlng=$lat,$lng&key=${Constant.mapAPIKey}');

    final response = await http.get(url);

    if (response.statusCode == 200) {
      final data = json.decode(response.body);
      if (data['status'] == 'OK') {
        final results = data['results'] as List;
        if (results.isNotEmpty) {
          final formattedAddress = results[0]['formatted_address'];
          sourceTextEditController.value.text = formattedAddress;
        }
      } else {
        log("Google API Error: ${data['status']}");
      }
    } else {
      log("HTTP Error: ${response.statusCode}");
    }
  }

  @override
  void dispose() {
    // TODO: implement dispose
    super.dispose();
  }

  Rx<WalletSettingModel> walletSettingModel = WalletSettingModel().obs;
  Rx<CodSettingModel> cashOnDeliverySettingModel = CodSettingModel().obs;
  Rx<PayFastModel> payFastModel = PayFastModel().obs;
  Rx<MercadoPagoModel> mercadoPagoModel = MercadoPagoModel().obs;
  Rx<PayPalModel> payPalModel = PayPalModel().obs;
  Rx<StripeModel> stripeModel = StripeModel().obs;
  Rx<FlutterWaveModel> flutterWaveModel = FlutterWaveModel().obs;
  Rx<PayStackModel> payStackModel = PayStackModel().obs;
  Rx<PaytmModel> paytmModel = PaytmModel().obs;
  Rx<RazorPayModel> razorPayModel = RazorPayModel().obs;

  Rx<MidTrans> midTransModel = MidTrans().obs;
  Rx<OrangeMoney> orangeMoneyModel = OrangeMoney().obs;
  Rx<Xendit> xenditModel = Xendit().obs;

  /// The hosted gateways' public settings (HostedGateways), by method name.
  final RxMap<String, HostedGatewaySettings> hostedSettings = <String, HostedGatewaySettings>{}.obs;

  /// Region deciding a ride's currency and payment methods (spec 18.5 /
  /// 18.7, contract Q4): the ride's own `regionId`, else the assigned
  /// driver's, else the region the pickup resolves to, else the customer's
  /// current region. Null = global figures (today's behaviour).
  @override
  String? get rideRegionId {
    final String? own = currentOrder.value.regionId;
    if (own != null && own.isNotEmpty) return own;
    final String? driverRegion = driverModel.value.regionId;
    if (driverRegion != null && driverRegion.isNotEmpty) return driverRegion;
    return RegionService.regionAt(pickupLatitude, pickupLongitude) ?? RegionService.customerRegionId;
  }

  @override
  bool get isChoosingRide => currentOrder.value.id == null;

  @override
  double get dropLatitude => Constant.selectedMapType == 'osm' ? destinationLatLongOsm.value.latitude : destinationLatLong.value.latitude;

  @override
  double get dropLongitude => Constant.selectedMapType == 'osm' ? destinationLatLongOsm.value.longitude : destinationLatLong.value.longitude;

  @override
  double get pickupLatitude => Constant.selectedMapType == 'osm' ? departureLatLongOsm.value.latitude : departureLatLong.value.latitude;

  @override
  double get pickupLongitude => Constant.selectedMapType == 'osm' ? departureLatLongOsm.value.longitude : departureLatLong.value.longitude;

  /// Fares shown / charged in the ride's region currency.
  CurrencyModel? get rideCurrency => RegionService.currencyForRecord(rideRegionId);

  /// Region the loaded payment methods were filtered for.
  String? _paymentRegionId;

  /// Re-filters the payment methods when the deciding region changed (e.g.
  /// once the driver is known), keeping the customer's current choice.
  Future<void> refreshPaymentRegion() async {
    final String? region = rideRegionId;
    if (region == _paymentRegionId) return;
    final String keep = selectedPaymentMethod.value;
    razorPay.clear();
    await getPaymentSettings(regionId: region);
    // Keep the customer's choice only if that method is still usable in the
    // new region; otherwise clear it so checkout asks again.
    if (keep.isNotEmpty && GatewayCharge.isUsable(keep, _paymentRegionId)) {
      selectedPaymentMethod.value = keep;
    } else if (!GatewayCharge.isUsable(selectedPaymentMethod.value, _paymentRegionId)) {
      selectedPaymentMethod.value = '';
    }
  }

  Future<void> getPaymentSettings({String? regionId}) async {
    _paymentRegionId = regionId;
    await FireStoreUtils.getPaymentSettingsData().then((value) {
      stripeModel.value = StripeModel.fromJson(RegionService.gatewaySettings(Preferences.stripeSettings, regionId));
      payPalModel.value = PayPalModel.fromJson(RegionService.gatewaySettings(Preferences.paypalSettings, regionId));
      payStackModel.value = PayStackModel.fromJson(RegionService.gatewaySettings(Preferences.payStack, regionId));
      mercadoPagoModel.value = MercadoPagoModel.fromJson(RegionService.gatewaySettings(Preferences.mercadoPago, regionId));
      flutterWaveModel.value = FlutterWaveModel.fromJson(RegionService.gatewaySettings(Preferences.flutterWave, regionId));
      paytmModel.value = PaytmModel.fromJson(RegionService.gatewaySettings(Preferences.paytmSettings, regionId));
      payFastModel.value = PayFastModel.fromJson(RegionService.gatewaySettings(Preferences.payFastSettings, regionId));
      razorPayModel.value = RazorPayModel.fromJson(RegionService.gatewaySettings(Preferences.razorpaySettings, regionId));
      midTransModel.value = MidTrans.fromJson(RegionService.gatewaySettings(Preferences.midTransSettings, regionId));
      orangeMoneyModel.value = OrangeMoney.fromJson(RegionService.gatewaySettings(Preferences.orangeMoneySettings, regionId));
      xenditModel.value = Xendit.fromJson(RegionService.gatewaySettings(Preferences.xenditSettings, regionId));
      walletSettingModel.value = WalletSettingModel.fromJson(RegionService.gatewaySettings(Preferences.walletSettings, regionId));
      cashOnDeliverySettingModel.value = CodSettingModel.fromJson(RegionService.gatewaySettings(Preferences.codSettings, regionId));
      // Offered only in their own country (RegionService.gatewaySettings).
      hostedSettings.assignAll({for (final g in HostedGateways.all) g.method: HostedGatewaySettings.fromJson(RegionService.gatewaySettings(g.prefsKey, regionId))});

      if (walletSettingModel.value.isEnabled == true) {
        selectedPaymentMethod.value = PaymentGateway.wallet.name;
      } else if (cashOnDeliverySettingModel.value.isEnabled == true) {
        selectedPaymentMethod.value = PaymentGateway.cod.name;
      } else if (stripeModel.value.isEnabled == true && GatewayCharge.canChargeIn(PaymentGateway.stripe.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.stripe.name;
      } else if (payPalModel.value.isEnabled == true && GatewayCharge.canChargeIn(PaymentGateway.paypal.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.paypal.name;
      } else if (payStackModel.value.isEnable == true && GatewayCharge.canChargeIn(PaymentGateway.payStack.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.payStack.name;
      } else if (mercadoPagoModel.value.isEnabled == true && GatewayCharge.canChargeIn(PaymentGateway.mercadoPago.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.mercadoPago.name;
      } else if (flutterWaveModel.value.isEnable == true && GatewayCharge.canChargeIn(PaymentGateway.flutterWave.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.flutterWave.name;
      } else if (payFastModel.value.isEnable == true && GatewayCharge.canChargeIn(PaymentGateway.payFast.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.payFast.name;
      } else if (razorPayModel.value.isEnabled == true && GatewayCharge.canChargeIn(PaymentGateway.razorpay.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.razorpay.name;
      } else if (midTransModel.value.enable == true && GatewayCharge.canChargeIn(PaymentGateway.midTrans.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.midTrans.name;
      } else if (orangeMoneyModel.value.enable == true && GatewayCharge.canChargeIn(PaymentGateway.orangeMoney.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.orangeMoney.name;
      } else if (xenditModel.value.enable == true && GatewayCharge.canChargeIn(PaymentGateway.xendit.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.xendit.name;
      } else if (hostedSettings[PaymentGateway.myCoolPay.name]?.enable == true && GatewayCharge.canChargeIn(PaymentGateway.myCoolPay.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.myCoolPay.name;
      } else if (hostedSettings[PaymentGateway.myPvit.name]?.enable == true && GatewayCharge.canChargeIn(PaymentGateway.myPvit.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.myPvit.name;
      } else if (hostedSettings[PaymentGateway.sebpayCm.name]?.enable == true && GatewayCharge.canChargeIn(PaymentGateway.sebpayCm.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.sebpayCm.name;
      } else if (hostedSettings[PaymentGateway.sebpayGn.name]?.enable == true && GatewayCharge.canChargeIn(PaymentGateway.sebpayGn.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.sebpayGn.name;
      } else if (hostedSettings[PaymentGateway.pispi.name]?.enable == true && GatewayCharge.canChargeIn(PaymentGateway.pispi.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.pispi.name;
      }
      Stripe.publishableKey = stripeModel.value.clientpublishableKey.toString();
      Stripe.merchantIdentifier = 'spideli Customer';
      // An invalid publishable key in the admin settings must not throw an
      // unhandled error when the checkout opens: Stripe stays unusable, the
      // other payment methods work.
      Stripe.instance.applySettings().catchError((Object e) => log('Stripe settings not applied: $e'));
      setRef();

      razorPay.on(Razorpay.EVENT_PAYMENT_SUCCESS, handlePaymentSuccess);
      razorPay.on(Razorpay.EVENT_EXTERNAL_WALLET, handleExternalWaller);
      razorPay.on(Razorpay.EVENT_PAYMENT_ERROR, handlePaymentError);
    });
  }

  /// What the gateways pay ([BookingPayment]).
  String get _paymentScope => BookingPayment.rideScope((_charged?.ride ?? currentOrder.value).id);

  /// The currency this checkout charges: the one its amounts are shown in,
  /// the ride's (GatewayCharge).
  String? get chargeCurrency => rideCurrency?.code;

  /// What [method] charges for [amount] here, or null after telling the
  /// customer why it cannot (the gateway is then not opened).
  GatewayCharge? gatewayCharge(String method, Object? amount) => GatewayCharge.start(method, amount, chargeCurrency);

  /// Razorpay: its order, in the charge's currency and smallest unit, then
  /// its checkout.
  Future<void> razorpayMakePayment({required String amount}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.razorpay.name, amount);
    if (charge == null) return;
    await BookingPayment.openGateway(_paymentScope, () async {
      final CreateRazorPayOrderModel? order = await RazorPayController().createOrderRazorPay(amount: charge.amountNum.toDouble(), razorpayModel: razorPayModel.value, currency: charge.currency).timeout(TransactionGuard.gatewayLimit);
      ShowToastDialog.closeLoader();
      if (order == null) {
        Get.back();
        ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
        return;
      }
      openCheckout(amount: amount, orderId: order.id);
    });
  }

  // Strip
  Future<void> stripeMakePayment({required String amount}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.stripe.name, amount);
    if (charge == null) return;
    await BookingPayment.openGateway(_paymentScope, () async {
      try {
        Map<String, dynamic>? paymentIntentData = await createStripeIntent(charge: charge);
        ShowToastDialog.closeLoader();
        if (paymentIntentData!.containsKey("error")) {
          Get.back();
          ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
        } else {
          await Stripe.instance.initPaymentSheet(
            paymentSheetParameters: SetupPaymentSheetParameters(
              paymentIntentClientSecret: paymentIntentData['client_secret'],
              allowsDelayedPaymentMethods: false,
              googlePay: PaymentSheetGooglePay(merchantCountryCode: 'US', testEnv: true, currencyCode: charge.currency),
              // Not custom flow: presentPaymentSheet() itself confirms (charges).
              customFlow: false,
              style: ThemeMode.system,
              appearance: PaymentSheetAppearance(colors: PaymentSheetAppearanceColors(primary: AppThemeData.primary300)),
              merchantDisplayName: 'GoRide',
            ),
          );
          displayStripePaymentSheet(amount: amount);
        }
      } catch (e, s) {
        log("$e \n$s");
        rethrow;
      }
    });
  }

  Future<void> displayStripePaymentSheet({required String amount}) async {
    try {
      MaintenanceMode.holdBriefly();
      await Stripe.instance.presentPaymentSheet().then((value) {
        ShowToastDialog.showToast("Payment successfully".tr);
        completeOrder();
      });
    } on StripeException catch (e) {
      var lo1 = jsonEncode(e);
      var lo2 = jsonDecode(lo1);
      StripePayFailedModel lom = StripePayFailedModel.fromJson(lo2);
      ShowToastDialog.showToast(lom.error.message);
    } catch (e) {
      log("stripe sheet: $e");
      TransactionGuard.show(e);
    }
  }

  Future createStripeIntent({required GatewayCharge charge}) async {
    try {
      Map<String, dynamic> body = {
        'amount': charge.units.toString(),
        'currency': charge.currency,
        'payment_method_types[]': 'card',
        "description": "Strip Payment",
        "shipping[name]": userModel.value.fullName(),
        "shipping[address][line1]": "510 Townsend St",
        "shipping[address][postal_code]": "98140",
        "shipping[address][city]": "San Francisco",
        "shipping[address][state]": "CA",
        "shipping[address][country]": "US",
      };
      var stripeSecret = stripeModel.value.stripeSecret;
      var response = await http.post(
        Uri.parse('https://api.stripe.com/v1/payment_intents'),
        body: body,
        headers: {'Authorization': 'Bearer $stripeSecret', 'Content-Type': 'application/x-www-form-urlencoded'},
      ).timeout(TransactionGuard.gatewayLimit);

      return jsonDecode(response.body);
    } catch (e) {
      log(e.toString());
      rethrow;
    }
  }

  //mercadoo
  Future<Null> mercadoPagoMakePayment({required BuildContext context, required String amount}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.mercadoPago.name, amount);
    if (charge == null) return null;
    await BookingPayment.openGateway(_paymentScope, () async {
      final headers = {'Authorization': 'Bearer ${mercadoPagoModel.value.accessToken}', 'Content-Type': 'application/json'};

      final body = jsonEncode({
        "items": [
          {
            "title": "Test",
            "description": "Test Payment",
            "quantity": 1,
            "currency_id": charge.currency,
            "unit_price": charge.amountNum,
          },
        ],
        "payer": {"email": userModel.value.email},
        "back_urls": {"failure": "${Constant.globalUrl}payment/failure", "pending": "${Constant.globalUrl}payment/pending", "success": "${Constant.globalUrl}payment/success"},
        "auto_return": "approved",
        // Automatically return after payment is approved
      });

      final response = await http.post(Uri.parse("https://api.mercadopago.com/checkout/preferences"), headers: headers, body: body).timeout(TransactionGuard.gatewayLimit);

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body);
        ShowToastDialog.closeLoader();
        Get.to(MercadoPagoScreen(initialURl: data['init_point']))!.then((value) {
          if (value == null) {
            // Not known: it may be paid.
            TransactionGuard.show(const UnconfirmedException());
          } else if (value == true) {
            ShowToastDialog.showToast("Payment Successful!!".tr);
            completeOrder();
          } else {
            ShowToastDialog.showToast("Payment UnSuccessful!!".tr);
          }
        });
      } else {
        ShowToastDialog.closeLoader();
        print('Error creating preference: ${response.body}');
        return;
      }
    });
  }

  //Paypal
  Future<void> paypalPaymentSheet(String amount, context) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.paypal.name, amount);
    if (charge == null) return;
    await BookingPayment.openGateway(_paymentScope, () async {
      ShowToastDialog.closeLoader();
      if (!context.mounted) return;
      MaintenanceMode.holdBriefly();
      Navigator.of(context).push(
        MaterialPageRoute(
          builder:
              (BuildContext context) => UsePaypal(
                sandboxMode: payPalModel.value.isLive == true ? false : true,
                clientId: payPalModel.value.paypalClient ?? '',
                secretKey: payPalModel.value.paypalSecret ?? '',
                returnURL: "com.parkme://paypalpay",
                cancelURL: "com.parkme://paypalpay",
                transactions: [
                  {
                    "amount": {
                      "total": charge.amount,
                      "currency": charge.currency,
                      "details": {"subtotal": charge.amount},
                    },
                  },
                ],
                note: "Contact us for any questions on your order.",
                onSuccess: (Map params) async {
                  unawaited(GatewayRequest.afterPage(completeOrder));
                  ShowToastDialog.showToast("Payment Successful!!".tr);
                },
                onError: (error) {
                  if (GatewayRequest.payPalUnanswered(error)) return;
                  Get.back();
                  ShowToastDialog.showToast("Payment UnSuccessful!!".tr);
                },
                onCancel: (params) {
                  Get.back();
                  ShowToastDialog.showToast("Payment UnSuccessful!!".tr);
                },
              ),
        ),
      );
    });
  }

  ///PayStack Payment Method
  Future<void> payStackPayment(String totalAmount) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.payStack.name, totalAmount);
    if (charge == null) return;
    await BookingPayment.openGateway(_paymentScope, () async {
      await PayStackURLGen.payStackURLGen(
        amount: charge.units.toString(),
        currency: charge.currency,
        secretKey: payStackModel.value.secretKey.toString(),
        userModel: userModel.value,
      ).timeout(TransactionGuard.gatewayLimit).then((value) async {
        if (value != null) {
          PayStackUrlModel payStackModel0 = value;
          ShowToastDialog.closeLoader();
          Get.to(
            PayStackScreen(
              secretKey: payStackModel.value.secretKey.toString(),
              callBackUrl: payStackModel.value.callbackURL.toString(),
              initialURl: payStackModel0.data.authorizationUrl,
              amount: totalAmount,
              reference: payStackModel0.data.reference,
            ),
          )!.then((value) {
            if (value == null) {
              // Not known: it may be paid.
              TransactionGuard.show(const UnconfirmedException());
            } else if (value == true) {
              ShowToastDialog.showToast("Payment Successful!!".tr);
              completeOrder();
            } else {
              ShowToastDialog.showToast("Payment UnSuccessful!!".tr);
            }
          });
        } else {
          ShowToastDialog.closeLoader();
          ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
        }
      });
    });
  }

  //flutter wave Payment Method
  Future<Null> flutterWaveInitiatePayment({required BuildContext context, required String amount}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.flutterWave.name, amount);
    if (charge == null) return null;
    await BookingPayment.openGateway(_paymentScope, () async {
      final url = Uri.parse('https://api.flutterwave.com/v3/payments');
      final headers = {'Authorization': 'Bearer ${flutterWaveModel.value.secretKey}', 'Content-Type': 'application/json'};

      final body = jsonEncode({
        "tx_ref": _ref,
        "amount": charge.amount,
        "currency": charge.currency,
        "redirect_url": "${Constant.globalUrl}payment/success",
        "payment_options": "ussd, card, barter, payattitude",
        "customer": {
          "email": userModel.value.email.toString(),
          "phonenumber": userModel.value.phoneNumber, // Add a real phone number
          "name": userModel.value.fullName(), // Add a real customer name
        },
        "customizations": {"title": "Payment for Services", "description": "Payment for XYZ services"},
      });

      final response = await http.post(url, headers: headers, body: body).timeout(TransactionGuard.gatewayLimit);

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        ShowToastDialog.closeLoader();
        Get.to(MercadoPagoScreen(initialURl: data['data']['link']))!.then((value) {
          if (value == null) {
            // Not known: it may be paid.
            TransactionGuard.show(const UnconfirmedException());
          } else if (value == true) {
            ShowToastDialog.showToast("Payment Successful!!".tr);
            completeOrder();
          } else {
            ShowToastDialog.showToast("Payment UnSuccessful!!".tr);
          }
        });
      } else {
        ShowToastDialog.closeLoader();
        print('Payment initialization failed: ${response.body}');
        return;
      }
    });
  }

  String? _ref;

  void setRef() {
    maths.Random numRef = maths.Random();
    int year = DateTime.now().year;
    int refNumber = numRef.nextInt(20000);
    if (Platform.isAndroid) {
      _ref = "AndroidRef$year$refNumber";
    } else if (Platform.isIOS) {
      _ref = "IOSRef$year$refNumber";
    }
  }

  // payFast
  Future<void> payFastPayment({required BuildContext context, required String amount}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.payFast.name, amount);
    if (charge == null) return;
    await BookingPayment.openGateway(_paymentScope, () async {
      final String html = await PayStackURLGen.getPayHTML(payFastSettingData: payFastModel.value, amount: charge.amount, userModel: userModel.value).timeout(TransactionGuard.gatewayLimit);
      ShowToastDialog.closeLoader();
      Get.to(PayFastScreen(htmlData: html, payFastSettingData: payFastModel.value))!.then((isDone) {
        if (isDone == null) {
          // Not known: it may be paid.
          TransactionGuard.show(const UnconfirmedException());
        } else if (isDone == true) {
          Get.back();
          ShowToastDialog.showToast("Payment successfully".tr);
          completeOrder();
        } else if (isDone == false) {
          Get.back();
          ShowToastDialog.showToast("Payment Failed".tr);
        }
      });
    });
  }

  ///Paytm payment function
  Future<void> getPaytmCheckSum(context, {required double amount}) async {
    // final String orderId = DateTime.now().millisecondsSinceEpoch.toString();
    // String getChecksum = "${Constant.globalUrl}payments/getpaytmchecksum";
    //
    // final response = await http.post(
    //   Uri.parse(getChecksum),
    //   headers: {},
    //   body: {"mid": paytmModel.value.paytmMID.toString(), "order_id": orderId, "key_secret": paytmModel.value.pAYTMMERCHANTKEY.toString()},
    // );
    //
    // final data = jsonDecode(response.body);
    // await verifyCheckSum(checkSum: data["code"], amount: amount, orderId: orderId).then((value) {
    //   initiatePayment(amount: amount, orderId: orderId).then((value) {
    //     String callback = "";
    //     if (paytmModel.value.isSandboxEnabled == true) {
    //       callback = "${callback}https://securegw-stage.paytm.in/theia/paytmCallback?ORDER_ID=$orderId";
    //     } else {
    //       callback = "${callback}https://securegw.paytm.in/theia/paytmCallback?ORDER_ID=$orderId";
    //     }
    //
    //     GetPaymentTxtTokenModel result = value;
    //     startTransaction(context, txnTokenBy: result.body.txnToken, orderId: orderId, amount: amount, callBackURL: callback, isStaging: paytmModel.value.isSandboxEnabled);
    //   });
    // });
  }

  Future<void> startTransaction(context, {required String txnTokenBy, required orderId, required double amount, required callBackURL, required isStaging}) async {
    // try {
    //   var response = AllInOneSdk.startTransaction(
    //     paytmModel.value.paytmMID.toString(),
    //     orderId,
    //     amount.toString(),
    //     txnTokenBy,
    //     callBackURL,
    //     isStaging,
    //     true,
    //     true,
    //   );
    //
    //   response.then((value) {
    //     if (value!["RESPMSG"] == "Txn Success") {
    //       print("txt done!!");
    //       ShowToastDialog.showToast("Payment Successful!!");
    //       completeOrder();
    //     }
    //   }).catchError((onError) {
    //     if (onError is PlatformException) {
    //       Get.back();
    //
    //       ShowToastDialog.showToast(onError.message.toString());
    //     } else {
    //       log("======>>2");
    //       Get.back();
    //       ShowToastDialog.showToast(onError.message.toString());
    //     }
    //   });
    // } catch (err) {
    //   Get.back();
    //   ShowToastDialog.showToast(err.toString());
    // }
  }

  Future verifyCheckSum({required String checkSum, required double amount, required orderId}) async {
    String getChecksum = "${Constant.globalUrl}payments/validatechecksum";
    final response = await http.post(
      Uri.parse(getChecksum),
      headers: {},
      body: {"mid": paytmModel.value.paytmMID.toString(), "order_id": orderId, "key_secret": paytmModel.value.pAYTMMERCHANTKEY.toString(), "checksum_value": checkSum},
    ).timeout(TransactionGuard.gatewayLimit);
    final data = jsonDecode(response.body);
    return data['status'];
  }

  Future<GetPaymentTxtTokenModel> initiatePayment({required double amount, required orderId}) async {
    String initiateURL = "${Constant.globalUrl}payments/initiatepaytmpayment";
    String callback = "";
    if (paytmModel.value.isSandboxEnabled == true) {
      callback = "${callback}https://securegw-stage.paytm.in/theia/paytmCallback?ORDER_ID=$orderId";
    } else {
      callback = "${callback}https://securegw.paytm.in/theia/paytmCallback?ORDER_ID=$orderId";
    }
    final response = await http.post(
      Uri.parse(initiateURL),
      headers: {},
      body: {
        "mid": paytmModel.value.paytmMID,
        "order_id": orderId,
        "key_secret": paytmModel.value.pAYTMMERCHANTKEY,
        "amount": amount.toString(),
        "currency": "INR",
        "callback_url": callback,
        "custId": FireStoreUtils.getCurrentUid(),
        "issandbox": paytmModel.value.isSandboxEnabled == true ? "1" : "2",
      },
    ).timeout(TransactionGuard.gatewayLimit);
    final data = jsonDecode(response.body);
    if (data["body"]["txnToken"] == null || data["body"]["txnToken"].toString().isEmpty) {
      Get.back();
      ShowToastDialog.showToast("something went wrong, please contact admin.".tr);
    }
    return GetPaymentTxtTokenModel.fromJson(data);
  }

  ///RazorPay payment function
  final Razorpay razorPay = Razorpay();

  void openCheckout({required amount, required orderId}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.razorpay.name, amount);
    if (charge == null) return;
    var options = {
      'key': razorPayModel.value.razorpayKey,
      'amount': charge.units,
      'name': 'spideli',
      'order_id': orderId,
      "currency": charge.currency,
      'description': 'wallet Topup',
      'retry': {'enabled': true, 'max_count': 1},
      'send_sms_hash': true,
      'prefill': {'contact': userModel.value.phoneNumber, 'email': userModel.value.email},
      'external': {
        'wallets': ['paytm'],
      },
    };

    try {
      MaintenanceMode.holdBriefly();
      razorPay.open(options);
    } catch (e) {
      debugPrint('Error: $e');
    }
  }

  void handlePaymentSuccess(PaymentSuccessResponse response) {
    Get.back();
    ShowToastDialog.showToast("Payment Successful!!".tr);
    completeOrder();
  }

  void handleExternalWaller(ExternalWalletResponse response) {
    Get.back();
    ShowToastDialog.showToast(ExternalWallet.processingMessage(response.walletName));
  }

  void handlePaymentError(PaymentFailureResponse response) {
    Get.back();
    ShowToastDialog.showToast("Payment Failed!!".tr);
  }

  bool isCurrentDateInRange(DateTime startDate, DateTime endDate) {
    final currentDate = DateTime.now();
    return currentDate.isAfter(startDate) && currentDate.isBefore(endDate);
  }

  //Midtrans payment
  Future<void> midtransMakePayment({required String amount, required BuildContext context}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.midTrans.name, amount);
    if (charge == null) return;
    await BookingPayment.openGateway(_paymentScope, () async {
      await createPaymentLink(amount: charge.units).then((url) {
        ShowToastDialog.closeLoader();
        if (url != '') {
          Get.to(() => MidtransScreen(initialURl: url))!.then((value) {
            if (value == null) {
              // Not known: it may be paid.
              TransactionGuard.show(const UnconfirmedException());
            } else if (value == true) {
              ShowToastDialog.showToast("Payment Successful!!".tr);
              completeOrder();
            } else {
              ShowToastDialog.showToast("Payment Unsuccessful!!".tr);
            }
          });
        }
      });
    });
  }

  Future<String> createPaymentLink({required dynamic amount}) async {
    var ordersId = const Uuid().v1();
    final url = Uri.parse(midTransModel.value.isSandbox! ? 'https://api.sandbox.midtrans.com/v1/payment-links' : 'https://api.midtrans.com/v1/payment-links');

    final response = await http.post(
      url,
      headers: {'Accept': 'application/json', 'Content-Type': 'application/json', 'Authorization': generateBasicAuthHeader(midTransModel.value.serverKey!)},
      body: jsonEncode({
        'transaction_details': {'order_id': ordersId, 'gross_amount': double.parse(amount.toString()).toInt()},
        'usage_limit': 2,
        "callbacks": {"finish": "https://www.google.com?merchant_order_id=$ordersId"},
      }),
    ).timeout(TransactionGuard.gatewayLimit);

    if (response.statusCode == 200 || response.statusCode == 201) {
      final responseData = jsonDecode(response.body);
      return responseData['payment_url'];
    } else {
      ShowToastDialog.showToast("something went wrong, please contact admin.".tr);
      return '';
    }
  }

  String generateBasicAuthHeader(String apiKey) {
    String credentials = '$apiKey:';
    String base64Encoded = base64Encode(utf8.encode(credentials));
    return 'Basic $base64Encoded';
  }

  //Orangepay payment
  static String accessToken = '';
  static String payToken = '';
  static String orderId = '';
  static String amount = '';

  Future<void> orangeMakePayment({required String amount, required BuildContext context}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.orangeMoney.name, amount);
    if (charge == null) return;
    await BookingPayment.openGateway(_paymentScope, () async {
      reset();
      var id = const Uuid().v4();
      var paymentURL = await fetchToken(context: context, orderId: id, amount: charge.amount, currency: charge.currency);
      ShowToastDialog.closeLoader();
      if (paymentURL.toString() != '') {
        Get.to(() => OrangeMoneyScreen(initialURl: paymentURL, accessToken: accessToken, amount: charge.amount, orangePay: orangeMoneyModel.value, orderId: orderId, payToken: payToken))!.then((value) {
          if (value == null) {
            // Not known: it may be paid.
            TransactionGuard.show(const UnconfirmedException());
          } else if (value == true) {
            ShowToastDialog.showToast("Payment Successful!!".tr);
            completeOrder();
            ();
          }
        });
      } else {
        ShowToastDialog.showToast("Payment Unsuccessful!!".tr);
      }
    });
  }

  Future fetchToken({required String orderId, required String currency, required BuildContext context, required String amount}) async {
    String apiUrl = 'https://api.orange.com/oauth/v3/token';
    Map<String, String> requestBody = {'grant_type': 'client_credentials'};

    var response = await http.post(
      Uri.parse(apiUrl),
      headers: <String, String>{'Authorization': "Basic ${orangeMoneyModel.value.auth!}", 'Content-Type': 'application/x-www-form-urlencoded', 'Accept': 'application/json'},
      body: requestBody,
    ).timeout(TransactionGuard.gatewayLimit);

    // Handle the response

    if (response.statusCode == 200) {
      Map<String, dynamic> responseData = jsonDecode(response.body);

      accessToken = responseData['access_token'];
      // ignore: use_build_context_synchronously
      return await webpayment(context: context, amountData: amount, currency: currency, orderIdData: orderId);
    } else {
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      return '';
    }
  }

  Future webpayment({required String orderIdData, required BuildContext context, required String currency, required String amountData}) async {
    orderId = orderIdData;
    amount = amountData;
    String apiUrl = orangeMoneyModel.value.isSandbox! == true ? 'https://api.orange.com/orange-money-webpay/dev/v1/webpayment' : 'https://api.orange.com/orange-money-webpay/cm/v1/webpayment';
    Map<String, String> requestBody = {
      "merchant_key": orangeMoneyModel.value.merchantKey ?? '',
      "currency": orangeMoneyModel.value.isSandbox == true ? "OUV" : currency,
      "order_id": orderId,
      "amount": amount,
      "reference": 'Y-Note Test',
      "lang": "en",
      "return_url": orangeMoneyModel.value.returnUrl!.toString(),
      "cancel_url": orangeMoneyModel.value.cancelUrl!.toString(),
      "notif_url": orangeMoneyModel.value.notifUrl!.toString(),
    };

    var response = await http.post(
      Uri.parse(apiUrl),
      headers: <String, String>{'Authorization': 'Bearer $accessToken', 'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: json.encode(requestBody),
    ).timeout(TransactionGuard.gatewayLimit);

    // Handle the response
    if (response.statusCode == 201) {
      Map<String, dynamic> responseData = jsonDecode(response.body);
      if (responseData['message'] == 'OK') {
        payToken = responseData['pay_token'];
        return responseData['payment_url'];
      } else {
        return '';
      }
    } else {
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      return '';
    }
  }

  static void reset() {
    accessToken = '';
    payToken = '';
    orderId = '';
    amount = '';
  }

  //XenditPayment
  Future<void> xenditPayment(context, amount) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.xendit.name, amount);
    if (charge == null) return;
    await BookingPayment.openGateway(_paymentScope, () async {
      await createXenditInvoice(amount: charge.amountNum, currency: charge.currency).then((model) {
        ShowToastDialog.closeLoader();
        if (model.id != null) {
          Get.to(() => XenditScreen(initialURl: model.invoiceUrl ?? '', transId: model.id ?? '', apiKey: xenditModel.value.apiKey!.toString()))!.then((value) {
            if (value == null) {
              // Not known: it may be paid.
              TransactionGuard.show(const UnconfirmedException());
            } else if (value == true) {
              ShowToastDialog.showToast("Payment Successful!!".tr);
              completeOrder();
              ();
            } else {
              ShowToastDialog.showToast("Payment Unsuccessful!!".tr);
            }
          });
        }
      });
    });
  }

  /// MyCoolPay, MyPVIT, Sebpay: opened and confirmed by the server
  /// (HostedGatewayCheckout), which has already told the customer about any
  /// outcome but paid. Pay Now has kept what it charges ([startPayment]).
  Future<void> hostedGatewayPayment({required String amount}) async {
    final String method = selectedPaymentMethod.value;
    final GatewayCharge? charge = gatewayCharge(method, amount);
    if (charge == null) return;
    if (!await BookingPayment.ready(_paymentScope)) return;
    final HostedCheckoutOutcome outcome = await HostedGatewayCheckout.pay(
      method: method,
      charge: charge,
      regionId: rideRegionId,
      purpose: 'ride',
      refId: _charged?.ride.id ?? currentOrder.value.id,
      name: userModel.value.fullName(),
      phone: userModel.value.phoneNumber,
      email: userModel.value.email,
    );
    if (outcome.paid) await completeOrder();
  }

  Future<XenditModel> createXenditInvoice({required dynamic amount, required String currency}) async {
    const url = 'https://api.xendit.co/v2/invoices';
    var headers = {
      'Content-Type': 'application/json',
      'Authorization': generateBasicAuthHeader(xenditModel.value.apiKey!.toString()),
      // 'Cookie': '__cf_bm=yERkrx3xDITyFGiou0bbKY1bi7xEwovHNwxV1vCNbVc-1724155511-1.0.1.1-jekyYQmPCwY6vIJ524K0V6_CEw6O.dAwOmQnHtwmaXO_MfTrdnmZMka0KZvjukQgXu5B.K_6FJm47SGOPeWviQ',
    };

    final body = jsonEncode({
      'external_id': const Uuid().v1(),
      'amount': amount,
      'payer_email': 'customer@domain.com',
      'description': 'Test - VA Successful invoice payment',
      'currency': currency,
    });

    try {
      final response = await http.post(Uri.parse(url), headers: headers, body: body).timeout(TransactionGuard.gatewayLimit);

      if (response.statusCode == 200 || response.statusCode == 201) {
        XenditModel model = XenditModel.fromJson(jsonDecode(response.body));
        return model;
      } else {
        return XenditModel();
      }
    } on FormatException {
      return XenditModel();
    }
  }
}
