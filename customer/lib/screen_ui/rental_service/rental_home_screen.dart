import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/rental_days.dart';
import 'package:customer/screen_ui/widgets/gateway_availability.dart';
import 'package:customer/screen_ui/widgets/order_ui.dart';

import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/rental_package_model.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateways.dart';
import 'package:customer/screen_ui/notification_center/notification_bell.dart';
import 'package:customer/screen_ui/service_home_screen/service_list_screen.dart';
import 'package:customer/screen_ui/cab_service_screens/widget/service_verified.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../controllers/rental_home_controller.dart';
import '../../models/rental_vehicle_type.dart';
import '../../themes/show_toast_dialog.dart';
import '../../utils/utils.dart';
import '../../widget/osm_map/map_picker_page.dart';
import '../../widget/place_picker/location_picker_screen.dart';
import '../../widget/place_picker/selected_location_model.dart';
import '../auth_screens/login_screen.dart';
import '../multi_vendor_service/wallet_screen/wallet_screen.dart';
import '../parcel_service/home_parcel_screen.dart' show BannerView;

import 'package:google_maps_flutter/google_maps_flutter.dart' as latlong;

import 'widget/rental_common_widgets.dart';
import 'package:customer/screen_ui/service_home_screen/service_switch_button.dart';

/// Rental home (archetype A — service home): a gradient hero with the greeting,
/// an overlapping "pickup + when" card, then the vehicle types as media cards.
/// The Continue action sits in a sticky bar and opens the package sheet.
class RentalHomeScreen extends StatelessWidget {
  const RentalHomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return GetX(
      init: RentalHomeController(),
      builder: (controller) {
        final bool loading = controller.isLoading.value;
        final List<RentalVehicleType> vehicleTypes = controller.vehicleTypes.toList();
        final String? selectedTypeId = controller.selectedVehicleType.value?.id;
        final String whenLabel = Constant.formatTimestamp(Timestamp.fromDate(controller.selectedDate.value));
        return DsScaffold.hero(
          onBack: () {
            log(":: Login  :: 22");
            Get.offAll(const ServiceListScreen());
          },
          hero: const _RentalHero(),
          actions: const [ServiceSwitchButton(color: Colors.white), NotificationBell(color: Colors.white)],
          heroOverlap: _TripCard(controller: controller, whenLabel: whenLabel),
          slivers: [
            if (loading)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.only(top: DsSpace.xxl),
                  child: DsSkeletonList(itemCount: 4),
                ),
              )
            else
              DsSliverResponsive(
                maxWidth: DsLayout.wideMax,
                top: DsSpace.xl,
                bottom: DsSpace.xxl,
                sliver: SliverList.list(
                  children: [
                    DsSectionHeader(
                      title: "Select Your Vehicle Type".tr,
                      icon: Icons.directions_car_filled_outlined,
                      padding: const EdgeInsets.only(bottom: DsSpace.md),
                    ),
                    for (int i = 0; i < vehicleTypes.length; i++)
                      DsFadeSlideIn(
                        index: i,
                        child: _VehicleTypeCard(
                          vehicleType: vehicleTypes[i],
                          selected: selectedTypeId == vehicleTypes[i].id,
                          onTap: () {
                            controller.selectedVehicleType.value = controller.vehicleTypes[i];
                          },
                        ),
                      ),
                    if (controller.bannerBottomHome.isNotEmpty) Padding(padding: const EdgeInsets.only(top: DsSpace.lg), child: BannerView(bannerList: controller.bannerBottomHome)),
                  ],
                ),
              ),
          ],
          bottomBar: loading
              ? null
              : DsStickyBar(
                  child: DsButton.primary(
                    label: "Continue".tr,
                    trailingIcon: Icons.arrow_forward_rounded,
                    size: DsButtonSize.lg,
                    expand: true,
                    onPressed: () async {
                      final sourceText = controller.sourceTextEditController.value.text.trim();
                      if (Constant.userModel == null) {
                        ShowToastDialog.showToast("Please login to continue".tr);
                        return;
                      }
                      if (sourceText.isEmpty) {
                        ShowToastDialog.showToast("Please select source location".tr);
                        return;
                      }

                      if (controller.selectedVehicleType.value == null) {
                        ShowToastDialog.showToast("Please select a vehicle type".tr);
                        return;
                      }

                      await controller.getRentalPackage();

                      if (controller.rentalPackages.isEmpty) {
                        ShowToastDialog.showToast("No preference available for the selected vehicle type".tr);
                        return;
                      }

                      // Open bottom sheet if packages exist
                      Get.bottomSheet(selectPreferences(controller), isScrollControlled: true, backgroundColor: Colors.transparent);
                    },
                  ),
                ),
        );
      },
    );
  }

  Widget selectPreferences(RentalHomeController controller) {
    // A package by the day opens its days panel under it: taller from the start.
    final bool anyByTheDay = controller.rentalPackages.any((p) => p.isDaily);
    return DraggableScrollableSheet(
      initialChildSize: anyByTheDay ? 0.6 : 0.40,
      minChildSize: 0.40,
      maxChildSize: 0.7,
      expand: false,
      builder: (context, scrollController) {
        // Built lazily: its own observer so package selection repaints.
        return DsObserve(
          builder: (context) => RentalSheetShell(
            title: "Select Preferences".tr,
            showClose: false,
            footer: DsButton.primary(
              label: "Continue".tr,
              size: DsButtonSize.lg,
              expand: true,
              onPressed: () {
                Get.bottomSheet(paymentBottomSheet(controller), isScrollControlled: true, backgroundColor: Colors.transparent);
              },
            ),
            child: ListView.builder(
              controller: scrollController,
              padding: EdgeInsets.zero,
              itemCount: controller.rentalPackages.length,
              itemBuilder: (context, index) {
                final package = controller.rentalPackages[index];
                return Obx(() {
                  final bool selected = controller.selectedPackage.value?.id == package.id;
                  final Widget tile = _PackageTile(
                    name: package.name ?? "",
                    description: package.description ?? "",
                    // By the day (client point 112): the price per day and the km per day.
                    price: package.isDaily
                        ? "@value / day".trParams({'value': Constant.amountShow(amount: RentalDays.times(package.baseFare, 1), currency: controller.quoteCurrency)})
                        : Constant.amountShow(amount: package.baseFare.toString(), currency: controller.quoteCurrency),
                    kmPerDay: package.isDaily ? "@value / day".trParams({'value': "${RentalDays.times(package.includedDistance, 1)} ${Constant.distanceType}"}) : null,
                    selected: selected,
                    onTap: () => controller.selectPackage(package),
                  );
                  if (!selected || !package.isDaily) return tile;
                  // Read here, inside this observer, so the panel follows them.
                  final int days = controller.rentalDays.value;
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      tile,
                      _DaysPanel(
                        package: package,
                        days: days,
                        pickup: controller.selectedDate.value,
                        currency: controller.quoteCurrency,
                        onLess: days > RentalDays.minDays(package) ? () => controller.changeDays(-1) : null,
                        onMore: days < RentalDays.maxDays(package) ? () => controller.changeDays(1) : null,
                      ),
                    ],
                  );
                });
              },
            ),
          ),
        );
      },
    );
  }

  Widget paymentBottomSheet(RentalHomeController controller) {
    return DraggableScrollableSheet(
      initialChildSize: 0.70,
      // Start height
      minChildSize: 0.30,
      // Minimum height
      maxChildSize: 0.8,
      // Maximum height
      expand: false,
      // Prevents full-screen takeover
      builder: (context, scrollController) {
        final t = context.dsText;
        // Reads of controller observables happen in this lazily-run builder.
        return DsObserve(
          builder: (context) => RentalSheetShell(
            title: "Select Payment Method".tr,
            footer: DsButton.primary(
              label: "Continue".tr,
              size: DsButtonSize.lg,
              expand: true,
              onPressed: () async {
                if (controller.selectedPaymentMethod.value.isEmpty) {
                  ShowToastDialog.showToast("Please select a payment method".tr);
                  return;
                }

                // Only check wallet if payment method is wallet
                if (controller.selectedPaymentMethod.value == "wallet") {
                  num walletAmount = controller.userModel.value.walletAmount ?? 0;
                  // The package's price, x the days for a package by the day.
                  num baseFare = controller.packagePrice;

                  if (walletAmount < baseFare) {
                    ShowToastDialog.showToast("You do not have sufficient wallet balance".tr);
                    return;
                  }
                }
                // Complete the order
                controller.completeOrder();
              },
            ),
            // Payment options list
            child: ListView(
              padding: EdgeInsets.zero,
              controller: scrollController,
              children: [
                Text("Preferred Payment".tr, style: t.overline),
                const DsGap(DsSpace.sm),

                if (controller.walletSettingModel.value.isEnabled == true || controller.cashOnDeliverySettingModel.value.isEnabled == true)
                  DsCard.outlined(
                    padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.sm),
                    child: Column(
                      children: [
                        Visibility(visible: controller.walletSettingModel.value.isEnabled == true, child: cardDecoration(controller, PaymentGateway.wallet, "assets/images/ic_wallet.png")),
                        Visibility(visible: controller.cashOnDeliverySettingModel.value.isEnabled == true, child: cardDecoration(controller, PaymentGateway.cod, "assets/images/ic_cash.png")),
                      ],
                    ),
                  ),

                if (controller.walletSettingModel.value.isEnabled == true || controller.cashOnDeliverySettingModel.value.isEnabled == true)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const DsGap(DsSpace.lg),
                      Text("Other Payment Options".tr, style: t.overline),
                      const DsGap(DsSpace.sm),
                    ],
                  ),

                // Other gateways
                DsCard.outlined(
                  padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.sm),
                  child: Column(
                    children: [
                      Visibility(visible: controller.stripeModel.value.isEnabled == true, child: cardDecoration(controller, PaymentGateway.stripe, "assets/images/stripe.png")),
                      Visibility(visible: controller.payPalModel.value.isEnabled == true, child: cardDecoration(controller, PaymentGateway.paypal, "assets/images/paypal.png")),
                      Visibility(visible: controller.payStackModel.value.isEnable == true, child: cardDecoration(controller, PaymentGateway.payStack, "assets/images/paystack.png")),
                      Visibility(visible: controller.mercadoPagoModel.value.isEnabled == true, child: cardDecoration(controller, PaymentGateway.mercadoPago, "assets/images/mercado-pago.png")),
                      Visibility(visible: controller.flutterWaveModel.value.isEnable == true, child: cardDecoration(controller, PaymentGateway.flutterWave, "assets/images/flutterwave_logo.png")),
                      Visibility(visible: controller.payFastModel.value.isEnable == true, child: cardDecoration(controller, PaymentGateway.payFast, "assets/images/payfast.png")),
                      Visibility(visible: controller.razorPayModel.value.isEnabled == true, child: cardDecoration(controller, PaymentGateway.razorpay, "assets/images/razorpay.png")),
                      Visibility(visible: controller.midTransModel.value.enable == true, child: cardDecoration(controller, PaymentGateway.midTrans, "assets/images/midtrans.png")),
                      Visibility(visible: controller.orangeMoneyModel.value.enable == true, child: cardDecoration(controller, PaymentGateway.orangeMoney, "assets/images/orange_money.png")),
                      Visibility(visible: controller.xenditModel.value.enable == true, child: cardDecoration(controller, PaymentGateway.xendit, "assets/images/xendit.png")),
                      for (final g in HostedGateways.all)
                        Visibility(visible: controller.hostedSettings[g.method]?.enable == true, child: cardDecoration(controller, PaymentGateway.values.byName(g.method), g.logo)),
                    ],
                  ),
                ),
                const DsGap(DsSpace.xl),
              ],
            ),
          ),
        );
      },
    );
  }

  /// One gateway row; a gateway that cannot charge this checkout's currency
  /// is greyed out and not selectable (GatewayAvailability).
  Widget cardDecoration(RentalHomeController controller, PaymentGateway value, String image) =>
      GatewayAvailability(method: value.name, currency: controller.quoteCurrency?.code, child: _gatewayRow(controller, value, image));

  Obx _gatewayRow(RentalHomeController controller, PaymentGateway value, String image) {
    return Obx(
      () => RentalPaymentRow(
        image: image,
        name: value.name,
        selected: controller.selectedPaymentMethod.value == value.name,
        walletAmount: value.name == "wallet"
            ? Constant.amountShow(amount: controller.userModel.value.walletAmount == null ? '0.0' : controller.userModel.value.walletAmount.toString(), currency: RegionService.customerCurrency)
            : null,
        onTap: () {
          controller.selectedPaymentMethod.value = value.name;
        },
      ),
    );
  }
}

