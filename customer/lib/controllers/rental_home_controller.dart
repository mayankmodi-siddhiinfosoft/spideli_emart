import 'dart:developer';

import 'package:customer/models/banner_model.dart';
import 'package:customer/utils/gateway_charge.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/payment_model/hosted_gateway_settings.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateways.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/rental_days.dart';
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/models/rental_order_model.dart';
import 'package:customer/models/rental_package_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/screen_ui/rental_service/rental_conformation_screen.dart';
import 'package:customer/widget/geoflutterfire/src/geoflutterfire.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:get/get.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as latlong;
import '../constant/constant.dart';
import '../models/payment_model/cod_setting_model.dart';
import '../models/payment_model/flutter_wave_model.dart';
import '../models/payment_model/mercado_pago_model.dart';
import '../models/payment_model/mid_trans.dart';
import '../models/payment_model/orange_money.dart';
import '../models/payment_model/pay_fast_model.dart';
import '../models/payment_model/pay_stack_model.dart';
import '../models/payment_model/paypal_model.dart';
import '../models/payment_model/paytm_model.dart';
import '../models/payment_model/razorpay_model.dart';
import '../models/payment_model/stripe_model.dart';
import '../models/payment_model/wallet_setting_model.dart';
import '../models/payment_model/xendit.dart';
import '../models/rental_vehicle_type.dart';
import '../screen_ui/multi_vendor_service/wallet_screen/wallet_screen.dart';
import '../service/fire_store_utils.dart';
import '../themes/show_toast_dialog.dart';
import '../utils/preferences.dart';
import '../utils/utils.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmaps;

class RentalHomeController extends GetxController {
  RxBool isLoading = false.obs;

  // Location input
  final Rx<TextEditingController> sourceTextEditController = TextEditingController().obs;

  // Selected date
  Rx<DateTime> selectedDate = DateTime.now().obs;

  // Vehicle list + selected vehicle
  RxList<RentalVehicleType> vehicleTypes = <RentalVehicleType>[].obs;
  Rx<RentalVehicleType?> selectedVehicleType = Rx<RentalVehicleType?>(null);

  RxList<RentalPackageModel> rentalPackages = <RentalPackageModel>[].obs;
  Rx<RentalPackageModel?> selectedPackage = Rx<RentalPackageModel?>(null);

  /// Days booked with a package by the day (client point 112), kept within
  /// the selected package's minDays..maxDays (RentalDays.clampDays).
  RxInt rentalDays = 1.obs;

  /// Selects [package]; for one by the day, the days chosen so far are kept
  /// within its limits.
  void selectPackage(RentalPackageModel package) {
    selectedPackage.value = package;
    if (package.isDaily) rentalDays.value = RentalDays.clampDays(package, rentalDays.value);
  }

  /// One day more ([delta] 1) or less (-1) for the selected package by the day.
  void changeDays(int delta) {
    final RentalPackageModel? package = selectedPackage.value;
    if (package == null || !package.isDaily) return;
    rentalDays.value = RentalDays.clampDays(package, rentalDays.value + delta);
  }

  /// What the selected package costs before coupon, tax and fees: its price,
  /// or its price per day x the days chosen.
  double get packagePrice => RentalDays.priceOf(selectedPackage.value, rentalDays.value);

  Rx<UserModel> userModel = UserModel().obs;

  final RxString selectedPaymentMethod = ''.obs;

  final Rx<gmaps.LatLng> departureLatLong = gmaps.LatLng(0.0, 0.0).obs;
  final Rx<latlong.LatLng> departureLatLongOsm = latlong.LatLng(0.0, 0.0).obs;

  /// The section's "bottom" banners, at the foot of its home (client point 86).
  RxList<BannerModel> bannerBottomHome = <BannerModel>[].obs;

  Future<void> getBottomBanners() async {
    try {
      bannerBottomHome.value = await FireStoreUtils.getHomeFooterBanner();
    } catch (e) {
      log('Rental home: bottom banners not read: $e');
    }
  }

