import 'package:customer/utils/maintenance_mode.dart';
import 'package:customer/utils/booking_payment.dart';
import 'package:customer/utils/gateway_request.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:customer/utils/wallet_checkout.dart';
import 'package:customer/payment/create_razor_pay_order_model.dart';
import 'package:customer/payment/rozorpay_conroller.dart';
import 'package:customer/utils/gateway_charge.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/payment_model/hosted_gateway_settings.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateway_checkout.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateways.dart';
import 'package:customer/utils/region_service.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'dart:math' as maths;

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/models/payment_model/cod_setting_model.dart';
import 'package:customer/models/payment_model/flutter_wave_model.dart';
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
import 'package:customer/models/rating_model.dart';
import 'package:customer/models/rental_order_model.dart';
import 'package:customer/constant/collection_name.dart';
import 'package:customer/utils/booking_status_tabs.dart';
import 'package:customer/utils/rental_proposal_service.dart';
import 'package:customer/widget/cancel_reason_sheet.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/payment/mercado_pago_screen.dart';
import 'package:customer/payment/pay_fast_screen.dart';
import 'package:customer/payment/get_paytm_txt_token.dart';
import 'package:customer/payment/midtrans_screen.dart';
import 'package:customer/payment/orange_pay_screen.dart';
import 'package:customer/payment/paystack/pay_stack_screen.dart';
import 'package:customer/payment/paystack/pay_stack_url_model.dart';
import 'package:customer/payment/paystack/paystack_url_genrater.dart';
import 'package:customer/payment/stripe_failed_model.dart';
import 'package:customer/payment/xendit_model.dart';
import 'package:customer/payment/xendit_screen.dart';
import 'package:customer/screen_ui/multi_vendor_service/wallet_screen/wallet_screen.dart';
import 'package:customer/themes/app_them_data.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/preferences.dart';
import 'package:flutter/material.dart';
import 'package:flutter_paypal/flutter_paypal.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:uuid/uuid.dart';

import '../constant/constant.dart';
import '../models/tax_model.dart';
import '../models/user_model.dart';
import '../service/fire_store_utils.dart';
import 'package:customer/utils/external_wallet.dart';

class RentalOrderDetailsController extends GetxController {
  Rx<RentalOrderModel> order = RentalOrderModel().obs;
  RxBool isLoading = true.obs;

  Rx<UserModel?> driverUser = Rx<UserModel?>(null);

  RxDouble subTotal = 0.0.obs;
  RxDouble discount = 0.0.obs;
  RxDouble taxAmount = 0.0.obs;
  RxDouble totalAmount = 0.0.obs;
  RxDouble extraKilometerCharge = 0.0.obs;
  RxDouble extraMinutesCharge = 0.0.obs;
  RxDouble orderTaxAmount = 0.0.obs;
  RxDouble platformTaxAmount = 0.0.obs;

  final RxString selectedPaymentMethod = ''.obs;
  Rx<RatingModel> ratingModel = RatingModel().obs;

  @override
  void onInit() {
    getData();
    super.onInit();
  }

  Future<void> getData() async {
    final args = Get.arguments;
    if (args != null) {
      order.value = args as RentalOrderModel;
      calculateTotalAmount();
      await fetchDriverDetails();
      await getPaymentSettings(regionId: bookingRegionId);
      _listenWhileOpen();
    }
    isLoading.value = false;
  }

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _orderSubscription;

  /// While no driver has taken the booking (Order Placed, or the dispatch's
  /// Driver Pending / Driver Rejected - [RentalProposalService.openBookingStatuses];
  /// the price-proposal negotiation happens then, spec 4.9) the screen follows
  /// the live document so the driver's answer and the agreed `subTotal` show
  /// up. Once a driver accepts (or the booking is cancelled) the last snapshot
  /// is applied and the screen stops following (no payment flow runs while the
  /// booking is open, so nothing local is overwritten).
  void _listenWhileOpen() {
    final id = order.value.id;
    if (id == null || !RentalProposalService.isOpenBooking(order.value.status)) return;
    _orderSubscription = FireStoreUtils.fireStore.collection(CollectionName.rentalOrders).doc(id).snapshots().listen((snap) {
      final data = snap.data();
      if (data == null || !RentalProposalService.isOpenBooking(order.value.status)) return;
      order.value = RentalOrderModel.fromJson(data);
      calculateTotalAmount();
      if (!RentalProposalService.isOpenBooking(order.value.status)) {
        _orderSubscription?.cancel();
        _orderSubscription = null;
      }
      // The driver only once one has accepted; a driver who was only offered
      // the booking (Driver Pending) is not its driver.
      fetchDriverDetails();
    });
  }