/// Greeting (or "Login") on the gradient.
class _RentalHero extends StatelessWidget {
  const _RentalHero();

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Constant.userModel == null
            ? InkWell(
                borderRadius: DsRadius.brXs,
                onTap: () {
                  Get.offAll(const LoginScreen());
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text("Login".tr, style: t.labelSm.withColor(Colors.white)),
                      const DsGap(DsSpace.xs),
                      const Icon(Icons.arrow_forward_rounded, size: 14, color: Colors.white),
                    ],
                  ),
                ),
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: Text(Constant.userModel!.fullName(), style: t.labelSm.withColor(Colors.white.withValues(alpha: 0.88)))),
                  const SelfVerifiedBadge(size: 14, onDark: true),
                ],
              ),
        const DsGap(DsSpace.xs),
        Text("Rent a vehicle".tr, style: t.display.withColor(Colors.white)),
      ],
    );
  }
}

/// Overlapping card: pickup location picker + when to start.
class _TripCard extends StatelessWidget {
  final RentalHomeController controller;
  final String whenLabel;

  const _TripCard({required this.controller, required this.whenLabel});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    // The pickup field is read from the controller inside this child widget's
    // own build, so it needs its own observer.
    return DsObserve(
      builder: (context) => DsCard(
        padding: const EdgeInsets.all(DsSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DsTextField(
              label: "Pickup Location".tr,
              hint: "Your current location".tr,
              controller: controller.sourceTextEditController.value,
              readOnly: true,
              prefix: Padding(
                padding: const EdgeInsets.symmetric(horizontal: DsSpace.md),
                child: Icon(Icons.stop_circle_outlined, color: c.successStrong),
              ),
              suffix: const Icon(Icons.map_outlined),
              bottomSpacing: DsSpace.md,
              onTap: () async {
                if (Constant.selectedMapType == 'osm') {
                  final result = await Get.to(() => MapPickerPage());
                  if (result != null) {
                    final firstPlace = result;

                    if (Constant.checkZoneCheck(firstPlace.coordinates.latitude, firstPlace.coordinates.longitude) == true) {
                      final address = firstPlace.address;
                      final lat = firstPlace.coordinates.latitude;
                      final lng = firstPlace.coordinates.longitude;
                      controller.sourceTextEditController.value.text = address;
                      controller.departureLatLongOsm.value = latlong.LatLng(lat, lng);
                    } else {
                      ShowToastDialog.showToast("Service is unavailable at the selected address.".tr);
                    }
                  }
                } else {
                  Get.to(LocationPickerScreen())!.then((value) async {
                    if (value != null) {
                      SelectedLocationModel selectedLocationModel = value;

                      if (Constant.checkZoneCheck(selectedLocationModel.latLng!.latitude, selectedLocationModel.latLng!.longitude) == true) {
                        controller.sourceTextEditController.value.text = Utils.formatAddress(selectedLocation: selectedLocationModel);
                        controller.departureLatLong.value = latlong.LatLng(selectedLocationModel.latLng!.latitude, selectedLocationModel.latLng!.longitude);
                      } else {
                        ShowToastDialog.showToast("Service is unavailable at the selected address.".tr);
                      }
                    }
                  });
                }
              },
            ),
            DsListTile(
              title: whenLabel,
              subtitle: "Pickup time".tr,
              leadingIcon: Icons.event_rounded,
              leadingTone: DsTone.brand,
              padding: EdgeInsets.zero,
              trailing: Text("Change".tr, style: t.link),
              onTap: () => controller.pickDateTime(context),
            ),
          ],
        ),
      ),
    );
  }
}

