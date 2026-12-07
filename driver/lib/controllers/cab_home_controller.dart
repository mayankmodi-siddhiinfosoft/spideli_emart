import 'dart:async';
import 'dart:convert';
import 'dart:developer';

import 'package:driver/utils/cab_final_fare.dart';
import 'package:driver/utils/cab_ride_bill.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:driver/app/wallet_screen/payment_list_screen.dart';
import 'package:driver/constant/collection_name.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/models/cab_order_model.dart';
import 'package:driver/models/section_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/models/wallet_transaction_model.dart';
import 'package:driver/services/assigned_delivery_orders.dart';
import 'package:driver/services/audio_player_service.dart';
import 'package:driver/services/dispatch_navigation.dart';
import 'package:driver/services/dispatch_offer_rules.dart';
import 'package:driver/services/dispatch_offer_service.dart';
import 'package:driver/services/order_settlement.dart';
import 'package:driver/services/wallet_once.dart';
import 'package:driver/themes/app_them_data.dart';
import 'package:driver/services/driver_document_status_service.dart';
import 'package:driver/utils/document_verification.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/region_service.dart';
import 'package:driver/utils/transaction_guard.dart';
import 'package:driver/widget/cancel_reason_sheet.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart' as flutterMap;
import 'package:flutter_polyline_points/flutter_polyline_points.dart';
import 'package:geolocator/geolocator.dart';
import 'package:get/get.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart' as location;

class CabHomeController extends GetxController {
  RxBool isLoading = true.obs;
  flutterMap.MapController osmMapController = flutterMap.MapController();
  RxList<flutterMap.Marker> osmMarkers = <flutterMap.Marker>[].obs;

  /// Default driver icon loaded from local asset — shown when no section icon is available.
  BitmapDescriptor? _defaultDriverIcon;

  /// Cached section-specific icon so we don't re-download on every GPS update.
  String? _cachedIconUrl;
  BitmapDescriptor? _cachedSectionIcon;

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _driverSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _orderDocSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _orderQuerySub;

  /// The company owner's user document (wallet warning, owner-wallet check
  /// on Accept). It was never cancelled and outlived this controller.
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _ownerSub;

  /// True while the shared alert sound rings for the ride request on THIS
  /// screen. The player is shared with the delivery module, and
  /// [changeData] (run on every user snapshot) stopped it whenever no ride
  /// request was showing, silencing a delivery offer ringing meanwhile.
  bool _ringing = false;

  Future<void> _stopAlert() {
    _ringing = false;
    return AudioPlayerService.playSound(false);
  }

  @override
  void onInit() {
    getData();
    // The money of rides ended without signal: now, and when it is back.
    _resumeCredits();
    NetworkMonitor.offline.addListener(_resumeCredits);
    super.onInit();
  }

  /// Live statuses of every id in `inProgressOrderID`, so the ride on screen
  /// is the first one this driver can actually work — not simply
  /// `inProgressOrderID.first`. That array is shared with delivery (the
  /// assignment watcher adopts both into it) and can hold a finished,
  /// reassigned or `Driver Rejected` ride; any of those in first place hid
  /// the ride that was really assigned.
  late final OrdersByIdWatch<CabOrderModel> _ridesWatch = OrdersByIdWatch<CabOrderModel>(
    collection: CollectionName.ridesBooking,
    parse: CabOrderModel.fromJson,
    idOf: (ride) => ride.id,
    onChange: (rides, fromServer) {
      _rides = rides;
      getCurrentOrder();
    },
  );
  Map<String, CabOrderModel> _rides = const {};

  /// The ride id [_orderDocSub] is listening to; re-subscribed only when it
  /// changes (it used to be cancelled and re-opened on every user snapshot,
  /// with awaits in between, so two snapshots could leave an old listener
  /// running that kept writing an earlier ride into [currentOrder]).
  String? _listeningRideId;

  static const List<String> _finishedRideStatuses = [
    Constant.orderCompleted,
    Constant.orderCancelled,
    Constant.orderRejected,
    Constant.driverRejected,
  ];

  bool _rideIsMine(CabOrderModel ride) {
    if (_finishedRideStatuses.contains(ride.status)) return false;
    final String driverId = (ride.driverId ?? '').toString().trim();
    return driverId.isEmpty || driverId == driverModel.value.id;
  }

  /// Verified documents (or auto-verify) and online: the only state in which
  /// a NEW ride request is surfaced, rung or accepted. A ride assigned to
  /// this driver is never gated by it.
  bool get canTakeNewWork {
    final UserModel me = driverModel.value;
    final bool verified = !DocumentVerification.isPending(me);
    return verified && me.isActive == true;
  }

  /// A ride that names this driver, or that `inProgressOrderID` holds:
  /// assigned work, not an offer.
  bool isAssignedToMe(CabOrderModel ride) {
    final String? uid = driverModel.value.id;
    final String driverId = (ride.driverId ?? '').toString().trim();
    if (uid != null && driverId.isNotEmpty && driverId == uid) return true;
    return ride.id != null && (driverModel.value.inProgressOrderID ?? const []).contains(ride.id);
  }

  /// Statuses in which a ride on this screen waits for the driver's Accept /
  /// Reject. `Order Accepted` is the admin panel's hand assignment (adopted
  /// by DriverAssignmentWatcher): the driver has not accepted it yet - this
  /// app's accept always writes `Driver Accepted` - so it is a request, never
  /// a trip under way.
  static const List<String> _pendingRideStatuses = [Constant.driverPending, Constant.orderPlaced, Constant.orderAccepted];

  bool _isPending(CabOrderModel ride) => _pendingRideStatuses.contains(ride.status);

  /// A pending ride this driver may be shown with Accept / Reject: one
  /// assigned to them, or a new request while [canTakeNewWork].
  bool _offerable(CabOrderModel ride) => isAssignedToMe(ride) || canTakeNewWork;

  /// The accept / reject card. Reads [currentOrder] and [driverModel]
  /// synchronously, so it can drive an Obx.
  bool get showRequestSheet {
    final CabOrderModel order = currentOrder.value;
    return order.id != null && _isPending(order) && _offerable(order);
  }

  void _listenToRide(String id) {
    if (_listeningRideId == id && _orderDocSub != null) return;
    _orderDocSub?.cancel();
    _orderQuerySub?.cancel();
    _orderQuerySub = null;
    _listeningRideId = id;
    _orderDocSub = FireStoreUtils.fireStore.collection(CollectionName.ridesBooking).doc(id).snapshots().listen((docSnap) => _handleOrderDoc(docSnap, id));
  }

  void _stopRide() {
    _orderDocSub?.cancel();
    _orderQuerySub?.cancel();
    _orderDocSub = null;
    _orderQuerySub = null;
    _listeningRideId = null;
  }

  /// Drops one finished / reassigned ride from `inProgressOrderID` — and
  /// nothing else. This used to write `inProgressOrderID = []` with the whole
  /// user document, which also wiped delivery orders held in the same array.
  Future<void> _releaseRide(String id, {bool clearRequest = false}) async {
    final String? uid = driverModel.value.id;
    driverModel.value.inProgressOrderID?.remove(id);
    if (uid == null) return;
    final bool request = clearRequest && driverModel.value.orderCabRequestData?.id == id;
    if (request) driverModel.value.orderCabRequestData = null;
    await FireStoreUtils.updateUserFields(uid, {
      'inProgressOrderID': FieldValue.arrayRemove([id]),
      if (request) 'ordercabRequestData': FieldValue.delete(),
    });
  }

  @override
  void onClose() {
    NetworkMonitor.offline.removeListener(_resumeCredits);
    _driverSub?.cancel();
    _ownerSub?.cancel();
    _orderDocSub?.cancel();
    _orderQuerySub?.cancel();
    _ridesWatch.cancel();
    super.onClose();
  }

