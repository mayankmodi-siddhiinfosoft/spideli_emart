import 'package:customer/utils/maintenance_mode.dart';
import 'package:customer/utils/booking_payment.dart';
import 'package:customer/utils/gateway_request.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'dart:async';
import 'package:customer/utils/platform_fee_charge.dart';
import 'package:customer/payment/create_razor_pay_order_model.dart';
import 'package:customer/payment/rozorpay_conroller.dart';
import 'package:customer/utils/gateway_charge.dart';
import 'package:customer/utils/wallet_checkout.dart';
import 'package:customer/utils/booking_status_tabs.dart';
import 'package:customer/utils/region_service.dart';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'dart:math' as maths;
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/collection_name.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/models/cab_order_model.dart';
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
import 'package:customer/models/user_model.dart';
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
import 'package:customer/utils/preferences.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_paypal/flutter_paypal.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:uuid/uuid.dart';

import '../screen_ui/multi_vendor_service/wallet_screen/wallet_screen.dart';
import '../themes/app_them_data.dart';
import 'package:customer/utils/external_wallet.dart';

class MyCabBookingController extends GetxController {
  RxBool isLoading = true.obs;
  RxString selectedTab = "New".obs;

  RxList<CabOrderModel> cabOrder = <CabOrderModel>[].obs;

  final List<String> tabKeys = ["New", "On Going", "Completed", "Cancelled"];

  Rx<UserModel> userModel = UserModel().obs;

  @override
  Future<void> onInit() async {
    super.onInit();
    fetchParcelData();
  }

  Future<void> selectTab(String tab) async {
    selectedTab.value = tab;
  }

  Future<void> fetchParcelData() async {
    isLoading.value = true;

    if (FirebaseAuth.instance.currentUser != null) {
      await FireStoreUtils.getUserProfile(FireStoreUtils.getCurrentUid()).then((user) {
        if (user != null) {
          userModel.value = user;
        }
      });

      FireStoreUtils.getCabDriverOrders().listen((orders) {
        cabOrder.value = orders;
      });

      await getPaymentSettings();
    }

    isLoading.value = false;
  }

  List<CabOrderModel> get filteredParcelOrders => getOrdersForTab(selectedTab.value);

  List<CabOrderModel> getOrdersForTab(String tab) {
    switch (tab) {
      case "New":
        // "Driver Rejected" re-triggers the dispatch: still waiting for a driver.
        return cabOrder.where((order) => BookingStatusTabs.rideNew.contains(order.status)).toList();

      case "On Going":
        return cabOrder.where((order) => BookingStatusTabs.onGoing.contains(order.status)).toList();

      case "Completed":
        return cabOrder.where((order) => BookingStatusTabs.completed.contains(order.status)).toList();

      case "Cancelled":
        return cabOrder.where((order) => BookingStatusTabs.cancelled.contains(order.status)).toList();

      default:
        return [];
    }
  }

  /// Get localized title for UI
  String getLocalizedTabTitle(String tabKey) {
    switch (tabKey) {
      case "New":
        return "New".tr;
      case "On Going":
        return "On Going".tr;
      case "Completed":
        return "Completed".tr;
      case "Cancelled":
        return "Cancelled".tr;
      default:
        return tabKey;
    }
  }