/// One selectable vehicle type with its icon, name and description.
class _VehicleTypeCard extends StatelessWidget {
  final RentalVehicleType vehicleType;
  final bool selected;
  final VoidCallback onTap;

  const _VehicleTypeCard({required this.vehicleType, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      borderColor: selected ? c.brand : null,
      color: selected ? c.brandSoft : null,
      semanticLabel: vehicleType.name ?? '',
      onTap: onTap,
      child: Row(
        children: [
          DsImage(url: vehicleType.rentalVehicleIcon.toString(), height: 60, width: 60, radius: DsRadius.sm, errorIcon: Icons.directions_car_outlined),
          const DsGap(DsSpace.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text("${vehicleType.name}", style: t.titleSm),
                const DsGap(DsSpace.xxs),
                Text("${vehicleType.description}", style: t.bodySm),
              ],
            ),
          ),
          const DsGap(DsSpace.sm),
          Icon(selected ? Icons.check_circle_rounded : Icons.radio_button_off_rounded, size: 22, color: selected ? c.brand : c.textMuted),
        ],
      ),
    );
  }
}

/// One rental package inside the preferences sheet.
class _PackageTile extends StatelessWidget {
  final String name;
  final String description;
  final String price;

  /// A package by the day: its km per day ("200 km / day"), with the badge.
  final String? kmPerDay;
  final bool selected;
  final VoidCallback onTap;