  SectionModel? get _activeSectionModel {
    final sid = (currentOrder.value.sectionId?.isNotEmpty == true)
        ? currentOrder.value.sectionId
        : (driverModel.value.orderCabRequestData?.sectionId?.isNotEmpty == true)
            ? driverModel.value.orderCabRequestData!.sectionId
            : driverModel.value.sectionIds?.isNotEmpty == true
                ? driverModel.value.sectionIds!.first
                : null;
    return Constant.sectionModelFor(sid);
  }

  Future<void> getData() async {
    _subscribeDriver();
    _initDeviceLocation();
    _loadDefaultIcon();
    isLoading.value = false;
  }

  Future<void> _loadDefaultIcon() async {
    _defaultDriverIcon = await _bitmapDescriptorFromAsset('assets/images/ic_cab.png', width: 120);
  }

  /// Returns the driver icon for Google Maps.
  /// Uses the active section's network icon if available (cached), otherwise the default asset icon.
  Future<BitmapDescriptor> _getDriverIcon() async {
    final iconUrl = _activeSectionModel?.markerIcon;
    if (iconUrl != null && iconUrl.isNotEmpty) {
      if (iconUrl != _cachedIconUrl || _cachedSectionIcon == null) {
        _cachedIconUrl = iconUrl;
        _cachedSectionIcon = await _bitmapDescriptorFromUrl(iconUrl, width: 120);
      }
      return _cachedSectionIcon!;
    }
    return _defaultDriverIcon ?? BitmapDescriptor.defaultMarker;
  }

  /// Returns the driver marker child widget for OSM.
  /// Shows asset icon immediately; section network icon only when a valid URL exists.
  Widget _driverMarkerWidget() {
    final iconUrl = _activeSectionModel?.markerIcon;
    if (iconUrl != null && iconUrl.isNotEmpty) {
      return CachedNetworkImage(
        imageUrl: iconUrl,
        width: 45,
        height: 45,
        fit: BoxFit.contain,
        placeholder: (_, __) => Image.asset('assets/images/ic_cab.png', width: 45, height: 45),
        errorWidget: (_, __, ___) => Image.asset('assets/images/ic_cab.png', width: 45, height: 45),
      );
    }
    return Image.asset('assets/images/ic_cab.png', width: 45, height: 45);
  }