  @override
  void onClose() {
    _orderSubscription?.cancel();
    super.onClose();
  }

  /// The booking's region: its own `regionId`, else its driver's, else its
  /// zone's single region (`regionOf`). Null = global.
  String? get bookingRegionId {
    final String? own = order.value.regionId;
    if (own != null && own.isNotEmpty) return own;
    final String? driverRegion = driverUser.value?.regionId;
    if (driverRegion != null && driverRegion.isNotEmpty) return driverRegion;
    return RegionService.regionOf(zoneId: order.value.zoneId);
  }

  /// History amounts of this booking.
  CurrencyModel? get bookingCurrency => RegionService.currencyForRecord(bookingRegionId);

  /// The booking's driver, region and the customer's review of them.
  /// [force] re-reads the driver's profile even when it is already loaded:
  /// after a review its rating changed (the screen calls it with `true`).
  /// The review itself is always re-read.
  Future<void> fetchDriverDetails({bool force = false}) async {
    final String? driverId = order.value.driverId;
    if (!BookingStatusTabs.hasAssignedDriver(order.value.status, driverId, acceptedDriverId: order.value.driver?.id)) {
      // No driver on the booking (yet, or any more): a driver who was only
      // offered it, who declined, or who was only offered a booking that was
      // then cancelled, must not feed the region, currency or receipt.
      driverUser.value = null;
      return;
    }
    // The same driver is already loaded (the live listener's last snapshot
    // after getData()): their profile and the region are not read twice.
    if (force || driverUser.value == null || driverUser.value!.id != driverId) {
      await FireStoreUtils.getUserProfile(driverId!).then((value) {
        if (value != null) {
          driverUser.value = value;
        }
      });

      // A driver is on the booking: make sure `rental_orders.regionId` holds
      // the DRIVER's region, filling it only when the Driver app left it empty
      // (never replacing one that is already there).
      order.value.regionId = await FireStoreUtils.ensureRideRegion(
        collection: CollectionName.rentalOrders,
        orderId: order.value.id,
        driverId: driverId,
        currentRegionId: order.value.regionId,
      );
    }

    await FireStoreUtils.getReviewsbyID(order.value.id.toString()).then((value) {
      if (value != null) {
        ratingModel.value = value;
      }
    });
  }

  String getExtraKm() {
    try {
      final double start = double.tryParse(order.value.startKitoMetersReading ?? '0') ?? 0.0;
      final double end = double.tryParse(order.value.endKitoMetersReading ?? '0') ?? 0.0;
      final double included = double.tryParse(order.value.rentalPackageModel?.includedDistance?.toString() ?? '0') ?? 0.0;

      // Calculate extra km safely
      final double extra = (end - start - included);
      final double validExtra = extra > 0 ? extra : 0;

      return "${validExtra.toStringAsFixed(2)} ${Constant.distanceType}";
    } catch (e) {
      return "0 ${Constant.distanceType}";
    }
  }