  @override
  void onInit() {
    super.onInit();
    if (Constant.userModel != null) {
      userModel.value = Constant.userModel!;
    }
    getVehicleType();
    getBottomBanners();
    fetchCurrentLocation();
  }

  void fetchCurrentLocation() async {
    try {
      Position? position = await Utils.getCurrentLocation();
      if (position != null) {
        Constant.currentLocation = position;

        // Set default coordinates for Google or OSM
        departureLatLong.value = gmaps.LatLng(position.latitude, position.longitude);
        departureLatLongOsm.value = latlong.LatLng(position.latitude, position.longitude);

        // Get readable address
        String address = await Utils.getAddressFromCoordinates(position.latitude, position.longitude);
        sourceTextEditController.value.text = address;
      }
    } catch (e) {
      ShowToastDialog.showToast("Unable to fetch current location".tr);
    }
  }

  /// Region of the rental pickup (else the customer's current region): decides
  /// the quoted prices' currency and the payment methods until a driver is
  /// assigned (spec 18.5 / 18.7).
  String? get pickupRegionId {
    final double lat = Constant.selectedMapType == 'osm' ? departureLatLongOsm.value.latitude : departureLatLong.value.latitude;
    final double lng = Constant.selectedMapType == 'osm' ? departureLatLongOsm.value.longitude : departureLatLong.value.longitude;
    return RegionService.regionAt(lat, lng) ?? RegionService.customerRegionId;
  }

  CurrencyModel? get quoteCurrency => RegionService.currencyForRecord(pickupRegionId);

  /// Fetch Vehicle Types
  Future<void> getVehicleType() async {
    isLoading.value = true;
    await FireStoreUtils.getRentalVehicleType().then((value) async {
      vehicleTypes.value = value;
      if (vehicleTypes.isNotEmpty) {
        selectedVehicleType.value = vehicleTypes[0];
        await getRentalPackage();
      }
    });
    await getPaymentSettings(regionId: pickupRegionId);
    isLoading.value = false;
  }

  /// Date Picker
  Future<void> pickDateTime(BuildContext context) async {
    final DateTime now = DateTime.now();
    final DateTime? pickedDate = await showDatePicker(context: context, initialDate: now, firstDate: DateTime(now.year, now.month, now.day), lastDate: DateTime(2100));
    if (pickedDate == null) return;
    final TimeOfDay? pickedTime = await showTimePicker(context: context, initialTime: TimeOfDay.now());
    if (pickedTime == null) return;
    final DateTime pickedDateTime = DateTime(pickedDate.year, pickedDate.month, pickedDate.day, pickedTime.hour, pickedTime.minute);
    if (!pickedDateTime.isAfter(now)) {
      ShowToastDialog.showToast("Please select a future date & time".tr);
      return;
    }

    selectedDate.value = pickedDateTime;
  }

  Future<void> getRentalPackage() async {
    await FireStoreUtils.getRentalPackage(selectedVehicleType.value!.id.toString()).then((value) {
      rentalPackages.value = value;
      if (rentalPackages.isNotEmpty) {
        // The days start again from the first package's minimum.
        rentalDays.value = 1;
        selectPackage(rentalPackages[0]);
      }
    });
  }

