import 'package:driver/utils/traffic_bill.dart';
import 'package:driver/utils/address_format.dart';
import 'package:driver/utils/document_verification.dart';
import 'package:driver/utils/region_service.dart';
import 'package:driver/app/cab_screen/widget/cab_ride_extras.dart';
import 'package:driver/app/chat_screens/chat_screen.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/controllers/cab_dashboard_controller.dart';
import 'package:driver/controllers/cab_home_controller.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/themes/theme_controller.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart' as flutterMap;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:get/get.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:pin_code_fields/pin_code_fields.dart';
import 'package:driver/widget/account_mark_of.dart';

/// Archetype A/B/C – full-bleed map with a docked [DsMapPanel] that switches
/// between the incoming request card, the live-trip panel and nothing.
class CabHomeScreen extends StatelessWidget {
  const CabHomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final themeController = Get.find<ThemeController>();
    final dashController = Get.put(CabDashBoardController());
    return GetX(
      init: CabHomeController(),
      builder: (controller) {
        final c = context.dsColors;
        return Scaffold(
          backgroundColor: c.background,
          body: controller.isLoading.value
              ? const _CabHomeSkeleton()
              // The verification gate never hides a ride already being worked
              // (assigned or accepted earlier), nor a pending ride assigned to
              // this driver: it replaced the whole screen.
              : !controller.shouldShowOrderSheet && !controller.showRequestSheet && DocumentVerification.isPending(Constant.userModel)
              ? Obx(() {
                  // The isDark read is what re-runs this branch on theme change.
                  themeController.isDark.value;
                  return _documentPendingView(context);
                })
              // The panel's height reaches the map (DsMapInset): its controls
              // stay above the panel, and a minimized panel frees the map.
              : DsMapPanelArea(
                  map: _mapLayer(context, controller),
                  overlays: [
                    // Wallet / owner-wallet warning over the map.
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: SafeArea(
                        bottom: false,
                        child: Obx(() {
                          final user = dashController.userModel.value;
                          final controllerOwner = controller.ownerModel.value;

                          final num wallet = user.walletAmount ?? 0.0;
                          final num ownerWallet = controllerOwner.walletAmount ?? 0.0;
                          final String? ownerId = user.ownerId;

                          final num minDeposit = double.parse(Constant.minimumDepositToRideAccept);
                          // A company's driver works on the company's wallet, held to the owner
                          // minimum — the threshold the owner's home screen and Accept use.
                          final num ownerMinDeposit = double.tryParse(Constant.ownerMinimumDepositToRideAccept) ?? 0;

                          // 🧠 Logic:
                          // If individual driver → check driver's own wallet
                          // If owner driver → check owner's wallet
                          if ((ownerId == null || ownerId.isEmpty) && wallet < minDeposit) {
                            // Individual driver case
                            return Padding(
                              padding: const EdgeInsets.all(DsSpace.md),
                              child: DsInlineAlert(
                                tone: DsTone.danger,
                                icon: Icons.account_balance_wallet_outlined,
                                message:
                                    "You must have at least @amount in your wallet to receive orders".trParams({'amount': Constant.amountShow(amount: Constant.minimumDepositToRideAccept.toString())}),
                              ),
                            );
                          } else if (ownerId != null && ownerId.isNotEmpty && ownerWallet < ownerMinDeposit) {
                            // Owner-driver case
                            return Padding(
                              padding: const EdgeInsets.all(DsSpace.md),
                              child: DsInlineAlert(
                                tone: DsTone.danger,
                                icon: Icons.account_balance_wallet_outlined,
                                message: "Your owner doesn't have the minimum wallet amount to receive orders. Please contact your owner.".tr,
                              ),
                            );
                          } else {
                            return const SizedBox();
                          }
                        }),
                      ),
                    ),
                  ],
                  panel: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.88),
                    child: SingleChildScrollView(
                      reverse: true,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // A pending ride assigned to this driver, or a new
                          // request for a verified driver who is online.
                          Obx(() => controller.showRequestSheet ? showDriverBottomSheet(context, controller) : Container()),
                          Obx(() => controller.shouldShowOrderSheet ? buildOrderActionsCard(context, controller) : const SizedBox()),
                          // Obx(
                          //   () => controller.currentOrder.value.id != null && controller.currentOrder.value.status != Constant.driverPending
                          //       ? buildOrderActionsCard(isDark, controller)
                          //       : Container(),
                          // ),
                        ],
                      ),
                    ),
                  ),
                ),
        );
      },
    );
  }

  /// Archetype L – verification still pending.
  Widget _documentPendingView(BuildContext context) {
    return Center(
      child: DsResponsive(
        // Fill the Center, and center the content inside it.
        alignment: Alignment.center,
        padded: true,
        maxWidth: 480,
        child: SingleChildScrollView(
          child: DsEmptyState(
            tone: DsTone.warning,
            illustration: SvgPicture.asset("assets/icons/ic_document.svg"),
            title: "Document Verification in Pending".tr,
            message: "Your documents are being reviewed. We will notify you once the verification is complete.".tr,
            actionLabel: "View Status".tr,
            actionIcon: Icons.arrow_forward_rounded,
            onAction: () async {
              CabDashBoardController dashBoardController = Get.put(CabDashBoardController());
              dashBoardController.drawerIndex.value = 4;
            },
          ),
        ),
      ),
    );
  }

  /// The map (or the external-navigation placeholder) exactly as before – only
  /// the recenter control is restyled.
  Widget _mapLayer(BuildContext context, CabHomeController controller) {
    final c = context.dsColors;
    final t = context.dsText;
    if (Constant.mapType == "inappmap") {
      return Stack(
        children: [
          Constant.selectedMapType == "osm"
              ? flutterMap.FlutterMap(
                  mapController: controller.osmMapController,
                  options: flutterMap.MapOptions(initialCenter: controller.current.value, initialZoom: 16),
                  children: [
                    flutterMap.TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.app.spideli.driver.services'),
                    // GetBuilder works inside flutter_map's LayoutBuilder; Obx does not
                    GetBuilder<CabHomeController>(builder: (c) => flutterMap.MarkerLayer(markers: c.osmMarkers)),
                    GetBuilder<CabHomeController>(
                      builder: (c) {
                        if (c.routePoints.isNotEmpty && c.currentOrder.value.id != null) {
                          return flutterMap.PolylineLayer(
                            polylines: [flutterMap.Polyline(points: c.routePoints, strokeWidth: 7.0, color: DsColors.of(context).brand)],
                          );
                        }
                        return const SizedBox.shrink();
                      },
                    ),
                  ],
                )
              : _googleMap(controller),
          if (Constant.mapType == "inappmap" && Constant.selectedMapType == "osm")
            PositionedDirectional(
              top: MediaQuery.paddingOf(context).top + DsSpace.xxl,
              end: DsSpace.lg,
              child: DsMapButton(
                icon: Icons.my_location_rounded,
                semanticLabel: 'My location'.tr,
                onPressed: () {
                  try {
                    controller.animateToSource();
                  } catch (e) {
                    // ignore
                  }
                },
              ),
            ),
        ],
      );
    }

    final String mapName = Constant.mapType == "google"
        ? "Google Map".tr
        : Constant.mapType == "googleGo"
        ? "Google Go".tr
        : Constant.mapType == "waze"
        ? "Waze Map".tr
        : Constant.mapType == "mapswithme"
        ? "MapsWithMe Map".tr
        : Constant.mapType == "yandexNavi"
        ? "VandexNavi Map".tr
        : Constant.mapType == "yandexMaps"
        ? "Vandex Map".tr
        : "";
    return Container(
      color: c.background,
      alignment: Alignment.center,
      child: DsResponsive(
        padded: true,
        maxWidth: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: DsFadeSlideIn.stagger([
              SvgPicture.asset("assets/images/ic_location_map.svg"),
              const DsGap(DsSpace.xl),
              Text("Navigate with @map".trParams({'map': mapName}), textAlign: TextAlign.center, style: t.headline),
              const DsGap(DsSpace.sm),
              Text("Find your destination easily: one tap opens @map for seamless navigation.".trParams({'map': mapName}), textAlign: TextAlign.center, style: t.bodySecondary),
              const DsGap(DsSpace.xxxl),
              DsButton.primary(
                label: "Open @map".trParams({'map': mapName}),
                icon: Icons.navigation_rounded,
                size: DsButtonSize.lg,
                expand: true,
                onPressed: () async {
                  if (controller.currentOrder.value.id != null) {
                    if (controller.currentOrder.value.status != Constant.driverPending) {
                      // The maps title is the cleaned address (`.toString()`
                      // of a missing one was the word "null"), and a point
                      // without a position searches that address instead.
                      if (controller.currentOrder.value.status == Constant.orderShipped) {
                        Utils.redirectMap(
                          name: AddressFormat.clean(controller.currentOrder.value.sourceLocationName),
                          latitude: controller.currentOrder.value.sourceLocation?.latitude ?? 0.0,
                          longLatitude: controller.currentOrder.value.sourceLocation?.longitude ?? 0.0,
                          address: controller.currentOrder.value.sourceLocationName,
                        );
                      } else if (controller.currentOrder.value.status == Constant.orderInTransit) {
                        Utils.redirectMap(
                          name: AddressFormat.clean(controller.currentOrder.value.destinationLocationName),
                          latitude: controller.currentOrder.value.destinationLocation?.latitude ?? 0.0,
                          longLatitude: controller.currentOrder.value.destinationLocation?.longitude ?? 0.0,
                          address: controller.currentOrder.value.destinationLocationName,
                        );
                      }
                    } else {
                      Utils.redirectMap(
                        name: AddressFormat.clean(controller.currentOrder.value.sourceLocationName),
                        latitude: controller.currentOrder.value.sourceLocation?.latitude ?? 0.0,
                        longLatitude: controller.currentOrder.value.sourceLocation?.longitude ?? 0.0,
                        address: controller.currentOrder.value.sourceLocationName,
                      );
                    }
                  }
                },
              ),
            ]),
          ),
        ),
      ),
    );
  }

  /// The Google map, padded by the docked panel's height ([DsMapInset]) so
  /// the zoom / my-location controls and the logo stay visible above it.
  /// Every observable is read here, while the GetX builder runs, so the map
  /// keeps rebuilding on marker / route changes; only the padding is read
  /// later, by the Builder.
  Widget _googleMap(CabHomeController controller) {
    final polylines = Set<Polyline>.of(controller.polyLines.values);
    final markers = controller.markers.values.toSet();
    final initialTarget = LatLng(
      controller.current.value.latitude != 0.0 ? controller.current.value.latitude : (Constant.locationDataFinal?.latitude ?? 0.0),
      controller.current.value.longitude != 0.0 ? controller.current.value.longitude : (Constant.locationDataFinal?.longitude ?? 0.0),
    );
    return Builder(
      builder: (context) => GoogleMap(
        onMapCreated: (mapController) {
          controller.mapController = mapController;
          final lat = controller.current.value.latitude != 0.0 ? controller.current.value.latitude : (Constant.locationDataFinal?.latitude ?? 0.0);
          final lng = controller.current.value.longitude != 0.0 ? controller.current.value.longitude : (Constant.locationDataFinal?.longitude ?? 0.0);
          controller.mapController!.animateCamera(
            CameraUpdate.newCameraPosition(CameraPosition(target: LatLng(lat, lng), zoom: 15, bearing: double.parse('${controller.driverModel.value.rotation ?? '0.0'}'))),
          );
        },
        myLocationEnabled: true,
        myLocationButtonEnabled: true,
        mapType: MapType.normal,
        zoomControlsEnabled: true,
        padding: EdgeInsets.only(bottom: DsMapInset.bottomOf(context)),
        polylines: polylines,
        markers: markers,
        initialCameraPosition: CameraPosition(zoom: 15, target: initialTarget),
      ),
    );
  }

  /// Opens the ride chat with the customer (same arguments as the chat buttons).
  Future<void> openCustomerChat(CabHomeController controller) async {
    ShowToastDialog.showLoader("Please wait".tr);
    UserModel? customer = await FireStoreUtils.getUserProfile(controller.currentOrder.value.authorID.toString());
    UserModel? driver = await FireStoreUtils.getUserProfile(controller.currentOrder.value.driverId.toString());
    ShowToastDialog.closeLoader();
    if (customer == null || driver == null) return;
    Get.to(
      const ChatScreen(),
      arguments: {
        "senderName": driver.fullName(),
        "receivedName": customer.fullName(),
        "orderId": controller.currentOrder.value.id,
        "senderId": driver.id,
        "receivedId": customer.id,
        "receivedProfileUrl": customer.profilePictureURL ?? "",
        "senderProfileUrl": driver.profilePictureURL ?? "",
        "token": customer.fcmToken,
        "chatType": Constant.userRoleDriver,
      },
    );
  }

  /// Chat entry used by the destination / live-trip rows (unchanged arguments).
  Future<void> _openChat(CabHomeController controller) async {
    ShowToastDialog.showLoader("Please wait".tr);

    UserModel? customer = await FireStoreUtils.getUserProfile(controller.currentOrder.value.authorID.toString());
    UserModel? driver = await FireStoreUtils.getUserProfile(controller.currentOrder.value.driverId.toString());

    ShowToastDialog.closeLoader();

    if (customer == null || driver == null) {
      ShowToastDialog.showToast("User not found".tr);
      return;
    }

    Get.to(
      const ChatScreen(),
      arguments: {
        "senderName": driver.fullName(),
        "receivedName": customer.fullName(),
        "orderId": controller.currentOrder.value.id,
        "senderId": driver.id,
        "receivedId": customer.id,
        "receivedProfileUrl": customer.profilePictureURL ?? "",
        "senderProfileUrl": driver.profilePictureURL ?? "",
        "token": customer.fcmToken,
        "chatType": Constant.userRoleDriver,
      },
    );
  }

  /// Archetype B – incoming ride request.
  Widget showDriverBottomSheet(BuildContext context, CabHomeController controller) {
    final order = controller.currentOrder.value;
    final metrics = <DsTripMetric>[
      DsTripMetric(icon: Icons.route_rounded, value: "${(double.tryParse('${order.distance ?? ''}') ?? 0).toStringAsFixed(2)} ${Constant.distanceType.tr}", label: "Trip Distance".tr),
      if (!(order.tipAmount == null || order.tipAmount!.isEmpty || (double.tryParse(order.tipAmount.toString()) ?? 0) <= 0))
        DsTripMetric(
          icon: Icons.volunteer_activism_outlined,
          value: Constant.amountShow(currency: RegionService.currencyForRecord(order.regionId), amount: order.tipAmount),
          label: "Tips".tr,
        ),
      DsTripMetric(icon: Icons.local_taxi_rounded, value: order.rideType ?? '', label: "Ride Type".tr),
    ];

    return DsMapPanel(
      showHandle: false,
      padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.sm, DsSpace.lg, DsSpace.lg),
      // Minimizable to a slim "New ride request" bar; a different request
      // opens the panel again.
      storageId: 'cab.request',
      stateKey: 'request|${order.id}',
      collapsedHeader: _requestBar(context, label: "New ride request".tr, trailing: metrics.first.value),
      child: DsRequestCard(
        margin: EdgeInsets.zero,
        title: "New ride request".tr,
        section: DsSection.cab,
        sectionLabel: "Cab".tr,
        stops: [
          DsRouteStop(
            kind: DsStopKind.pickup,
            label: order.author?.fullName() ?? '',
            labelBadge: RecordBadge(id: order.authorID, size: 14),
            address: AddressFormat.orPlaceholder(order.sourceLocationName),
          ),
          DsRouteStop(kind: DsStopKind.drop, label: "Destination".tr, address: AddressFormat.orPlaceholder(order.destinationLocationName)),
        ],
        metrics: metrics,
        extra: CabRideExtras.hasContent(order)
            ? ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: SingleChildScrollView(
                  child: CabRideExtras(order: order, isDark: context.dsIsDark),
                ),
              )
            : null,
        rejectLabel: "Reject".tr,
        onReject: () {
          controller.rejectWithReason();
        },
        acceptLabel: "Accept".tr,
        onAccept: () {
          if (controller.driverModel.value.ownerId != null && controller.driverModel.value.ownerId!.isNotEmpty) {
            // A company's driver accepts on the OWNER's wallet, held to the
            // owner minimum (`ownerMinimumDepositToRideAccept`): the threshold
            // the owner's home screen warns about, the parcel module's Accept
            // checks, and this message quotes. The check used the independent
            // driver's minimum instead, so the two disagreed.
            final num? ownerWallet = controller.ownerModel.value.walletAmount;
            if (ownerWallet != null && ownerWallet >= (double.tryParse(Constant.ownerMinimumDepositToRideAccept) ?? 0)) {
              controller.acceptOrder();
            } else {
              // The key (and every translation) holds `{amount}`; GetX's
              // trParams only replaces `@amount`, so the toast used to show
              // the placeholder instead of the minimum.
              ShowToastDialog.showToast(
                "Your owner has to maintain minimum {amount} wallet balance to accept the cab booking. Please contact your owner"
                    .tr
                    .replaceAll('{amount}', Constant.amountShow(amount: Constant.ownerMinimumDepositToRideAccept)),
              );
            }
          } else {
            // Independent driver (no company): their OWN wallet is the one that
            // has to hold the minimum. `walletAmount!` threw here while the
            // user snapshot was still loading, so the button did nothing.
            final num wallet = controller.driverModel.value.walletAmount ?? 0;
            if (wallet >= double.parse(Constant.minimumDepositToRideAccept)) {
              controller.acceptOrder();
            } else {
              ShowToastDialog.showToast(
                "You must have at least @amount in your wallet to receive orders".trParams({'amount': Constant.amountShow(amount: Constant.minimumDepositToRideAccept.toString())}),
              );
            }
          }
        },
      ),
    );
  }

  /// Slim bar of a minimized request panel: pulsing "new request" chip and
  /// one figure (distance) so the driver still sees what is waiting.
  Widget _requestBar(BuildContext context, {required String label, String? trailing}) {
    final t = context.dsText;
    return Row(
      children: [
        Expanded(
          child: Align(alignment: AlignmentDirectional.centerStart, child: DsStatusChip(label: label, tone: DsTone.warning, pulse: true)),
        ),
        if (trailing != null && trailing.isNotEmpty) ...[
          const DsGap(DsSpace.sm),
          Text(trailing, maxLines: 1, style: t.titleSm.w700.tabular),
        ],
      ],
    );
  }

  /// Archetype C – live trip panel.
  Widget buildOrderActionsCard(BuildContext context, CabHomeController controller) {
    final c = context.dsColors;
    final t = context.dsText;
    final order = controller.currentOrder.value;

    // What the customer's bill shows, platform fee included. Reads amounts
    // with tryParse: a ride written by the panel without `subTotal` /
    // `discount` threw here, in build, and the live-trip panel never appeared.
    final double totalAmount = controller.rideTotal(order);

    final bool atPickup = order.status == Constant.orderShipped || order.status == Constant.driverAccepted;

    final callOrChatButton = DsIconButton(
      icon: order.writtenCommunicationOnly == true ? Icons.chat_bubble_outline_rounded : Icons.call_outlined,
      semanticLabel: order.writtenCommunicationOnly == true ? "Chat with customer".tr : "Call customer".tr,
      variant: DsIconButtonVariant.brand,
      onPressed: () {
        if (controller.currentOrder.value.writtenCommunicationOnly == true) {
          openCustomerChat(controller);
        } else {
          Constant.makePhoneCall(controller.currentOrder.value.author?.phoneNumber ?? '');
        }
      },
    );
    final chatButton = DsIconButton(icon: Icons.forum_outlined, semanticLabel: "Chat with customer".tr, variant: DsIconButtonVariant.tonal, onPressed: () => _openChat(controller));

    final actionLabel = atPickup
        ? Constant.enableOTPTripStart
              ? "Verify Code to customer".tr
              : "Pickup Customer".tr
        : "Complete Ride".tr;

    return DsMapPanel(
      padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.sm, DsSpace.lg, DsSpace.lg),
      // Minimized it keeps the status and the fare; the next status (pickup
      // → in transit) opens it again so the new action is seen.
      storageId: 'cab.trip',
      stateKey: '${order.id}|${order.status}',
      header: Row(
        children: [
          Expanded(
            child: DsStatusChip(label: (order.status ?? '').tr, status: order.status, pulse: true),
          ),
          Text(
            Constant.amountShow(currency: RegionService.currencyForRecord(order.regionId), amount: totalAmount.toString()),
            style: t.titleSm.w700.tabular,
          ),
        ],
      ),
      actions: DsSlideToConfirm(
        label: actionLabel,
        icon: atPickup ? Icons.person_pin_circle_outlined : Icons.flag_rounded,
        tone: atPickup ? DsTone.brand : DsTone.success,
        onConfirmed: () async {
          if (controller.currentOrder.value.status == Constant.orderShipped || controller.currentOrder.value.status == Constant.driverAccepted) {
            showVerifyPassengerDialog(Get.context!, controller);
          } else {
            // The trip ends here: the real minutes and the final fare (client point 103).
            final bool tripEndRecorded = await controller.recordTripEnd();
            if (!tripEndRecorded) {
              // Not recorded (no connection, said so), or a slide still running:
              // nothing completes until the trip end is recorded.
            } else if ((controller.currentOrder.value.paymentMethod ?? '').toLowerCase() == "cod") {
              showConfirmCashPaymentDialog(
                Get.context!,
                finalFare: controller.currentOrder.value.trafficPricing == null
                    ? null
                    : Constant.amountShow(currency: RegionService.currencyForRecord(controller.currentOrder.value.regionId), amount: controller.rideTotal(controller.currentOrder.value).toString()),
                onConfirm: () {
                  controller.completeRide();
                },
              );
            } else if (controller.currentOrder.value.paymentStatus == true) {
              controller.completeRide();
            } else {
              ShowToastDialog.showToast("Customer payment is pending".tr);
            }
          }
        },
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.48),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (atPickup)
                Row(
                  children: [
                    DsIconWell(icon: Icons.person_outline_rounded, tone: DsTone.brand),
                    const DsGap(DsSpace.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          RecordName(id: order.authorID, name: order.author?.fullName() ?? '', maxLines: 2, style: t.titleSm),
                          Text(AddressFormat.orPlaceholder(order.sourceLocationName), style: t.bodySm),
                        ],
                      ),
                    ),
                    // F33: no call or chat with a deleted customer.
                    UnlessDeleted(
                      id: order.authorID,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const DsGap(DsSpace.sm),
                          callOrChatButton,
                          const DsGap(DsSpace.sm),
                          chatButton,
                        ],
                      ),
                    ),
                  ],
                )
              else
                DsRouteStops(
                  stops: [
                    DsRouteStop(
                      kind: DsStopKind.pickup,
                      label: order.author?.fullName() ?? '',
                      labelBadge: RecordBadge(id: order.authorID, size: 14),
                      address: AddressFormat.orPlaceholder(order.sourceLocationName),
                      // F33: no call or chat with a deleted customer.
                      trailing: UnlessDeleted(id: order.authorID, child: callOrChatButton),
                    ),
                    DsRouteStop(
                      kind: DsStopKind.drop,
                      label: "Destination".tr,
                      address: AddressFormat.orPlaceholder(order.destinationLocationName),
                      trailing: UnlessDeleted(id: order.authorID, child: chatButton),
                    ),
                  ],
                ),
              if (CabRideExtras.hasContent(order)) ...[
                const DsGap(DsSpace.md),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: SingleChildScrollView(
                    child: CabRideExtras(
                      order: order,
                      isDark: context.dsIsDark,
                      // Stops are reached after the customer is picked up.
                      onStopReached: order.status == Constant.orderInTransit ? (index) => controller.markStopReached(index) : null,
                    ),
                  ),
                ),
              ],
              const DsGap(DsSpace.md),
              const DsDivider(spacing: DsSpace.xs),
              DsInfoRow(label: "Payment Type".tr, value: (order.paymentMethod ?? '').toLowerCase() == "cod" ? "Cash on delivery".tr : "payment_type_online".tr),
              DsInfoRow(label: "Ride Type".tr, value: order.rideType ?? ''),
              // The part of the fare the traffic added (client point 103).
              if (TrafficBill.chargeOf(order.trafficPricing) > 0)
                DsInfoRow(
                  label: "Traffic charge".tr,
                  value: Constant.amountShow(currency: RegionService.currencyForRecord(order.regionId), amount: TrafficBill.chargeOf(order.trafficPricing).toString()),
                ),
              if ((order.paymentMethod ?? '').toLowerCase() == "cod")
                DsInfoRow(
                  label: "Collect Payment from customer".tr,
                  value: Constant.amountShow(currency: RegionService.currencyForRecord(order.regionId), amount: totalAmount.toString()),
                  emphasize: true,
                ),
              if (!(order.tipAmount == null || order.tipAmount!.isEmpty || (double.tryParse(order.tipAmount.toString()) ?? 0) <= 0))
                DsInfoRow(
                  label: "Tips".tr,
                  value: Constant.amountShow(currency: RegionService.currencyForRecord(order.regionId), amount: order.tipAmount),
                  valueTone: DsTone.success,
                ),
              if (atPickup)
                Align(
                  alignment: Alignment.centerRight,
                  child: DsButton.ghost(label: "Cancel ride".tr, icon: Icons.cancel_outlined, size: DsButtonSize.sm, color: c.dangerStrong, onPressed: () => controller.cancelAcceptedRide()),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void showVerifyPassengerDialog(BuildContext context, CabHomeController controller) {
    if (Constant.enableOTPTripStart == false) {
      controller.onRideStatus();
      return;
    }
    PinInputController otpController = PinInputController();
    final c = DsColors.of(context);

    Get.dialog(
      DsDialog(
        title: "Verify Passenger".tr,
        message: "Enter the OTP shared by the customer to begin the trip".tr,
        icon: Icons.password_rounded,
        content: MaterialPinField(
          length: 4,
          pinController: otpController,
          keyboardType: TextInputType.phone,
          enableAutofill: true,
          autofillHints: const [AutofillHints.oneTimeCode],
          hintCharacter: "-",
          theme: MaterialPinTheme(
            cellSize: const Size(50, 50),
            shape: MaterialPinShape.outlined,
            borderRadius: DsRadius.brMd,
            textStyle: DsTypography.title.copyWith(color: c.textPrimary),
            hintStyle: DsTypography.title.copyWith(color: c.textMuted),
            fillColor: c.surfaceAlt,
            borderColor: c.border,
            focusedBorderColor: c.brand,
            cursorColor: c.brand,
          ),
          onChanged: (value) {},
          onCompleted: (pin) async {
            // OTP completed
          },
        ),
        secondaryLabel: "Cancel".tr,
        onSecondary: () {
          Get.back();
        },
        primaryLabel: "Start Ride".tr,
        onPrimary: () async {
          if (otpController.text.length < 4) {
            ShowToastDialog.showToast("Please enter valid OTP".tr);
            return;
          }
          if (otpController.text != controller.currentOrder.value.otpCode) {
            ShowToastDialog.showToast("Please enter valid OTP".tr);
            return;
          }
          controller.onRideStatus();
        },
      ),
      barrierDismissible: true,
    );
  }

  void showConfirmCashPaymentDialog(BuildContext context, {required VoidCallback onConfirm, String? finalFare}) {
    Get.dialog(
      DsDialog(
        title: "Confirm Cash Payment".tr,
        message: finalFare == null ? "Are you sure you received the cash from the passenger?".tr : "cash_final_fare".trParams({'amount': finalFare}),
        icon: Icons.payments_outlined,
        tone: DsTone.success,
        secondaryLabel: "Cancel".tr,
        onSecondary: () {
          Get.back();
        },
        primaryLabel: "Complete Ride".tr,
        onPrimary: () {
          Get.back();
          onConfirm();
        },
      ),
      barrierDismissible: false,
    );
  }
}

/// Map-shaped skeleton: a shimmering surface with a panel placeholder.
class _CabHomeSkeleton extends StatelessWidget {
  const _CabHomeSkeleton();

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    return Stack(
      children: [
        Positioned.fill(
          child: DsShimmer(child: Container(color: c.shimmerBase)),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: DsMapPanel(
            showHandle: false,
            collapsible: false,
            child: DsShimmer(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [DsSkeleton.line(width: 160, height: 16), const DsGap(DsSpace.md), DsSkeleton.box(height: 72), const DsGap(DsSpace.md), DsSkeleton.box(height: 56)],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