  ///Safe calculation after order is loaded
  void calculateTotalAmount() {
    try {
      subTotal.value = double.tryParse(order.value.subTotal?.toString() ?? "0") ?? 0.0;
      discount.value = double.tryParse(order.value.discount?.toString() ?? "0") ?? 0.0;
      taxAmount.value = 0.0;
      // Reset the accumulators so a recalculation (live update) does not add up.
      orderTaxAmount.value = 0.0;
      platformTaxAmount.value = 0.0;
      extraKilometerCharge.value = 0.0;
      extraMinutesCharge.value = 0.0;

      if (order.value.endTime != null) {
        DateTime start = order.value.startTime!.toDate();
        DateTime end = order.value.endTime!.toDate();

        // Total rented minutes
        int totalMinutes = end.difference(start).inMinutes;

        int includedMinutes = (int.tryParse(order.value.rentalPackageModel?.includedHours.toString() ?? "0") ?? 0) * 60;

        if (totalMinutes > includedMinutes) {
          int extraMinutes = totalMinutes - includedMinutes;

          double minuteFare = double.tryParse(order.value.rentalPackageModel?.extraMinuteFare?.toString() ?? "0") ?? 0.0;

          extraMinutesCharge.value = extraMinutes * minuteFare;
        } else {
          extraMinutesCharge.value = 0;
        }
      }

      if (order.value.startKitoMetersReading != null && order.value.endKitoMetersReading != null) {
        double startKm = double.tryParse(order.value.startKitoMetersReading?.toString() ?? "0") ?? 0.0;
        double endKm = double.tryParse(order.value.endKitoMetersReading?.toString() ?? "0") ?? 0.0;
        if (endKm > startKm) {
          double totalKm = endKm - startKm;
          if (totalKm > double.parse(order.value.rentalPackageModel!.includedDistance!)) {
            totalKm = totalKm - double.parse(order.value.rentalPackageModel!.includedDistance!);
            double extraKmRate = double.tryParse(order.value.rentalPackageModel?.extraKmFare?.toString() ?? "0") ?? 0.0;
            extraKilometerCharge.value = totalKm * extraKmRate;
          }
        }
      }

      subTotal.value = subTotal.value + extraKilometerCharge.value + extraMinutesCharge.value;

      for (var taxElement in order.value.taxSetting ?? []) {
        orderTaxAmount.value += Constant.calculateTax(amount: (subTotal.value - discount.value).toString(), taxModel: taxElement);
      }

      if (double.parse(order.value.platformFee ?? '0.0') > 0.0) {
        for (var taxElement in order.value.platformTax ?? []) {
          platformTaxAmount.value += Constant.calculateTax(amount: order.value.platformFee ?? '0.0', taxModel: taxElement);
        }
      }
      taxAmount.value = orderTaxAmount.value + platformTaxAmount.value;

      totalAmount.value = (subTotal.value - discount.value) + double.parse(order.value.platformFee ?? '0.0') + taxAmount.value;
    } catch (e) {
      ShowToastDialog.showToast("${'Failed to calculate total:'.tr} $e");
    }
  }

  /// True while a payment is being recorded ([completeOrder]): a second tap
  /// does nothing.
  final RxBool paying = false.obs;