  void completeOrder() {
    DestinationLocation sourceLocation = DestinationLocation(
      latitude: Constant.selectedMapType == 'osm' ? departureLatLongOsm.value.latitude : departureLatLong.value.latitude,
      longitude: Constant.selectedMapType == 'osm' ? departureLatLongOsm.value.longitude : departureLatLong.value.longitude,
    );

    print("=====>");
    print(sourceTextEditController.value.text);

    RentalOrderModel rentalOrderModel = RentalOrderModel();
    // rental_orders.regionId at creation: the region the pickup resolves to,
    // if known (the Driver app writes the driver's region on accept, and
    // `FireStoreUtils.ensureRideRegion` fills it from the driver if it did not).
    rentalOrderModel.regionId = RegionService.regionAt(sourceLocation.latitude, sourceLocation.longitude);
    rentalOrderModel.id = Constant.getUuid();
    rentalOrderModel.authorID = userModel.value.id;
    rentalOrderModel.author = userModel.value;
    rentalOrderModel.rentalVehicleType = selectedVehicleType.value;
    rentalOrderModel.vehicleId = selectedVehicleType.value!.id;
    rentalOrderModel.sectionId = Constant.sectionConstantModel!.id;
    rentalOrderModel.sourceLocationName = sourceTextEditController.value.text;
    rentalOrderModel.bookingDateTime = Timestamp.fromDate(selectedDate.value);
    rentalOrderModel.paymentMethod = selectedPaymentMethod.value;
    rentalOrderModel.paymentStatus = false;
    rentalOrderModel.status = Constant.orderPlaced;
    // `rentalType`, the package and `subTotal`: by the hour as before, by the
    // day scaled to the days, with the days and the return date (client
    // point 112, RentalDays.applyBooking). Needs `bookingDateTime`, set above.
    RentalDays.applyBooking(rentalOrderModel, selectedPackage.value!, days: rentalDays.value);
    rentalOrderModel.taxSetting = Constant.orderProductTaxList;
    rentalOrderModel.createdAt = Timestamp.now();
    rentalOrderModel.sourceLocation = sourceLocation;
    rentalOrderModel.adminCommission = Constant.sectionConstantModel!.adminCommision!.amount;
    rentalOrderModel.adminCommissionType = Constant.sectionConstantModel!.adminCommision!.commissionType;
    rentalOrderModel.sourcePoint = G(
      geopoint: GeoPoint(sourceLocation.latitude ?? 0.0, sourceLocation.longitude ?? 0.0),
      geohash: Geoflutterfire().point(latitude: sourceLocation.latitude ?? 0.0, longitude: sourceLocation.longitude ?? 0.0).hash,
    );
    rentalOrderModel.zoneId = Constant.getZoneId(sourceLocation.latitude ?? 0.0, sourceLocation.longitude ?? 0.0);

    Get.back();
    Get.back();

    Get.to(() => RentalConformationScreen(), arguments: {"rentalOrderModel": rentalOrderModel});
  }

  void setDepartureMarker(double lat, double lng) {
    if (Constant.selectedMapType == 'osm') {
      departureLatLongOsm.value = latlong.LatLng(lat, lng);
    } else {
      departureLatLong.value = gmaps.LatLng(lat, lng);
    }
  }

  // final Rx<LatLng> departureLatLong = const LatLng(0.0, 0.0).obs;
  // final Rx<latlong.LatLng> departureLatLongOsm = latlong.LatLng(0.0, 0.0).obs;

  // void setDepartureMarker(double lat, double long) {
  //   if (Constant.selectedMapType == 'osm') {
  //     departureLatLongOsm.value = latlong.LatLng(lat, long);
  //   } else {
  //     departureLatLong.value = LatLng(lat, long);
  //   }
  // }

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

  /// Region the loaded payment methods were filtered for (spec 18.7).
  String? _paymentRegionId;

  /// Re-filters the payment methods for [regionId] (the pickup's region) when it
  /// differs from the loaded one, keeping the customer's current choice.
  Future<void> refreshPaymentRegion(String? regionId) async {
    if (regionId == _paymentRegionId) return;
    final String keep = selectedPaymentMethod.value;
    await getPaymentSettings(regionId: regionId);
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
      // MyCoolPay, MyPVIT, Sebpay: offered only in their own country (RegionService.gatewaySettings).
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
      } else {
        // MyCoolPay, MyPVIT, Sebpay: last, in HostedGateways' order.
        final HostedGateway? hosted = HostedGateways.all.firstWhereOrNull((g) => hostedSettings[g.method]?.enable == true && GatewayCharge.canChargeIn(g.method, regionId));
        if (hosted != null) selectedPaymentMethod.value = hosted.method;
      }
    });
  }
}