  const _PackageTile({required this.name, required this.description, required this.price, this.kmPerDay, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.lg),
      borderColor: selected ? c.brand : null,
      color: selected ? c.brandSoft : null,
      semanticLabel: name,
      onTap: onTap,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: t.titleSm),
                const DsGap(DsSpace.xs),
                Text(description, style: t.bodySm),
                if (kmPerDay != null) ...[
                  const DsGap(DsSpace.sm),
                  Wrap(
                    spacing: DsSpace.sm,
                    runSpacing: DsSpace.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [const RentalByDayBadge(), Text(kmPerDay!, style: t.caption)],
                  ),
                ],
              ],
            ),
          ),
          const DsGap(DsSpace.md),
          // A long price ("1500000 FCFA / day") wraps instead of overflowing.
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: OrderUi.valueMaxWidth),
            child: Text(price, textAlign: TextAlign.end, style: t.title.tabular),
          ),
        ],
      ),
    );
  }
}

/// The days of a package by the day (client point 112), under its tile once
/// picked: a stepper from its minDays to its maxDays, the return date (pickup
/// + days x 24 h) and the price (price per day x days), before booking.
class _DaysPanel extends StatelessWidget {
  final RentalPackageModel package;
  final int days;
  final DateTime pickup;
  final CurrencyModel? currency;