  Future<void> completeOrder() async {
    // One payment at a time.
    if (paying.value) return;
    paying.value = true;
    final RentalOrderModel booking = order.value;
    final String method = selectedPaymentMethod.value;
    final String scope = BookingPayment.rentalScope(booking.id);
    final int mark = TransactionGuard.mark();
    ShowToastDialog.showLoader("Please wait...".tr);
    try {
      if (method == PaymentGateway.cod.name) {
        final String? methodBefore = booking.paymentMethod;
        try {
          await BookingPayment.requireUnpaid(scope);
          booking.paymentMethod = method;
          await FireStoreUtils.updateRentalPayment(booking);
        } catch (e) {
          booking.paymentMethod = methodBefore;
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
      booking.paymentStatus = true;
      booking.paymentMethod = method;
      // rental_orders.regionId = the driver's region (the Driver app writes it too).
      booking.regionId ??= (driverUser.value?.regionId?.isNotEmpty == true ? driverUser.value?.regionId : null);
      if (method == PaymentGateway.wallet.name) {
        // The debit, its wallet row and the booking's paid state in ONE
        // transaction (WalletCheckout): never money taken on an unpaid
        // booking, nor twice for one booking (the same row on every attempt).
        WalletTransactionModel transactionModel = WalletTransactionModel(
          id: AttemptIds.of(scope, Constant.getUuid),
          amount: double.parse(totalAmount.toString()),
          date: Timestamp.now(),
          paymentMethod: PaymentGateway.wallet.name,
          transactionUser: "customer",
          userId: FireStoreUtils.getCurrentUid(),
          isTopup: false,
          orderId: booking.id,
          regionId: bookingRegionId,
          note: "Rental Amount debited",
          paymentStatus: "success",
          serviceType: Constant.parcelServiceType,
        );
        final PaidOnce once = PaidOnce();
        final WalletPayOutcome outcome = await WalletCheckout.pay(
          commit: () => FireStoreUtils.payFromWallet(
            amount: totalAmount.value,
            userId: FireStoreUtils.getCurrentUid(),
            walletTransaction: transactionModel,
            orderWrites: [once.refuse(FireStoreUtils.rentalPaymentWrite(booking))],
            scope: scope,
            label: 'Payment',
            checks: totalAmount.value > 0 ? const [] : [BookingPayment.paid(CollectionName.rentalOrders, booking.id)],
            onLate: () => booking.paymentStatus = true,
          ),
        );
        if (!once.alreadyPaid && outcome != WalletPayOutcome.paid) {
          booking.paymentStatus = false;
          ShowToastDialog.closeLoader();
          WalletCheckout.showFailure(outcome);
          return;
        }
        ShowToastDialog.closeLoader();
        if (once.alreadyPaid) {
          TransactionGuard.show(AlreadyDoneException(scope));
        } else {
          ShowToastDialog.showToast("Payment successfully".tr);
        }
        if (TransactionGuard.leftSince(mark)) return;
        Get.back();
        Get.back();
        return;
      }
      Object? notSaved;
      try {
        await BookingPayment.recordRental(booking);
      } catch (e) {
        // The gateway has the money: the app saves the payment by itself.
        notSaved = e;
      }
      ShowToastDialog.closeLoader();
      if (notSaved == null) ShowToastDialog.showToast("Payment successfully".tr);
      if (!TransactionGuard.leftSince(mark)) {
        Get.back();
        Get.back();
      }
      if (notSaved != null) TransactionGuard.show(notSaved is TransactionBusyException ? notSaved : const UnconfirmedException(paid: true));
    } catch (e) {
      log('rental payment: $e');
      ShowToastDialog.closeLoader();
      TransactionGuard.show(e);
    } finally {
      paying.value = false;
    }
  }

  Future<void> cancelRentalRequest(RentalOrderModel order, {List<TaxModel>? taxList}) async {
    // Mandatory reason (APP-CONTRACT); guarded field update, not a full write.
    final reason = await CancelReasonSheet.show();
    if (reason == null || order.id == null || isLoading.value) return;
    final int mark = TransactionGuard.mark();
    try {
      isLoading.value = true;

      // The cancel and its refund in ONE transaction.
      final error = await RentalBookingCancellation.cancel(order.id!, reason.toFields(), refund: (stored) => RentalBookingCancellation.refundRow(stored, orderId: order.id!, amount: totalAmount.value, regionId: order.regionId));
      if (error != null) {
        ShowToastDialog.showToast(error);
        return;
      }
      order.status = Constant.orderCancelled;
      reason.applyTo(order);
      ShowToastDialog.showToast("Booking cancelled successfully".tr);
      if (!TransactionGuard.leftSince(mark)) Get.back();
    } catch (e) {
      ShowToastDialog.showToast("${'Failed to cancel booking:'.tr} $e".tr);
    } finally {
      isLoading.value = false;
    }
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

  /// Region the loaded payment methods were filtered for (spec 18.7).
  String? _paymentRegionId;

  /// Re-filters the payment methods for [regionId] (the booking's region, else its driver's) when it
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
  String get _paymentScope => BookingPayment.rentalScope(order.value.id);

  /// The currency this checkout charges: the one its amounts are shown in,
  /// the booking's (GatewayCharge).
  String? get chargeCurrency => bookingCurrency?.code;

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
    amount = '';
  }

  /// MyCoolPay, MyPVIT, Sebpay: opened and confirmed by the server
  /// (HostedGatewayCheckout), which already told the customer about any
  /// outcome but paid; paid completes the booking like the other gateways.
  Future<void> hostedGatewayPayment({required String amount}) async {
    final String method = selectedPaymentMethod.value;
    final GatewayCharge? charge = gatewayCharge(method, amount);
    if (charge == null) return;
    if (!await BookingPayment.ready(_paymentScope)) return;
    final HostedCheckoutOutcome outcome = await HostedGatewayCheckout.pay(
      method: method,
      charge: charge,
      regionId: bookingRegionId,
      purpose: 'rental',
      refId: order.value.id,
      name: Constant.userModel?.fullName(),
      phone: Constant.userModel?.phoneNumber,
      email: Constant.userModel?.email,
    );
    if (outcome.paid) await completeOrder();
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
}