  String formatDate(Timestamp timestamp) {
    final dateTime = timestamp.toDate();
    return DateFormat("dd MMM yyyy, hh:mm a").format(dateTime);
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

  final RxString selectedPaymentMethod = ''.obs;

  Rx<CabOrderModel> currentOrder = CabOrderModel().obs;

  Rx<CabOrderModel> selectedOrder = CabOrderModel().obs;
  RxDouble totalAmount = 0.0.obs;

  RxDouble subTotal = 0.0.obs;
  RxDouble discount = 0.0.obs;
  RxDouble taxAmount = 0.0.obs;
  RxDouble orderTaxAmount = 0.0.obs;
  RxDouble platformTaxAmount = 0.0.obs;

  /// The platform fee in [totalAmount] (0 when not charged).
  RxDouble platformFee = 0.0.obs;

  void calculateTotalAmount(CabOrderModel order) {
    subTotal.value = 0.0;
    discount.value = 0.0;
    taxAmount.value = 0.0;
    totalAmount.value = 0.0;
    platformTaxAmount.value = 0.0;
    platformFee.value = 0.0;
    orderTaxAmount.value = 0.0;

    selectedOrder.value = order;
    try {
      subTotal.value = double.tryParse(selectedOrder.value.subTotal?.toString() ?? "0") ?? 0.0;
      discount.value = double.tryParse(selectedOrder.value.discount?.toString() ?? "0") ?? 0.0;
      taxAmount.value = 0.0;

      subTotal.value = subTotal.value;

      for (var taxElement in Constant.orderProductTaxList ?? []) {
        orderTaxAmount.value += Constant.calculateTax(amount: (subTotal.value - discount.value).toString(), taxModel: taxElement);
      }

      /// ---------------- PLATFORM FEE + TAX ----------------
      // What the ride recorded when it was booked (none when the fee was
      // disabled), never today's setting.
      final PlatformFeeCharge platformCharge = PlatformFeeCharge.recorded(selectedOrder.value.platformFee, selectedOrder.value.platformTax);
      platformFee.value = platformCharge.fee;
      platformTaxAmount.value = platformCharge.taxAmount();
      taxAmount.value = orderTaxAmount.value + platformTaxAmount.value;

      totalAmount.value = (subTotal.value - discount.value) + platformFee.value + taxAmount.value;
    } catch (e) {
      ShowToastDialog.showToast("Failed to calculate total: $e");
    }
  }

  /// Payment methods for paying [order]: the ride's region, else its
  /// driver's region (spec 18.7).
  Future<void> preparePaymentFor(CabOrderModel order) async {
    // Also persists the DRIVER's region on a ride the Driver app left
    // unplaced, so paying can never leave an accepted ride without a region.
    final String? region = await FireStoreUtils.ensureRideRegion(
      collection: CollectionName.rides,
      orderId: order.id,
      driverId: order.driverId,
      currentRegionId: order.regionId,
    );
    order.regionId ??= region;
    await refreshPaymentRegion(region);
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
    if (BookingPayment.blocked(BookingPayment.rideScope(selectedOrder.value.id))) return false;
    _charged = (ride: selectedOrder.value, method: selectedPaymentMethod.value, total: totalAmount.value, subTotal: subTotal.value);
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
    final CabOrderModel ride = charged?.ride ?? selectedOrder.value;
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
        return;
      }

      // The amount charged and the price it was worked out from.
      final double paidTotal = charged?.total ?? totalAmount.value;
      final double paidSubTotal = charged?.subTotal ?? subTotal.value;
      ride.paymentStatus = true;
      ride.paymentMethod = method;
      // The ride on screen too, when it is still this one.
      if (selectedOrder.value.id == ride.id) selectedOrder.value.paymentStatus = true;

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
          if (selectedOrder.value.id == ride.id) selectedOrder.value.paymentStatus = false;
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

  /// Region the loaded payment methods were filtered for (spec 18.7).
  String? _paymentRegionId;

  /// Re-filters the payment methods for [regionId] (the ride's region, else its driver's) when it
  /// differs from the loaded one, keeping the customer's current choice.
  Future<void> refreshPaymentRegion(String? regionId) async {
    if (regionId == _paymentRegionId) return;
    final String keep = selectedPaymentMethod.value;
    razorPay.clear();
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
      } else {
        // MyCoolPay, MyPVIT, Sebpay: last, with the same guards.
        final HostedGateway? hosted = HostedGateways.all.where((g) => hostedSettings[g.method]?.enable == true && GatewayCharge.canChargeIn(g.method, regionId)).firstOrNull;
        if (hosted != null) selectedPaymentMethod.value = hosted.method;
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
  String get _paymentScope => BookingPayment.rideScope((_charged?.ride ?? selectedOrder.value).id);

  /// The currency this checkout charges: the one its amounts are shown in,
  /// the ride's region's (else its driver's), whose methods are offered (GatewayCharge).
  String? get chargeCurrency => RegionService.currencyForRecord(_paymentRegionId)?.code;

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
        "shipping[name]": Constant.userModel!.fullName(),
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
        "payer": {"email": Constant.userModel!.email},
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
        userModel: Constant.userModel!,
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
          "email": Constant.userModel!.email.toString(),
          "phonenumber": Constant.userModel!.phoneNumber, // Add a real phone number
          "name": Constant.userModel!.fullName(), // Add a real customer name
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
      final String html = await PayStackURLGen.getPayHTML(payFastSettingData: payFastModel.value, amount: charge.amount, userModel: Constant.userModel!).timeout(TransactionGuard.gatewayLimit);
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
      'prefill': {'contact': Constant.userModel!.phoneNumber, 'email': Constant.userModel!.email},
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

  /// MyCoolPay, MyPVIT, Sebpay: opened and confirmed by the server
  /// (HostedGatewayCheckout, which explains every outcome but paid). The
  /// ride is paid ([completeOrder]) only when the server says so.
  Future<void> hostedGatewayPayment({required String amount}) async {
    final String method = selectedPaymentMethod.value;
    final GatewayCharge? charge = gatewayCharge(method, amount);
    if (charge == null) return;
    if (!await BookingPayment.ready(_paymentScope)) return;
    final HostedCheckoutOutcome outcome = await HostedGatewayCheckout.pay(
      method: method,
      charge: charge,
      regionId: _paymentRegionId,
      purpose: 'ride',
      refId: (_charged?.ride ?? selectedOrder.value).id,
      name: Constant.userModel?.fullName(),
      phone: Constant.userModel?.phoneNumber,
      email: Constant.userModel?.email,
    );
    if (outcome.paid) await completeOrder();
  }
}