  /// Null at the package's minimum / maximum.
  final VoidCallback? onLess;
  final VoidCallback? onMore;

  const _DaysPanel({required this.package, required this.days, required this.pickup, required this.currency, required this.onLess, required this.onMore});

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    final int min = RentalDays.minDays(package);
    final int max = RentalDays.maxDays(package);
    final String perDay = Constant.amountShow(amount: RentalDays.times(package.baseFare, 1), currency: currency);
    final String total = Constant.amountShow(amount: RentalDays.times(package.baseFare, days), currency: currency);
    final DateTime back = RentalDays.returnDate(pickup, days);
    return DsCard.tinted(
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.md, DsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text("Number of days".tr, style: t.titleSm),
                    if (min < max) Text("From @min to @max days".trParams({'min': '$min', 'max': '$max'}), style: t.caption),
                  ],
                ),
              ),
              const DsGap(DsSpace.sm),
              _DaysStepper(days: days, onLess: onLess, onMore: onMore),
            ],
          ),
          const DsGap(DsSpace.xs),
          OrderMoneyRow(label: "Return date".tr, value: Constant.formatTimestamp(Timestamp.fromDate(back))),
          OrderMoneyRow(label: "Price".tr, labelSuffix: "$perDay × $days", value: total),
        ],
      ),
    );
  }
}

/// The "- days +" control of a booking by the day; a button is off at the
/// package's limit.
class _DaysStepper extends StatelessWidget {
  final int days;
  final VoidCallback? onLess;
  final VoidCallback? onMore;

  const _DaysStepper({required this.days, required this.onLess, required this.onMore});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Container(
      constraints: const BoxConstraints(minHeight: 40),
      decoration: BoxDecoration(color: c.surface, borderRadius: DsRadius.brPill, border: Border.all(color: c.border)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          DsIconButton(icon: Icons.remove_rounded, semanticLabel: "Fewer days".tr, size: 32, onPressed: onLess),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 28),
            child: Text("$days", textAlign: TextAlign.center, semanticsLabel: "${'Number of days'.tr}: $days", style: t.label.tabular),
          ),
          DsIconButton(icon: Icons.add_rounded, semanticLabel: "More days".tr, size: 32, onPressed: onMore),
        ],
      ),
    );
  }
}