  /// Fetches device GPS immediately — works offline.
  Future<void> _initDeviceLocation() async {
    try {
      double lat = 0.0, lng = 0.0;

      final cached = Constant.locationDataFinal;
      if (cached != null && cached.latitude != 0) {
        lat = cached.latitude;
        lng = cached.longitude;
      } else {
        final pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
        );
        lat = pos.latitude;
        lng = pos.longitude;
      }

      current.value = location.LatLng(lat, lng);

      try {
        osmMapController.move(location.LatLng(lat, lng), 16);
      } catch (_) {}

      try {
        mapController?.animateCamera(
          CameraUpdate.newCameraPosition(
            CameraPosition(target: LatLng(lat, lng), zoom: 16),
          ),
        );
      } catch (_) {}
    } catch (e) {
      log('CabHomeController._initDeviceLocation error: $e');
    }
  }

  Rx<CabOrderModel> currentOrder = CabOrderModel().obs;
  Rx<UserModel> driverModel = UserModel().obs;
  Rx<UserModel> ownerModel = UserModel().obs;

  /// The ride's id is on the driver's record as a request: a dispatch offer
  /// (`orderRequestData`), the legacy `ordercabRequestData`, or a pending
  /// ride an older build adopted into `inProgressOrderID`.
  bool _heldAsRequest(String rideId) {
    final UserModel me = driverModel.value;
    return [...?me.orderRequestData, ...?me.inProgressOrderID].any((id) => id.toString() == rideId) || me.orderCabRequestData?.id == rideId;
  }

  /// Accepts the ride on screen through the shared dispatch service (D2): a
  /// transaction re-checks the live ride (still pending for this driver, or
  /// an unassigned legacy request they hold) and writes the known fields only
  /// — `Driver Accepted`, `driverId` / `driverID` / `driver`, the driver's
  /// region when the ride has none — then the driver's record field-level
  /// (`inProgressOrderID` arrayUnion, `orderRequestData` arrayRemove, the
  /// legacy request cleared). The whole ride used to be written back from
  /// this screen's copy with no check, which could accept a ride already
  /// cancelled or re-dispatched and overwrote `rejectedByDrivers`.
  Future<void> acceptOrder() async {
    final CabOrderModel accepted = currentOrder.value;
    final String? id = accepted.id;
    final String? uid = driverModel.value.id;
    if (id == null || uid == null) return;
    // A new request needs a verified driver who is online; a ride already
    // assigned to this driver is always accepted. A company driver's status
    // is computed from its documents, read now.
    await DriverDocumentStatusService.refresh(driverModel.value);
    if (!_offerable(accepted)) {
      final bool verified = !DocumentVerification.isPending(driverModel.value);
      ShowToastDialog.showToast(verified
          ? "Go online to get requests".tr
          : "Document verification is pending. Please proceed to set up your document verification.".tr);
      return;
    }
    try {
      await _stopAlert();
      ShowToastDialog.showLoader("Please wait".tr);
      final DispatchResult result = await DispatchOfferService.accept(DispatchKind.cab, id, driverModel.value, heldAsRequest: _heldAsRequest(id));
      ShowToastDialog.closeLoader();
      switch (result.answer) {
        case OfferAnswer.done:
        case OfferAnswer.held:
          // The ride's own listener shows the trip.
          break;
        case OfferAnswer.gone:
          ShowToastDialog.showToast("This order is no longer available.".tr);
          if (currentOrder.value.id == id) {
            _stopRide();
            currentOrder.value = CabOrderModel();
            await clearMap();
          }
        case OfferAnswer.blocked:
        case OfferAnswer.failed:
          ShowToastDialog.showToast((result.message ?? "Something went wrong. Please try again.").tr);
      }
    } catch (e, s) {
      ShowToastDialog.closeLoader();
      debugPrint("Error in acceptOrder: $e");
      debugPrintStack(stackTrace: s);
      ShowToastDialog.showToast("Something went wrong. Please try again.".tr);
    }
  }

  /// Driver rejects a pending ride request. A reason is mandatory (spec 9.1);
  /// [reason] is null only for the automatic out-of-region decline, which
  /// passes the declined request as [ride] and is [silent].
  ///
  /// Through the shared dispatch service (D2): a transaction re-checks that
  /// the ride is still pending for this driver (a cancelled or re-assigned
  /// ride is never sent back to dispatch), then writes `Driver Rejected`,
  /// this driver in `rejectedByDrivers`, `driverId` and `driverID` null and,
  /// for a manual reject only, the reason in `driverRejections`. The driver's
  /// record then loses the id field-level (`orderRequestData`, a legacy
  /// `inProgressOrderID` entry, the legacy request). The write is awaited
  /// and a failure is reported (it used to be fire-and-forget).
  Future<void> rejectOrder({CancelReasonResult? reason, bool silent = false, CabOrderModel? ride}) async {
    final CabOrderModel order = ride ?? currentOrder.value;
    final String? rideId = order.id;
    final String? uid = driverModel.value.id;
    if (rideId == null || uid == null) return;
    // Only a request on screen touches the screen, the map and the shared
    // alert sound. An automatic decline of a request never shown leaves them
    // alone: on the Delivery tab that sound may be a delivery offer ringing.
    final bool onScreen = currentOrder.value.id == rideId;
    // A sheet / dialog open over the screen when the reject starts — taken
    // now: the incoming-order dialog may open above it during the writes.
    final top = silent ? null : DispatchNavigation.ownRoute();
    final PopupRoute<dynamic>? overlay = top is PopupRoute ? top : null;
    try {
      if (onScreen) await _stopAlert();
      if (!silent) ShowToastDialog.showLoader("Please wait".tr);
      final DispatchResult result = await DispatchOfferService.reject(DispatchKind.cab, rideId, uid,
          reasonFields: reason?.toFields(uid), heldAsRequest: _heldAsRequest(rideId), cabRequestId: driverModel.value.orderCabRequestData?.id);
      if (!silent) ShowToastDialog.closeLoader();
      if (result.answer == OfferAnswer.failed) {
        if (!silent) ShowToastDialog.showToast("Something went wrong. Please try again.".tr);
        // A failed automatic decline may be tried again on the next snapshot.
        if (silent) _declinedOutOfRegion.remove(rideId);
        return;
      }
      if (!silent && result.answer == OfferAnswer.gone) ShowToastDialog.showToast("This order is no longer available.".tr);
      driverModel.value.inProgressOrderID?.remove(rideId);
      driverModel.value.orderRequestData?.remove(rideId);
      if (driverModel.value.orderCabRequestData?.id == rideId) driverModel.value.orderCabRequestData = null;

      // Close a sheet / dialog still open over the screen. Only when one IS
      // open: the request card is part of the screen, and in multiple-order
      // mode an unconditional Get.back() popped the route under it instead.
      // That route itself, never the incoming-order dialog that may have
      // opened above it meanwhile (Get.back() popped that one).
      if (!silent) DispatchNavigation.closeRoute(overlay);
      if (onScreen && currentOrder.value.id == rideId) {
        _stopRide();
        currentOrder.value = CabOrderModel();
        await clearMap();
        update();
      }
    } catch (e, s) {
      if (!silent) ShowToastDialog.closeLoader();
      log("rejectOrder() error: $e\n$s");
      if (!silent) ShowToastDialog.showToast("Something went wrong. Please try again.".tr);
    }
  }

  /// Asks for the mandatory reason, then rejects the pending request.
  Future<void> rejectWithReason() async {
    final reason = await CancelReasonSheet.show(title: "Why are you rejecting this ride?".tr);
    if (reason == null) return;
    await rejectOrder(reason: reason);
  }

  /// Driver cancels a ride he already accepted (before pickup). The ride goes
  /// back to dispatch exactly like a rejected request (status "Driver
  /// Rejected", driver added to rejectedByDrivers, driver cleared) so the
  /// customer is re-matched instead of losing the booking; the reason goes to
  /// `driverRejections` with `afterAccept: true` only (not a final
  /// cancellation, `.claude/CANCEL-REASON-CONTRACT.md`).
  Future<void> cancelAcceptedRide() async {
    final order = currentOrder.value;
    if (order.id == null) return;
    final reason = await CancelReasonSheet.show(title: "Why are you cancelling this ride?".tr);
    if (reason == null) return;
    try {
      ShowToastDialog.showLoader("Please wait".tr);
      await _stopAlert();
      final uid = driverModel.value.id;
      await FireStoreUtils.updateRideFields(order.id!, {
        'status': Constant.driverRejected,
        if (uid != null) 'rejectedByDrivers': FieldValue.arrayUnion([uid]),
        // Both spellings (D2): the dispatch Cloud Function writes both.
        'driverId': null,
        'driverID': null,
        'driver': FieldValue.delete(),
        ...reason.toFields(uid, afterAccept: true),
      });
      // This ride id (and its request) only, field-level: the whole user
      // document rolled back concurrent assignments and offers.
      await _releaseRide(order.id!, clearRequest: true);
      currentOrder.value = CabOrderModel();
      await clearMap();
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast("Ride cancelled".tr);
    } catch (e) {
      ShowToastDialog.closeLoader();
      log("cancelAcceptedRide error: $e");
      ShowToastDialog.showToast("Something went wrong. Please try again.".tr);
    }
  }

  /// Marks stop [index] of [CabOrderModel.orderedStops] as reached (spec 4.8
  /// step 5). Stops are completed in sequence.
  Future<void> markStopReached(int index) async {
    final order = currentOrder.value;
    if (order.id == null || order.stops == null) return;
    final ordered = order.orderedStops;
    if (index < 0 || index >= ordered.length) return;
    for (int i = 0; i < index; i++) {
      if (ordered[i]['reached'] != true) {
        ShowToastDialog.showToast("Please complete the previous stop first".tr);
        return;
      }
    }
    ShowToastDialog.showLoader("Please wait".tr);
    final target = ordered[index];
    // Rewrite the array in the document's own order, touching only `reached`
    // and `reachedAt` of the target stop.
    final updated = order.stops!.map((stop) {
      final copy = Map<String, dynamic>.from(stop);
      if (identical(stop, target)) {
        copy['reached'] = true;
        copy['reachedAt'] = Timestamp.now();
      }
      return copy;
    }).toList();
    final ok = await FireStoreUtils.updateRideFields(order.id!, {'stops': updated});
    ShowToastDialog.closeLoader();
    if (ok) {
      currentOrder.value.stops = updated;
      currentOrder.refresh();
    } else {
      ShowToastDialog.showToast("Something went wrong. Please try again.".tr);
    }
  }

  /// Zone-bound dispatch (spec 9.1): a request from another region is declined
  /// automatically so dispatch moves on to a driver of that region.
  final Set<String> _declinedOutOfRegion = {};

  /// An offer from another region. A ride assigned to this driver (named, or
  /// held in `inProgressOrderID`) is not an offer and is never declined.
  bool _isOutOfRegionRequest(CabOrderModel order) {
    return _isPending(order) && !isAssignedToMe(order) && RegionService.isOutOfDriverRegion(order.regionId, driver: driverModel.value);
  }

  /// Declines that request with field-level writes only (the request, this
  /// ride id, the ride's rejection fields). It is not put on screen first, so
  /// whatever else the driver is doing — a delivery held in the same
  /// `inProgressOrderID`, its ringing offer — is left untouched.
  Future<void> _declineOutOfRegion(CabOrderModel order) async {
    final id = order.id;
    if (id == null || !_declinedOutOfRegion.add(id)) return;
    log("Declining ride $id: region ${order.regionId} is not the driver's region");
    await rejectOrder(silent: true, ride: order);
  }

  bool get shouldShowOrderSheet {
    final status = currentOrder.value.status;
    // orderPlaced, driverPending & orderAccepted (a hand assignment) = waiting
    // for accept/reject → don't show ride actions card
    return currentOrder.value.id != null &&
        ![
          Constant.orderPlaced,
          Constant.driverPending,
          Constant.orderAccepted,
          Constant.driverRejected,
          Constant.orderCompleted,
          Constant.orderCancelled,
        ].contains(status);
  }

  Future<void> clearMap() async {
    await _stopAlert();
    if (Constant.selectedMapType != 'osm') {
      markers.clear();
      polyLines.clear();
    } else {
      osmMarkers.clear();
      routePoints.clear();
    }
    update();
  }

  bool _startingRide = false;

  Future<void> onRideStatus() async {
    if (_startingRide) return;
    _startingRide = true;
    final String? previousStatus = currentOrder.value.status;
    Object? failure;
    bool sent = true;
    try {
      await _stopAlert();
      ShowToastDialog.showLoader("Please wait".tr);
      currentOrder.value.status = Constant.orderInTransit;
      // The real trip time starts here (client point 103).
      if (currentOrder.value.trafficPricing != null) currentOrder.value.tripStartedAt = Timestamp.now();
      // Without signal it waits on the phone: a trip can start anywhere. Only
      // these fields, never the whole ride from this copy.
      final CabOrderModel order = currentOrder.value;
      sent = await FireStoreUtils.sendOrQueue(FireStoreUtils.fireStore.collection(CollectionName.ridesBooking).doc(order.id).setKnownFields({
        'status': order.status,
        if (order.tripStartedAt != null) 'tripStartedAt': order.tripStartedAt,
      }));
    } catch (e) {
      log("onRideStatus: $e");
      failure = e;
    } finally {
      ShowToastDialog.closeLoader();
      _startingRide = false;
    }
    if (failure != null) {
      currentOrder.value.status = previousStatus;
      TransactionGuard.show(failure);
      return;
    }
    Get.back();
    if (!sent) ShowToastDialog.showToast(FireStoreUtils.queuedMessage.tr);
  }

  /// A trip end the server could not take yet (no connection): the ride and
  /// the end time. A ride not paid in cash is priced to this time at the next
  /// slide (the time is also kept on the ride, `tripEndedAt`, should this
  /// screen be left meanwhile); a cash ride is written when the driver
  /// confirms the cash ([completeRide]), against the ride as it is stored by then.
  ({String id, DateTime endedAt})? _pendingTripEnd;

  /// True while a trip end is being recorded: a second slide does nothing.
  bool _recordingTripEnd = false;

  /// The driver ended the trip (client point 103): records the real minutes and
  /// the final fare, which the customer's Pay Now and the wallet credit then
  /// use. Nothing on a ride priced without the traffic. Done once while a
  /// payment may be on its way; a cash ride counts up to the driver's last
  /// slide, since a slide can be cancelled at the cash dialog.
  ///
  /// Worked out from the ride as it is stored, in one transaction: a payment
  /// that landed a moment ago (this copy may not show it yet) keeps the price
  /// paid, and this copy takes the stored payment, so the screen goes on with
  /// the ride as paid, not to the cash dialog.
  ///
  /// Without the server nothing is priced blind. A cash ride shows the final
  /// fare from this copy and is written when the driver confirms the cash
  /// ([completeRide]). Any other ride writes no price and is not completed
  /// (its credit needs the server anyway): the next slide tries again, priced
  /// to this slide's time. False then, or while a slide is already running.
  Future<bool> recordTripEnd() async {
    if (_recordingTripEnd) return false;
    final CabOrderModel order = currentOrder.value;
    final String? id = order.id;
    if (id == null) return true;
    final bool cash = (order.paymentMethod ?? '').toLowerCase() == PaymentGateway.cod.name;
    final ({String id, DateTime endedAt})? pending = _pendingTripEnd;
    // A cash ride ends at the last slide; another keeps its first slide's time.
    final DateTime endedAt = cash
        ? DateTime.now()
        : (pending != null && pending.id == id ? pending.endedAt : (order.tripEndedAt?.toDate() ?? DateTime.now()));
    if (tripEndFields(order, endedAt) == null) return true;
    _recordingTripEnd = true;
    bool offline = false;
    ShowToastDialog.showLoader("Please wait".tr);
    try {
      final stored = await FireStoreUtils.updateRideFromStored(id, (ride) => tripEndFields(CabOrderModel.fromJson(ride), endedAt));
      _pendingTripEnd = null;
      _takeStored(order, written: stored.written, stored: stored.stored);
      return true;
    } catch (e) {
      log("recordTripEnd: transaction failed ($e)");
      _pendingTripEnd = (id: id, endedAt: endedAt);
      if (cash) {
        _takeStored(order, written: tripEndFields(order, endedAt));
        return true;
      }
      // Only the end time, never a price: queued, it reaches the ride later.
      if (order.tripEndedAt == null) {
        order.tripEndedAt = Timestamp.fromDate(endedAt);
        unawaited(FireStoreUtils.updateExistingRideFields(id, {'tripEndedAt': order.tripEndedAt}).timeout(const Duration(seconds: 8), onTimeout: () => false));
      }
      offline = true;
    } finally {
      ShowToastDialog.closeLoader();
      _recordingTripEnd = false;
    }
    // After the loader is closed: closing it dismisses whatever is on screen.
    if (offline) ShowToastDialog.showToast("No internet connection. Please check your connection and try again.".tr);
    return false;
  }

  /// Copies onto [order] (the ride on screen) the ride as the server has it:
  /// its payment from [stored] (the customer may have paid online meanwhile),
  /// its price and traffic block from [written], else from [stored].
  void _takeStored(CabOrderModel order, {Map<String, dynamic>? written, Map<String, dynamic>? stored}) {
    if (stored != null) {
      if (stored['paymentMethod'] != null) order.paymentMethod = stored['paymentMethod'].toString();
      if (stored['paymentStatus'] is bool) order.paymentStatus = stored['paymentStatus'] as bool;
    }
    final Map<String, dynamic>? source = written ?? stored;
    if (source == null) return;
    if (source['subTotal'] != null) order.subTotal = source['subTotal'].toString();
    if (source['trafficPricing'] is Map) order.trafficPricing = Map<String, dynamic>.from(source['trafficPricing'] as Map);
    currentOrder.refresh();
    update();
  }

  /// A trip end kept from a slide without the server ([_pendingTripEnd]):
  /// recorded before any money moves, against the ride as it is stored now,
  /// which also brings a payment made online meanwhile onto this copy. Still
  /// offline, a cash ride is written from this copy: the driver has just
  /// confirmed collecting that fare.
  Future<void> _settlePendingTripEnd(String id) async {
    final ({String id, DateTime endedAt})? pending = _pendingTripEnd;
    if (pending == null || pending.id != id) return;
    final CabOrderModel order = currentOrder.value;
    try {
      await TransactionGuard.requireOnline();
      final stored = await FireStoreUtils.updateRideFromStored(id, (ride) => tripEndFields(CabOrderModel.fromJson(ride), pending.endedAt));
      _takeStored(order, written: stored.written, stored: stored.stored);
    } catch (e) {
      log("completeRide: trip end still not recorded ($e), writing it from the driver's copy");
      final Map<String, dynamic>? local = (order.paymentMethod ?? '').toLowerCase() == PaymentGateway.cod.name ? tripEndFields(order, pending.endedAt) : null;
      if (local != null) await FireStoreUtils.updateRideFields(id, local).timeout(const Duration(seconds: 8), onTimeout: () => false);
    }
    _pendingTripEnd = null;
  }

  /// The ride's `subTotal` and `trafficPricing` when its trip ends at
  /// [endedAt]; null when there is nothing to record (priced without the
  /// traffic, or a ride not paid in cash whose end is already recorded). A
  /// ride already paid keeps its subTotal exactly as it was paid.
  static Map<String, dynamic>? tripEndFields(CabOrderModel ride, DateTime endedAt) {
    final Map<String, dynamic>? block = ride.trafficPricing;
    if (block == null) return null;
    final bool cash = (ride.paymentMethod ?? '').toLowerCase() == PaymentGateway.cod.name;
    if (!cash && block['actualMinutes'] != null) return null;
    final bool paid = ride.paymentStatus == true;
    final CabFinalFare? result = CabFinalFare.workOut(
      block: block,
      fare: double.tryParse(ride.subTotal ?? '') ?? 0,
      startedAt: ride.tripStartedAt?.toDate(),
      // A ride not paid in cash ends when it was first slid to end, kept on
      // the ride when that slide had no connection.
      endedAt: !cash && ride.tripEndedAt != null ? ride.tripEndedAt!.toDate() : endedAt,
      paid: paid,
      discount: double.tryParse(ride.discount ?? '') ?? 0,
    );
    if (result == null) return null;
    return {'subTotal': paid ? (ride.subTotal ?? '0') : result.fare.toString(), 'trafficPricing': result.applyTo(block)};
  }

  /// What the customer owes on [order], as their in-ride bill shows it:
  /// subTotal - coupon, its taxes, and the platform fee recorded at booking
  /// with its taxes ([CabRideBill.total]).
  double rideTotal(CabOrderModel order) => CabRideBill.total(order);

  /// True while a ride is being completed: a second call does nothing, so
  /// its money moves once.
  bool _completingRide = false;

  /// Ends the ride (spec F27). Its money and its `Order Completed` go together
  /// ([OrderSettlement]): a credit that did not go through never shows the ride
  /// as ended, and a retry never pays twice.
  ///
  /// Without signal a CASH ride still ends, as the driver has the money: its
  /// status waits on the phone with `creditPending`, and the commission and
  /// the platform fee follow when the connection is back ([_resumeCredits]).
  /// A ride paid online stays open: its credit needs the server.
  Future<void> completeRide() async {
    final CabOrderModel completed = currentOrder.value;
    final String? id = completed.id;
    if (id == null || _completingRide) return;
    _completingRide = true;
    bool owed = false;
    bool queued = false;
    Object? failure;
    ShowToastDialog.showLoader("Please wait".tr);
    try {
      await _settlePendingTripEnd(id);
      try {
        await settleRide(completed);
      } on OfflineException {
        if ((completed.paymentMethod ?? '').toLowerCase() != PaymentGateway.cod.name) rethrow;
        queued = !await OrderSettlement.queueEnd(collection: CollectionName.ridesBooking, orderId: id, onSent: () => _resumeCredits(sent: true));
        owed = true;
      }
      // The ride's snapshot may have replaced [currentOrder] with a fresher
      // copy of the same ride meanwhile. Never another ride.
      (currentOrder.value.id == id ? currentOrder.value : completed).status = Constant.orderCompleted;
      unawaited(TransactionGuard.after(() => _afterRide(completed, referral: !owed)));
    } catch (e) {
      log("Error in completeRide(): $e");
      failure = e;
    } finally {
      ShowToastDialog.closeLoader();
      _completingRide = false;
    }
    // After the loader is closed: closing it dismisses whatever is on screen.
    if (failure != null) {
      TransactionGuard.show(failure, refused: failure is OrderCancelledException ? "Ride cancelled" : null);
    } else if (queued) {
      ShowToastDialog.showToast(FireStoreUtils.queuedMessage.tr);
    }
  }

  /// What follows a completed ride: it leaves the driver's record, and the
  /// referrer of a first ride is paid (once, `WalletOnce`; with its money when
  /// that is still to come).
  Future<void> _afterRide(CabOrderModel order, {bool referral = true}) async {
    // This ride id (and its request) only, field-level. `inProgressOrderID
    // = []` with the whole user document also wiped a delivery order held
    // in the same array, and rolled back concurrent assignments and offers.
    unawaited(_releaseRide(order.id!, clearRequest: true));
    if (referral) await _payReferral(order);
  }

  Future<void> _payReferral(CabOrderModel order) async {
    if (await FireStoreUtils.getFirestOrderOrNOtCabService(order)) {
      await FireStoreUtils.updateReferralAmountCabService(order);
    }
  }

  /// Pays what rides ended without signal still owe ([OrderSettlement]).
  /// [sent]: such a ride has just reached the server.
  void _resumeCredits({bool sent = false}) {
    if (NetworkMonitor.offline.value && !sent) return;
    unawaited(OrderSettlement.resume(
      collection: CollectionName.ridesBooking,
      driverId: TransactionGuard.uid(),
      movementsOf: (ride) => rideMovements(CabOrderModel.fromJson(ride)),
      onPaid: (ride) => _payReferral(CabOrderModel.fromJson(ride)),
    ));
  }

  /// The ride's wallet rows, the balance and its `Order Completed`, together.
  Future<bool> settleRide(CabOrderModel orderModel) {
    final due = rideMovements(orderModel);
    return OrderSettlement.complete(
      collection: CollectionName.ridesBooking,
      orderId: orderModel.id!,
      label: 'Ride',
      userId: due.userId,
      movements: due.movements,
      onLate: () => _afterRide(orderModel),
    );
  }

  /// What the end of [orderModel] moves on the driver's (or their company's) wallet.
  static ({String? userId, List<WalletMovement> movements}) rideMovements(CabOrderModel orderModel) {
    final String rideId = orderModel.id!;
    double discount = 0.0;
    double subTotal = 0.0;
    double adminComm = 0.0;
    double totalAmount = 0.0;

    subTotal = double.tryParse(orderModel.subTotal ?? '0.0') ?? 0.0;
    discount = double.tryParse(orderModel.discount ?? '0.0') ?? 0.0;

    if ((orderModel.adminCommission ?? '').isNotEmpty) {
      adminComm = Constant.calculateAdminCommission(
          amount: (subTotal - discount).toString(), adminCommissionType: orderModel.adminCommissionType.toString(), adminCommission: orderModel.adminCommission ?? '0');
    }
    // The fare less the coupon and its taxes, the taxes on the fare less the
    // coupon as the customer paid them ([CabRideBill.driverCredit]). It
    // used to tax the whole fare, crediting more than was collected.
    totalAmount = CabRideBill.driverCredit(orderModel);

    final ownerId = orderModel.driver?.ownerId;
    final userIdForWallet = (ownerId != null && ownerId.isNotEmpty) ? ownerId : FireStoreUtils.getCurrentUid();

    WalletMovement movement({required String rowId, required double amount, required bool isTopup, required String note}) => WalletMovement(
        WalletTransactionModel(
            id: rowId,
            amount: amount,
            date: Timestamp.now(),
            paymentMethod: orderModel.paymentMethod ?? '',
            transactionUser: "driver",
            userId: userIdForWallet,
            isTopup: isTopup,
            orderId: rideId,
            note: note,
            paymentStatus: "success"),
        isTopup ? amount : -amount);

    final bool cash = orderModel.paymentMethod.toString() == PaymentGateway.cod.name;
    // A cash ride: the driver collected the platform fee and its taxes with
    // the fare (the cash total is the customer's bill, CabRideBill.total).
    // They are the platform's, so they come off the wallet, as for a parcel
    // or a delivery paid in cash. A ride paid online never credited them.
    final double platformShare = CabRideBill.platformShareOfCash(orderModel);

    return (
      userId: userIdForWallet,
      movements: [
        if (!cash) movement(rowId: OrderSettlement.creditRowId('cab', rideId), amount: totalAmount, isTopup: true, note: "Booking amount credited"),
        movement(rowId: OrderSettlement.commissionRowId('cab', rideId), amount: adminComm, isTopup: false, note: "Admin commission deducted"),
        if (cash && platformShare > 0)
          movement(rowId: WalletOnce.cabPlatformFeeRowId(rideId), amount: platformShare, isTopup: false, note: "Platform fee deducted"),
      ],
    );
  }

  /// A pending ride dispatched to this driver: named (`driverId` /
  /// `driverID`) in a pending status and not rejected by them.
  bool _pendingForMe(CabOrderModel ride) {
    final String? uid = driverModel.value.id;
    if (uid == null || !_isPending(ride)) return false;
    if ((ride.rejectedByDrivers ?? const []).map((e) => e.toString()).contains(uid)) return false;
    return (ride.driverId ?? '').toString().trim() == uid;
  }

  /// The ride on screen, chosen from the driver's own record: a ride in
  /// `inProgressOrderID` this driver can work, else a ride offer in
  /// `orderRequestData` that is still pending for them (a dispatch offer:
  /// shown with Accept / Reject and never put in `inProgressOrderID`, which
  /// the dispatch Cloud Function reads as "accepted and active"), else the
  /// legacy `ordercabRequestData` request.
  Future<void> getCurrentOrder() async {
    try {
      final List<dynamic> inProgress = driverModel.value.inProgressOrderID ?? const [];
      final List<dynamic> requests = driverModel.value.orderRequestData ?? const [];
      _ridesWatch.watch([...inProgress, ...requests]);
      if (inProgress.isNotEmpty || requests.isNotEmpty) {
        // Until the statuses are known, keep whatever is on screen.
        if (!_ridesWatch.loaded) return;
        String? id;
        final CabOrderModel? current = _listeningRideId == null ? null : _rides[_listeningRideId];
        if (current != null && inProgress.contains(_listeningRideId) && _rideIsMine(current)) {
          id = _listeningRideId;
        } else if (current != null && requests.contains(_listeningRideId) && _pendingForMe(current)) {
          id = _listeningRideId;
        } else {
          for (final dynamic raw in inProgress) {
            final CabOrderModel? ride = _rides[raw.toString()];
            if (ride != null && _rideIsMine(ride)) {
              id = raw.toString();
              break;
            }
          }
          if (id == null) {
            for (final dynamic raw in requests) {
              final CabOrderModel? ride = _rides[raw.toString()];
              if (ride != null && _pendingForMe(ride)) {
                id = raw.toString();
                break;
              }
            }
          }
        }
        if (id != null) {
          _listenToRide(id);
          return;
        }
        // No ride in progress or offered (the ids are delivery orders, or
        // finished): fall through to a legacy request, as when both are empty.
      }

      final pendingRequest = driverModel.value.orderCabRequestData;
      if (pendingRequest != null) {
        final id = pendingRequest.id?.toString();
        if (id != null && id.isNotEmpty) {
          if (_isOutOfRegionRequest(pendingRequest)) {
            // Declined without being shown; then on as if there were none.
            await _declineOutOfRegion(pendingRequest);
          } else if (_offerable(pendingRequest)) {
            // Immediately show the order from cached data so the accept/reject
            // sheet appears without waiting for the Firestore snapshot.
            final bool show = currentOrder.value.id == null;
            _listenToRide(id);
            if (show) {
              currentOrder.value = pendingRequest;
              await changeData();
              update();
            }
            return;
          }
          // Not offerable (unverified or offline): a new request is not
          // surfaced at all — no card, no route, no alert sound.
        }
      }

      _stopRide();
      if (currentOrder.value.id == null) return;
      currentOrder.value = CabOrderModel();
      await clearMap();
      await _stopAlert();
      update();
    } catch (e) {
      log("getCurrentOrder() error: $e");
    }
  }

  Future<void> _handleOrderDoc(DocumentSnapshot<Map<String, dynamic>> docSnap, String id) async {
    try {
      if (docSnap.exists) {
        final data = docSnap.data();
        if (data != null) {
          final incoming = CabOrderModel.fromJson(data);
          if (_listeningRideId != id) return; // a listener being replaced
          if (_isOutOfRegionRequest(incoming)) {
            _stopRide();
            await _declineOutOfRegion(incoming);
            return;
          }
          // A new request this driver may not take (unverified, or gone
          // offline) is taken off the screen; an assigned ride never is.
          if (_isPending(incoming) && !_offerable(incoming)) {
            _stopRide();
            if (currentOrder.value.id == id) {
              currentOrder.value = CabOrderModel();
              await clearMap();
            }
            update();
            return;
          }
          // Handed to another driver, or sent back to dispatch (by this
          // driver, a timeout or another device): not this driver's ride any
          // more, and never shown with live actions. A ride that was only an
          // offer (not in progress, not the legacy request) and no longer
          // names this driver is gone too.
          final String otherDriver = (incoming.driverId ?? '').toString().trim();
          final bool reassigned = otherDriver.isNotEmpty && otherDriver != driverModel.value.id;
          final bool offerOnly = !(driverModel.value.inProgressOrderID ?? const []).contains(id) && driverModel.value.orderCabRequestData?.id != id;
          final bool offerGone = offerOnly && _isPending(incoming) && !_pendingForMe(incoming);
          if (reassigned || offerGone || incoming.status == Constant.driverRejected) {
            _stopRide();
            await _releaseRide(id);
            currentOrder.value = CabOrderModel();
            await clearMap();
            await _stopAlert();
            update();
            return;
          }
          currentOrder.value = incoming;
          await changeData();
          if (currentOrder.value.status == Constant.orderCompleted) {
            _stopRide();
            await _releaseRide(id);
            currentOrder.value = CabOrderModel();
            await clearMap();
            await _stopAlert();
            update();
            return;
          } else if (currentOrder.value.status == Constant.orderRejected || currentOrder.value.status == Constant.orderCancelled) {
            _stopRide();
            await _releaseRide(id, clearRequest: true);
            currentOrder.value = CabOrderModel();
            await clearMap();
            await _stopAlert();
            update();
            return;
          }
          update();
          return;
        }
      }
      if (_listeningRideId != id) return;
      _orderQuerySub?.cancel();
      _orderQuerySub = FireStoreUtils.fireStore.collection(CollectionName.ridesBooking).where('id', isEqualTo: id).limit(1).snapshots().listen((qSnap) => _handleOrderQuery(qSnap));
    } catch (e) {
      log("Error listening to order doc: $e");
    }
  }

  Future<void> _handleOrderQuery(QuerySnapshot<Map<String, dynamic>> qSnap) async {
    try {
      if (qSnap.docs.isNotEmpty) {
        final doc = qSnap.docs.first;
        final data = doc.data();
        final CabOrderModel incoming = CabOrderModel.fromJson(data);
        // Same rule as the doc listener: a new request this driver may not
        // take is not shown.
        if (_isPending(incoming) && !_offerable(incoming)) {
          if (currentOrder.value.id == incoming.id) {
            currentOrder.value = CabOrderModel();
            await clearMap();
          }
          update();
          return;
        }
        currentOrder.value = incoming;
        await changeData();
        if (currentOrder.value.status == Constant.orderCompleted) {
          final String? id = currentOrder.value.id;
          _stopRide();
          if (id != null) await _releaseRide(id);
          currentOrder.value = CabOrderModel();
          await clearMap();
          await _stopAlert();
          update();
          return;
        }
        update();
        return;
      } else {
        currentOrder.value = CabOrderModel();
        await _stopAlert();
        update();
      }
    } catch (e) {
      log("Error parsing order from query fallback: $e");
    }
  }

  RxBool isChange = false.obs;

  Future<void> changeData() async {
    if (Constant.mapType == "inappmap") {
      if (Constant.selectedMapType == "osm") {
        await getOSMPolyline();
      } else {
        await getGooglePolyline();
      }
    }
    // Play alert sound for every status that needs accept/reject ("Order
    // Placed", "Driver Pending", a hand-assigned "Order Accepted") when the
    // card is actually shown (see [showRequestSheet]).
    // Only the sound this screen started is stopped.
    if (showRequestSheet) {
      _ringing = true;
      await AudioPlayerService.playSound(true);
    } else if (_ringing) {
      await _stopAlert();
    }
  }

  Future<void> _subscribeDriver() async {
    // A refresh replaces the listeners instead of stacking new ones.
    _driverSub?.cancel();
    _ownerSub?.cancel();
    _ownerSub = null;
    _driverSub = FireStoreUtils.fireStore.collection(CollectionName.users).doc(FireStoreUtils.getCurrentUid()).snapshots().listen((event) => _onDriverSnapshot(event));

    // An independent driver has no owner, and `Constant.userModel` itself
    // can still be null on a cold start — the `!` threw here and took the
    // whole subscribe step (including the driver listener below it in the
    // other modules) down with it.
    final String ownerId = Constant.userModel?.ownerId ?? '';
    if (ownerId.isNotEmpty) {
      _ownerSub = FireStoreUtils.fireStore.collection(CollectionName.users).doc(ownerId).snapshots().listen(
        (event) async {
          if (event.exists) {
            ownerModel.value = UserModel.fromJson(event.data()!);
          }
        },
      );
    }
  }

  Future<void> _onDriverSnapshot(DocumentSnapshot<Map<String, dynamic>> event) async {
    try {
      if (event.exists && event.data() != null) {
        driverModel.value = UserModel.fromJson(event.data()!);
        _updateCurrentLocationMarkers();
        if (driverModel.value.id != null) {
          await getCurrentOrder();
          await changeData();
          // For multi-section drivers: use active order's sectionId when available.
          // currentOrder may not be populated yet (async listener), so also check
          // orderCabRequestData.sectionId (the pending push from customer side).
          final activeSectionId = (currentOrder.value.sectionId?.isNotEmpty == true)
              ? currentOrder.value.sectionId
              : (driverModel.value.orderCabRequestData?.sectionId?.isNotEmpty == true)
                  ? driverModel.value.orderCabRequestData!.sectionId
                  : driverModel.value.sectionIds?.isNotEmpty == true
                      ? driverModel.value.sectionIds!.first
                      : null;
          // Preload all registered sections into cache; also ensure active section is loaded
          for (final sid in driverModel.value.sectionIds ?? <String>[]) {
            if (!Constant.sectionModels.containsKey(sid)) {
              FireStoreUtils.getSectionBySectionId(sid).then((sectionValue) {
                if (sectionValue != null) Constant.sectionModels[sid] = sectionValue;
              });
            }
          }
          // Active order/request section may differ — ensure it's cached too
          if (activeSectionId != null &&
              activeSectionId.isNotEmpty &&
              !Constant.sectionModels.containsKey(activeSectionId)) {
            await FireStoreUtils.getSectionBySectionId(activeSectionId).then((sectionValue) {
              if (sectionValue != null) Constant.sectionModels[activeSectionId] = sectionValue;
            });
          }
          update();
        }
      }
    } catch (e) {
      log("getDriver() listener error: $e");
    }
  }

  void _updateCurrentLocationMarkers() async {
    try {
      final loc = driverModel.value.location;
      final latLng = _safeLatLngFromLocation(loc);

      // Update reactive current location
      current.value = location.LatLng(latLng.latitude, latLng.longitude);

      // --- OSM Section ---
      try {
        setOsmMapMarker();

        if (latLng.latitude != 0.0 || latLng.longitude != 0.0) {
          osmMapController.move(location.LatLng(latLng.latitude, latLng.longitude), 16);
        }
      } catch (e) {
        log("OSM map move ignored (controller not ready): $e");
      }

      // --- GOOGLE MAP Section ---
      try {
        final driverIcon = await _getDriverIcon();

        // Remove old driver marker
        markers.remove("Driver");

        // Create new Google Marker
        markers["Driver"] = Marker(
          markerId: const MarkerId("Driver"),
          infoWindow: InfoWindow(title: "Driver".tr),
          position: LatLng(current.value.latitude, current.value.longitude),
          icon: driverIcon,
          rotation: _safeRotation(),
          anchor: const Offset(0.5, 0.5),
          flat: true,
        );

        // Animate camera to current driver location
        if (mapController != null && !(current.value.latitude == 0.0 && current.value.longitude == 0.0)) {
          mapController!.animateCamera(
            CameraUpdate.newCameraPosition(
              CameraPosition(
                target: LatLng(current.value.latitude, current.value.longitude),
                zoom: 16,
                bearing: _safeRotation(),
              ),
            ),
          );
        }
      } catch (e) {
        log("Google map update ignored (controller not ready): $e");
      }

      update();

      log('_updateCurrentLocationMarkers: lat=${latLng.latitude}, lng=${latLng.longitude}, '
          'osmMarkers=${osmMarkers.length}, googleMarkers=${markers.length}');
    } catch (e) {
      log("_updateCurrentLocationMarkers error: $e");
    }
  }

  GoogleMapController? mapController;

  Rx<PolylinePoints> polylinePoints = PolylinePoints(apiKey: Constant.mapAPIKey).obs;
  RxMap<PolylineId, Polyline> polyLines = <PolylineId, Polyline>{}.obs;
  RxMap<String, Marker> markers = <String, Marker>{}.obs;

  LatLng _safeLatLngFromLocation(dynamic loc) {
    final lat = (loc?.latitude is num) ? loc.latitude.toDouble() : 0.0;
    final lng = (loc?.longitude is num) ? loc.longitude.toDouble() : 0.0;
    return LatLng(lat, lng);
  }

  double _safeRotation() {
    return double.tryParse(driverModel.value.rotation.toString()) ?? 0.0;
  }

  Future<void> getGooglePolyline() async {
    try {
      if (currentOrder.value.id == null) return;

      final driverLatLng = _safeLatLngFromLocation(driverModel.value.location);

      // Check order status
      if (currentOrder.value.status != Constant.driverPending) {
        // Case 1: Driver Accepted or Order Shipped → Driver → Pickup
        if (currentOrder.value.status == Constant.driverAccepted || currentOrder.value.status == Constant.orderShipped) {
          final sourceLatLng = _safeLatLngFromLocation(currentOrder.value.sourceLocation);

          await _drawGoogleRoute(
            origin: driverLatLng,
            destination: sourceLatLng,
            addDriver: true,
            addSource: true,
            addDestination: false,
          );

          animateToSource();
        }

        // Case 2: Order In Transit → Driver → Destination
        else if (currentOrder.value.status == Constant.orderInTransit) {
          final destLatLng = _safeLatLngFromLocation(currentOrder.value.destinationLocation);

          await _drawGoogleRoute(
            origin: driverLatLng,
            destination: destLatLng,
            addDriver: true,
            addSource: false,
            addDestination: true,
          );

          animateToSource();
        }
      }

      // Case 3: Before driver assigned → Source → Destination
      else {
        final sourceLatLng = _safeLatLngFromLocation(currentOrder.value.sourceLocation);
        final destLatLng = _safeLatLngFromLocation(currentOrder.value.destinationLocation);

        await _drawGoogleRoute(
          origin: sourceLatLng,
          destination: destLatLng,
          addDriver: false,
          addSource: true,
          addDestination: true,
        );

        animateToSource();
      }
    } catch (e, s) {
      log('getGooglePolyline() error: $e');
      debugPrintStack(stackTrace: s);
    }
  }

  Future<void> _drawGoogleRoute({
    required LatLng origin,
    required LatLng destination,
    bool addDriver = true,
    bool addSource = true,
    bool addDestination = true,
  }) async {
    try {
      if ((origin.latitude == 0.0 && origin.longitude == 0.0) || (destination.latitude == 0.0 && destination.longitude == 0.0)) return;

      // Get route points from Google Directions API
      final result = await polylinePoints.value.getRouteBetweenCoordinates(
        request: PolylineRequest(
          origin: PointLatLng(origin.latitude, origin.longitude),
          destination: PointLatLng(destination.latitude, destination.longitude),
          mode: TravelMode.driving,
        ),
      );

      if (result.points.isEmpty) {
        log('Google route not found');
        return;
      }

      final List<LatLng> polylineCoordinates = result.points.map((p) => LatLng(p.latitude, p.longitude)).toList();

      // Draw polyline
      addPolyLine(polylineCoordinates);

      // --- Update markers (same style as OSM) ---
      await _updateGoogleMarkers(
        driverLatLng: addDriver ? origin : null,
        sourceLatLng: addSource ? _safeLatLngFromLocation(currentOrder.value.sourceLocation) : null,
        destinationLatLng: addDestination ? _safeLatLngFromLocation(currentOrder.value.destinationLocation) : null,
      );
    } catch (e) {
      log('_drawGoogleRoute error: $e');
    }
  }

  Future<void> _updateGoogleMarkers({
    LatLng? driverLatLng,
    LatLng? sourceLatLng,
    LatLng? destinationLatLng,
  }) async {
    final Map<String, Marker> newMarkers = {};

    // Driver Marker
    if (driverLatLng != null) {
      final driverIcon = await _getDriverIcon();
      newMarkers['Driver'] = Marker(
        markerId: const MarkerId('Driver'),
        position: driverLatLng,
        rotation: _safeRotation(),
        anchor: const Offset(0.5, 0.5),
        flat: true,
        icon: driverIcon,
      );
    }

    // Source Marker
    if (sourceLatLng != null) {
      final srcIcon = await _bitmapDescriptorFromAsset(
        'assets/images/location_black3x.png',
        width: 100,
      );
      newMarkers['Source'] = Marker(
        markerId: const MarkerId('Source'),
        position: sourceLatLng,
        icon: srcIcon,
      );
    }

    // Destination Marker
    if (destinationLatLng != null) {
      final dstIcon = await _bitmapDescriptorFromAsset(
        'assets/images/location_orange3x.png',
        width: 100,
      );
      newMarkers['Destination'] = Marker(
        markerId: const MarkerId('Destination'),
        position: destinationLatLng,
        icon: dstIcon,
      );
    }

    // Apply all markers
    // ✅ Apply all markers to your RxMap<String, Marker>
    markers
      ..clear()
      ..addAll(newMarkers);

    update();
  }

  Future<BitmapDescriptor> _bitmapDescriptorFromUrl(String url, {int width = 100}) async {
    try {
      final Uint8List bytes = await Constant().getBytesFromUrl(url, width: width);
      return BitmapDescriptor.fromBytes(bytes);
    } catch (e) {
      log('Error loading network icon: $e');
      return BitmapDescriptor.defaultMarker;
    }
  }

  Future<BitmapDescriptor> _bitmapDescriptorFromAsset(String asset, {int width = 100}) async {
    try {
      final Uint8List bytes = await Constant().getBytesFromAsset(asset, width);
      return BitmapDescriptor.fromBytes(bytes);
    } catch (e) {
      log('Error loading asset icon: $e');
      return BitmapDescriptor.defaultMarker;
    }
  }

  void addPolyLine(List<LatLng> polylineCoordinates) {
    if (polylineCoordinates.isEmpty) {
      // nothing to draw, but ensure markers updated
      update();
      return;
    }

    PolylineId id = const PolylineId("poly");
    Polyline polyline = Polyline(
      polylineId: id,
      color: AppThemeData.primary300,
      points: polylineCoordinates,
      width: 8,
      geodesic: true,
    );
    polyLines[id] = polyline;
    update();
    updateCameraLocation(polylineCoordinates.first);
  }

  Future<void> updateCameraLocation([LatLng? source]) async {
    try {
      if (mapController == null || source == null) return;
      await mapController!.animateCamera(
        CameraUpdate.newCameraPosition(
          CameraPosition(
            target: source,
            zoom: currentOrder.value.id == null || currentOrder.value.status == Constant.driverPending ? 16 : 20,
            bearing: _safeRotation(),
          ),
        ),
      );
    } catch (e) {
      log("updateCameraLocation error: $e");
    }
  }

  void animateToSource() {
    double lat = 0.0;
    double lng = 0.0;
    final loc = driverModel.value.location;
    if (loc != null) {
      // Use string parsing to avoid nullable-toDouble issues and handle numbers/strings.
      lat = double.tryParse('${loc.latitude}') ?? 0.0;
      lng = double.tryParse('${loc.longitude}') ?? 0.0;
    }
    _updateCurrentLocationMarkers();
    osmMapController.move(location.LatLng(lat, lng), 16);
  }

  Rx<location.LatLng> source = location.LatLng(21.1702, 72.8311).obs; // Start (e.g., Surat)
  Rx<location.LatLng> current = location.LatLng(21.1800, 72.8400).obs; // Moving marker
  Rx<location.LatLng> destination = location.LatLng(21.2000, 72.8600).obs; // Destination

  void setOsmMapMarker() {
    final List<flutterMap.Marker> mk = [];

    // Add driver/current marker only when we have a valid location
    if (!(current.value.latitude == 0.0 && current.value.longitude == 0.0)) {
      mk.add(flutterMap.Marker(
        point: current.value,
        width: 45,
        height: 45,
        rotate: true,
        child: _driverMarkerWidget(),
      ));
    }

    // Add source marker if we have a valid source location (or an active order with non-zero coords)
    final hasSource = currentOrder.value.sourceLocation != null &&
        !(currentOrder.value.sourceLocation?.latitude == null || currentOrder.value.sourceLocation?.longitude == null) &&
        !(currentOrder.value.sourceLocation?.latitude == 0.0 && currentOrder.value.sourceLocation?.longitude == 0.0);
    if (hasSource) {
      source.value = location.LatLng(currentOrder.value.sourceLocation!.latitude ?? 0.0, currentOrder.value.sourceLocation!.longitude ?? 0.0);
      mk.add(flutterMap.Marker(
        point: source.value,
        width: 40,
        height: 40,
        child: Image.asset('assets/images/location_black3x.png'),
      ));
    }

    // Add destination marker if valid
    final hasDest = currentOrder.value.destinationLocation != null &&
        !(currentOrder.value.destinationLocation?.latitude == null || currentOrder.value.destinationLocation?.longitude == null) &&
        !(currentOrder.value.destinationLocation?.latitude == 0.0 && currentOrder.value.destinationLocation?.longitude == 0.0);
    if (hasDest) {
      destination.value = location.LatLng(currentOrder.value.destinationLocation!.latitude ?? 0.0, currentOrder.value.destinationLocation!.longitude ?? 0.0);
      mk.add(flutterMap.Marker(
        point: destination.value,
        width: 40,
        height: 40,
        child: Image.asset('assets/images/location_orange3x.png'),
      ));
    }

    osmMarkers.value = mk;
  }

  Future<void> getOSMPolyline() async {
    try {
      if (currentOrder.value.id == null) return;

      if (currentOrder.value.status != Constant.driverPending) {
        if (currentOrder.value.status == Constant.driverAccepted || currentOrder.value.status == Constant.orderShipped) {
          final lat = (driverModel.value.location?.latitude as num?)?.toDouble() ?? 0.0;
          final lng = (driverModel.value.location?.longitude as num?)?.toDouble() ?? 0.0;
          current.value = location.LatLng(lat, lng);
          source.value = location.LatLng(
            currentOrder.value.sourceLocation?.latitude ?? 0.0,
            currentOrder.value.sourceLocation?.longitude ?? 0.0,
          );
          animateToSource();
          await fetchRoute(current.value, source.value);
          setOsmMapMarker();
        } else if (currentOrder.value.status == Constant.orderInTransit) {
          final lat = (driverModel.value.location?.latitude as num?)?.toDouble() ?? 0.0;
          final lng = (driverModel.value.location?.longitude as num?)?.toDouble() ?? 0.0;
          current.value = location.LatLng(lat, lng);
          destination.value = location.LatLng(
            currentOrder.value.destinationLocation?.latitude ?? 0.0,
            currentOrder.value.destinationLocation?.longitude ?? 0.0,
          );
          await fetchRoute(current.value, destination.value);
          setOsmMapMarker();
          animateToSource();
        }
      } else {
        current.value = location.LatLng(currentOrder.value.sourceLocation?.latitude ?? 0.0, currentOrder.value.sourceLocation?.longitude ?? 0.0);
        destination.value = location.LatLng(currentOrder.value.destinationLocation?.latitude ?? 0.0, currentOrder.value.destinationLocation?.longitude ?? 0.0);
        await fetchRoute(current.value, destination.value);
        setOsmMapMarker();
        animateToSource();
      }
    } catch (e) {
      log('getOSMPolyline error: $e');
    }
  }

  RxList<location.LatLng> routePoints = <location.LatLng>[].obs;

  Future<void> fetchRoute(location.LatLng source, location.LatLng destination) async {
    try {
      // ensure valid coords
      final bothZero = source.latitude == 0.0 && source.longitude == 0.0 && destination.latitude == 0.0 && destination.longitude == 0.0;
      if (bothZero) {
        routePoints.clear();
        return;
      }

      final url = Uri.parse(
        'https://router.project-osrm.org/route/v1/driving/${source.longitude},${source.latitude};${destination.longitude},${destination.latitude}?overview=full&geometries=geojson',
      );

      final response = await http.get(url);

      if (response.statusCode == 200) {
        final decoded = json.decode(response.body);
        if (decoded != null && decoded['routes'] != null && decoded['routes'] is List && (decoded['routes'] as List).isNotEmpty && decoded['routes'][0]['geometry'] != null) {
          final geometry = decoded['routes'][0]['geometry']['coordinates'];
          routePoints.clear();
          for (var coord in geometry) {
            if (coord is List && coord.length >= 2) {
              final lon = coord[0];
              final lat = coord[1];
              if (lat is num && lon is num) {
                routePoints.add(location.LatLng(lat.toDouble(), lon.toDouble()));
              }
            }
          }
          return;
        }
        routePoints.clear();
      } else {
        log("Failed to get route: ${response.statusCode} ${response.body}");
        routePoints.clear();
      }
    } catch (e) {
      log("fetchRoute error: $e");
      routePoints.clear();
    }
  }
}
