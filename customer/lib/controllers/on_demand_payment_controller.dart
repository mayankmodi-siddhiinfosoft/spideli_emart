import 'dart:async';
import 'package:customer/utils/region_service.dart';
import 'package:customer/payment/create_razor_pay_order_model.dart';
import 'package:customer/payment/rozorpay_conroller.dart';
import 'package:customer/utils/gateway_charge.dart';
import 'package:customer/models/payment_model/hosted_gateway_settings.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateway_checkout.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateways.dart';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import '../models/onprovider_order_model.dart';
import '../models/wallet_transaction_model.dart';
import '../payment/xendit_model.dart';
import 'dart:developer';
import 'dart:io';
import 'dart:math' as maths;
import 'package:flutter/material.dart';
import 'package:flutter_paypal/flutter_paypal.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:uuid/uuid.dart';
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
import '../payment/mercado_pago_screen.dart';
import '../payment/pay_fast_screen.dart';
import '../payment/get_paytm_txt_token.dart';
import '../payment/midtrans_screen.dart';
import '../payment/orange_pay_screen.dart';
import '../payment/paystack/pay_stack_screen.dart';
import '../payment/paystack/pay_stack_url_model.dart';
import '../payment/paystack/paystack_url_genrater.dart';
import '../payment/stripe_failed_model.dart';
import '../payment/xendit_screen.dart';
import '../screen_ui/multi_vendor_service/wallet_screen/wallet_screen.dart';
import '../screen_ui/on_demand_service/on_demand_dashboard_screen.dart';
import '../service/fire_store_utils.dart';
import '../service/on_demand_notifier.dart';
import '../service/task_job_service.dart';
import '../themes/app_them_data.dart';
import '../themes/show_toast_dialog.dart';
import '../utils/preferences.dart';
import '../utils/task_job_rules.dart';
import '../utils/wallet_checkout.dart';
import 'on_demand_dashboard_controller.dart';
import '../utils/external_wallet.dart';

class OnDemandPaymentController extends GetxController {
  Rx<OnProviderOrderModel?> onDemandOrderModel = Rx<OnProviderOrderModel?>(null);
  RxDouble totalAmount = 0.0.obs;
  late bool isExtra;

  /// A task job: the tasks being paid.
  List<String> payingTaskIds = const [];

  RxBool isLoading = false.obs;

  RxString selectedPaymentMethod = ''.obs;
  RxBool isOrderPlaced = false.obs;

  @override
  void onInit() {
    super.onInit();
    isLoading.value = true;
    final args = Get.arguments as Map<String, dynamic>;
    onDemandOrderModel = args['onDemandOrderModel'];
    totalAmount = (args['totalAmount'] as double).obs;
    print("payment totalAmount ::::::::: $totalAmount");
    isExtra = args['isExtra'];
    payingTaskIds = (args['payingTaskIds'] as List<String>?) ?? const [];

    _loadPaymentSettings();
  }

  /// Payment methods offered in the provider's region (spec 18.7).
  Future<void> _loadPaymentSettings() async {
    final order = onDemandOrderModel.value;
    final String? region = (order?.regionId?.isNotEmpty == true) ? order!.regionId : await RegionService.providerRegionId(order?.provider);
    await getPaymentSettings(regionId: region);
  }

  /// Pays the tasks of a task job: the wallet debit (if any), the tasks and the
  /// booking in ONE transaction. Back on the booking afterwards, where the job
  /// goes on.
  Future<void> _payTaskJob() async {
    ShowToastDialog.showLoader("Please wait...".tr);
    final OnProviderOrderModel order = onDemandOrderModel.value!;
    final String method = selectedPaymentMethod.value;
    final bool byWallet = method == PaymentGateway.wallet.name;
    final List<WalletOrderWrite> writes = TaskJobService.paymentWrites(bookingId: order.id, taskIds: payingTaskIds, method: method, refuseIfPaid: byWallet);
    try {
      if (byWallet) {
        final WalletPayOutcome outcome = await WalletCheckout.pay(
          commit: () => FireStoreUtils.payFromWallet(
            amount: totalAmount.value,
            userId: FireStoreUtils.getCurrentUid(),
            walletTransaction: WalletTransactionModel(
              id: Constant.getUuid(),
              amount: totalAmount.value,
              date: Timestamp.now(),
              paymentMethod: PaymentGateway.wallet.name,
              transactionUser: "customer",
              userId: FireStoreUtils.getCurrentUid(),
              isTopup: false,
              orderId: order.id,
              regionId: order.regionId,
              note: TaskJob.debitedNote,
              paymentStatus: "success",
            ),
            orderWrites: writes,
          ),
        );
        if (outcome != WalletPayOutcome.paid) {
          ShowToastDialog.closeLoader();
          ShowToastDialog.showToast(WalletCheckout.failureMessage(outcome).tr);
          return;
        }
      } else {
        await FireStoreUtils.commitOrderWrites(writes);
      }
    } catch (e) {
      log("Task job payment not recorded: $e");
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast("Something went wrong. Please try again.".tr);
      return;
    }
    unawaited(OnDemandNotifier.bookingPaid(order));
    ShowToastDialog.closeLoader();
    ShowToastDialog.showToast("Payment successfully".tr);
    Get.back();
  }

  Future<void> placeOrder() async {
    if (payingTaskIds.isNotEmpty) return _payTaskJob();
    final bool byWallet = selectedPaymentMethod.value == PaymentGateway.wallet.name;
    if (!isExtra) {
      // Normal Order
      ShowToastDialog.showLoader("Please wait...".tr);

      final OnProviderOrderModel order = onDemandOrderModel.value!;
      order.payment_method = selectedPaymentMethod.value;
      order.paymentStatus = order.provider.priceUnit == "Fixed" && selectedPaymentMethod.value == "cod" ? false : true;
      // The amount includes the extra charges not paid yet: they are paid now
      // - those, on the booking as stored (a charge added since stays to pay).
      final List<ExtraCharge> paying = order.extraChargeItems;
      order.extraPaymentStatus = true;
      order.extraChargesList = order.extraChargesList?.map((e) => e.markPaid()).toList();

      // A fixed-price booking reaches here new (no id yet); an hourly booking
      // already exists and is paid from its details screen ("Pay Now").
      final bool isNewBooking = order.id.isEmpty;

      // Only once the booking is saved (and, by wallet, paid): event 1 once
      // per new booking, else the payment (event 14) - not awaited, a failed
      // push never holds up the booking - and the booking email.
      Future<void> afterSaved() async {
        unawaited(isNewBooking ? OnDemandNotifier.bookingPlaced(order) : OnDemandNotifier.bookingPaid(order));
        if (order.status == Constant.orderPlaced) {
          await FireStoreUtils.sendOrderOnDemandServiceEmail(orderModel: order);
          ShowToastDialog.showToast("OnDemand Service successfully booked".tr);
        }
      }

      if (byWallet) {
        // The debit, its wallet row and the booking (new, or its paid state)
        // in ONE transaction (WalletCheckout): never money without the booking.
        final WalletPayOutcome outcome = await WalletCheckout.pay(
          commit: () async {
            final WalletOrderWrite write = await FireStoreUtils.onDemandOrderWrite(order, paying: paying);
            return FireStoreUtils.payFromWallet(
              amount: totalAmount.value,
              userId: FireStoreUtils.getCurrentUid(),
              walletTransaction: WalletTransactionModel(
                id: Constant.getUuid(),
                amount: double.parse(totalAmount.value.toString()),
                date: Timestamp.now(),
                paymentMethod: PaymentGateway.wallet.name,
                transactionUser: "customer",
                userId: FireStoreUtils.getCurrentUid(),
                isTopup: false,
                orderId: order.id,
                regionId: order.regionId,
                note: "Booking Amount debited".tr,
                paymentStatus: "success",
              ),
              orderWrites: [write],
            );
          },
          afterPaid: () async {
            await FireStoreUtils.addCustomerRegion(order.regionId);
            await afterSaved();
          },
        );
        if (outcome != WalletPayOutcome.paid) {
          // Nothing was written: a retry books (or pays) it afresh.
          if (isNewBooking) order.id = '';
          ShowToastDialog.closeLoader();
          ShowToastDialog.showToast(WalletCheckout.failureMessage(outcome).tr);
          return;
        }
      } else {
        await FireStoreUtils.onDemandOrderPlace(order, totalAmount.value, paying: paying);
        await afterSaved();
      }

      ShowToastDialog.closeLoader();
      Get.offAll(const OnDemandDashboardScreen());
      OnDemandDashboardController controller = Get.put(OnDemandDashboardController());
      controller.selectedIndex.value = 2;
    } else {
      // Extra Charges Flow
      final OnProviderOrderModel order = onDemandOrderModel.value!;
      order.createdAt = Timestamp.now();
      // Every charge not paid yet is paid now (the amount is their total):
      // those, on the booking as stored - a charge added since stays to pay.
      final List<ExtraCharge>? chargesBefore = order.extraChargesList;
      final List<ExtraCharge> paying = order.extraChargeItems;
      order.extraPaymentStatus = true;
      order.extraChargesList = chargesBefore?.map((e) => e.markPaid()).toList();

      if (byWallet) {
        // The debit, its wallet row and the booking's paid extras in ONE
        // transaction (WalletCheckout).
        ShowToastDialog.showLoader("Please wait...".tr);
        final WalletPayOutcome outcome = await WalletCheckout.pay(
          commit: () async => FireStoreUtils.payFromWallet(
            amount: totalAmount.value,
            userId: FireStoreUtils.getCurrentUid(),
            walletTransaction: WalletTransactionModel(
              id: Constant.getUuid(),
              amount: double.parse(totalAmount.value.toString()),
              date: Timestamp.now(),
              paymentMethod: PaymentGateway.wallet.name,
              transactionUser: "customer",
              userId: FireStoreUtils.getCurrentUid(),
              isTopup: false,
              orderId: order.id,
              regionId: order.regionId,
              note: "Booking Extra charge debited",
              paymentStatus: "success",
            ),
            orderWrites: [await FireStoreUtils.onDemandOrderWrite(order, paying: paying)],
          ),
        );
        if (outcome != WalletPayOutcome.paid) {
          order.extraPaymentStatus = false;
          order.extraChargesList = chargesBefore;
          ShowToastDialog.closeLoader();
          ShowToastDialog.showToast(WalletCheckout.failureMessage(outcome).tr);
          return;
        }
      } else {
        // The provider is credited the extra charges with the booking when
        // it completes (provider app). The customer's wallet is never touched
        // for a cash / gateway payment (it used to be debited here a second
        // time, under a "provider credited" row).
        await FireStoreUtils.updateOnDemandOrder(order, paying: paying);
      }
      unawaited(OnDemandNotifier.extraChargesPaid(order));

      ShowToastDialog.closeLoader();
      Get.offAll(const OnDemandDashboardScreen());
      OnDemandDashboardController controller = Get.put(OnDemandDashboardController());
      controller.selectedIndex.value = 2;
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

  /// Re-filters the payment methods for [regionId] (the provider's region) when it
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
    isLoading.value = true;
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
        // MyCoolPay, MyPVIT, Sebpay (HostedGateways), last.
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
      isLoading.value = false;
    });
  }

  /// The currency this checkout charges: the one its amounts are shown in,
  /// the booking's region's (else the provider's), whose methods are offered (GatewayCharge).
  String? get chargeCurrency => RegionService.currencyForRecord(_paymentRegionId)?.code;

  /// What [method] charges for [amount] here, or null after telling the
  /// customer why it cannot (the gateway is then not opened).
  GatewayCharge? gatewayCharge(String method, Object? amount) => GatewayCharge.start(method, amount, chargeCurrency);

  /// Razorpay: its order, in the charge's currency and smallest unit, then
  /// its checkout.
  Future<void> razorpayMakePayment({required String amount}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.razorpay.name, amount);
    if (charge == null) return;
    final CreateRazorPayOrderModel? order = await RazorPayController().createOrderRazorPay(amount: charge.amountNum.toDouble(), razorpayModel: razorPayModel.value, currency: charge.currency);
    if (order == null) {
      Get.back();
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      return;
    }
    openCheckout(amount: amount, orderId: order.id);
  }

  // Strip
  Future<void> stripeMakePayment({required String amount}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.stripe.name, amount);
    if (charge == null) return;
    try {
      Map<String, dynamic>? paymentIntentData = await createStripeIntent(charge: charge);
      if (paymentIntentData!.containsKey("error")) {
        Get.back();
        ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      } else {
        await Stripe.instance.initPaymentSheet(
          paymentSheetParameters: SetupPaymentSheetParameters(
            paymentIntentClientSecret: paymentIntentData['client_secret'],
            allowsDelayedPaymentMethods: false,
            googlePay: PaymentSheetGooglePay(merchantCountryCode: 'US', testEnv: true, currencyCode: charge.currency),
            customFlow: true,
            style: ThemeMode.system,
            appearance: PaymentSheetAppearance(colors: PaymentSheetAppearanceColors(primary: AppThemeData.primary300)),
            merchantDisplayName: 'GoRide',
          ),
        );
        displayStripePaymentSheet(amount: amount);
      }
    } catch (e, s) {
      log("$e \n$s");
      ShowToastDialog.showToast("exception:$e \n$s");
    }
  }

  Future<void> displayStripePaymentSheet({required String amount}) async {
    try {
      await Stripe.instance.presentPaymentSheet().then((value) {
        ShowToastDialog.showToast("Payment successfully".tr);
        placeOrder();
      });
    } on StripeException catch (e) {
      var lo1 = jsonEncode(e);
      var lo2 = jsonDecode(lo1);
      StripePayFailedModel lom = StripePayFailedModel.fromJson(lo2);
      ShowToastDialog.showToast(lom.error.message);
    } catch (e) {
      ShowToastDialog.showToast(e.toString());
    }
  }

  Future createStripeIntent({required GatewayCharge charge}) async {
    try {
      Map<String, dynamic> body = {
        'amount': charge.units.toString(),
        'currency': charge.currency,
        'payment_method_types[]': 'card',
        "description": "Strip Payment",
        "shipping[name]": Constant.userModel?.fullName(),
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
      );

      return jsonDecode(response.body);
    } catch (e) {
      log(e.toString());
    }
  }

  //mercadoo
  Future<Null> mercadoPagoMakePayment({required BuildContext context, required String amount}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.mercadoPago.name, amount);
    if (charge == null) return null;
    ShowToastDialog.showLoader("Please wait".tr);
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
      "payer": {"email": Constant.userModel?.email},
      "back_urls": {"failure": "${Constant.globalUrl}payment/failure", "pending": "${Constant.globalUrl}payment/pending", "success": "${Constant.globalUrl}payment/success"},
      "auto_return": "approved",
      // Automatically return after payment is approved
    });

    final response = await http.post(Uri.parse("https://api.mercadopago.com/checkout/preferences"), headers: headers, body: body);

    if (response.statusCode == 200 || response.statusCode == 201) {
      final data = jsonDecode(response.body);
      ShowToastDialog.closeLoader();
      Get.to(MercadoPagoScreen(initialURl: data['init_point']))!.then((value) {
        if (value) {
          ShowToastDialog.showToast("Payment Successful!!".tr);
          placeOrder();
        } else {
          ShowToastDialog.showToast("Payment UnSuccessful!!".tr);
        }
      });
    } else {
      ShowToastDialog.closeLoader();
      print('Error creating preference: ${response.body}');
      return null;
    }
  }

  //Paypal
  void paypalPaymentSheet(String amount, context) {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.paypal.name, amount);
    if (charge == null) return;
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
                placeOrder();
                ShowToastDialog.showToast("Payment Successful!!".tr);
              },
              onError: (error) {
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
  }

  ///PayStack Payment Method
  Future<void> payStackPayment(String totalAmount) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.payStack.name, totalAmount);
    if (charge == null) return;
    ShowToastDialog.showLoader("Please wait".tr);
    await PayStackURLGen.payStackURLGen(
      amount: charge.units.toString(),
      currency: charge.currency,
      secretKey: payStackModel.value.secretKey.toString(),
      userModel: Constant.userModel!,
    ).then((value) async {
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
          if (value) {
            ShowToastDialog.showToast("Payment Successful!!".tr);
            placeOrder();
          } else {
            ShowToastDialog.showToast("Payment UnSuccessful!!".tr);
          }
        });
      } else {
        ShowToastDialog.closeLoader();
        ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      }
    });
  }

  //flutter wave Payment Method
  Future<Null> flutterWaveInitiatePayment({required BuildContext context, required String amount}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.flutterWave.name, amount);
    if (charge == null) return null;
    ShowToastDialog.showLoader("Please wait".tr);
    final url = Uri.parse('https://api.flutterwave.com/v3/payments');
    final headers = {'Authorization': 'Bearer ${flutterWaveModel.value.secretKey}', 'Content-Type': 'application/json'};

    final body = jsonEncode({
      "tx_ref": _ref,
      "amount": charge.amount,
      "currency": charge.currency,
      "redirect_url": "${Constant.globalUrl}payment/success",
      "payment_options": "ussd, card, barter, payattitude",
      "customer": {"email": Constant.userModel?.email.toString(), "phonenumber": Constant.userModel?.phoneNumber, "name": Constant.userModel?.fullName()},
      "customizations": {"title": "Payment for Services", "description": "Payment for XYZ services"},
    });

    final response = await http.post(url, headers: headers, body: body);

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      ShowToastDialog.closeLoader();
      Get.to(MercadoPagoScreen(initialURl: data['data']['link']))!.then((value) {
        if (value) {
          ShowToastDialog.showToast("Payment Successful!!".tr);
          placeOrder();
        } else {
          ShowToastDialog.showToast("Payment UnSuccessful!!".tr);
        }
      });
    } else {
      ShowToastDialog.closeLoader();
      print('Payment initialization failed: ${response.body}');
      return null;
    }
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
  void payFastPayment({required BuildContext context, required String amount}) {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.payFast.name, amount);
    if (charge == null) return;
    ShowToastDialog.showLoader("Please wait".tr);
    PayStackURLGen.getPayHTML(payFastSettingData: payFastModel.value, amount: charge.amount, userModel: Constant.userModel!).then((String? value) async {
      ShowToastDialog.closeLoader();
      bool isDone = await Get.to(PayFastScreen(htmlData: value!, payFastSettingData: payFastModel.value));
      if (isDone) {
        Get.back();
        ShowToastDialog.showToast("Payment successfully".tr);
        placeOrder();
      } else {
        Get.back();
        ShowToastDialog.showToast("Payment Failed".tr);
      }
    });
  }

  ///Paytm payment function
  Future<void> getPaytmCheckSum(context, {required double amount}) async {
    final String orderId = DateTime.now().millisecondsSinceEpoch.toString();
    String getChecksum = "${Constant.globalUrl}payments/getpaytmchecksum";

    final response = await http.post(
      Uri.parse(getChecksum),
      headers: {},
      body: {"mid": paytmModel.value.paytmMID.toString(), "order_id": orderId, "key_secret": paytmModel.value.pAYTMMERCHANTKEY.toString()},
    );

    final data = jsonDecode(response.body);
    await verifyCheckSum(checkSum: data["code"], amount: amount, orderId: orderId).then((value) {
      initiatePayment(amount: amount, orderId: orderId).then((value) {
        String callback = "";
        if (paytmModel.value.isSandboxEnabled == true) {
          callback = "${callback}https://securegw-stage.paytm.in/theia/paytmCallback?ORDER_ID=$orderId";
        } else {
          callback = "${callback}https://securegw.paytm.in/theia/paytmCallback?ORDER_ID=$orderId";
        }

        GetPaymentTxtTokenModel result = value;
        startTransaction(context, txnTokenBy: result.body.txnToken ?? '', orderId: orderId, amount: amount, callBackURL: callback, isStaging: paytmModel.value.isSandboxEnabled);
      });
    });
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
    //       placeOrder();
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
    );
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
    );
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
      'prefill': {'contact': Constant.userModel?.phoneNumber, 'email': Constant.userModel?.email},
      'external': {
        'wallets': ['paytm'],
      },
    };

    try {
      razorPay.open(options);
    } catch (e) {
      debugPrint('Error: $e');
    }
  }

  void handlePaymentSuccess(PaymentSuccessResponse response) {
    Get.back();
    ShowToastDialog.showToast("Payment Successful!!".tr);
    placeOrder();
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
    ShowToastDialog.showLoader("Please wait".tr);
    await createPaymentLink(amount: charge.units).then((url) {
      ShowToastDialog.closeLoader();
      if (url != '') {
        Get.to(() => MidtransScreen(initialURl: url))!.then((value) {
          if (value == true) {
            ShowToastDialog.showToast("Payment Successful!!".tr);
            placeOrder();
          } else {
            ShowToastDialog.showToast("Payment Unsuccessful!!".tr);
          }
        });
      }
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
    );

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

  ///Orangepay payment

  // static variables to store transaction session
  static String accessToken = '';
  static String payToken = '';
  static String orderId = '';
  static String amount = '';

  Future<void> orangeMakePayment({required String amount, required BuildContext context}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.orangeMoney.name, amount);
    if (charge == null) return;
    ShowToastDialog.showLoader("Please wait".tr);
    reset();

    var id = const Uuid().v4();
    var paymentURL = await fetchToken(context: context, orderId: id, amount: charge.amount, currency: charge.currency);

    ShowToastDialog.closeLoader();

    if (paymentURL.toString().isNotEmpty) {
      Get.to(() => OrangeMoneyScreen(initialURl: paymentURL, accessToken: accessToken, amount: charge.amount, orangePay: orangeMoneyModel.value, orderId: orderId, payToken: payToken))!.then((value) {
        if (value == true) {
          ShowToastDialog.showToast("Payment Successful!!".tr);
          placeOrder();
        }
      });
    } else {
      ShowToastDialog.showToast("Payment Unsuccessful!!".tr);
    }
  }

  Future<String> fetchToken({required String orderId, required String currency, required BuildContext context, required String amount}) async {
    String apiUrl = 'https://api.orange.com/oauth/v3/token';
    Map<String, String> requestBody = {'grant_type': 'client_credentials'};

    var response = await http.post(
      Uri.parse(apiUrl),
      headers: <String, String>{'Authorization': "Basic ${orangeMoneyModel.value.auth ?? ''}", 'Content-Type': 'application/x-www-form-urlencoded', 'Accept': 'application/json'},
      body: requestBody,
    );

    if (response.statusCode == 200) {
      Map<String, dynamic> responseData = jsonDecode(response.body);

      accessToken = responseData['access_token'] ?? '';
      if (accessToken.isEmpty) {
        ShowToastDialog.showToast("Failed to get access token".tr);
        return '';
      }

      return await webpayment(context: context, amountData: amount, currency: currency, orderIdData: orderId);
    } else {
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      return '';
    }
  }

  Future<String> webpayment({required String orderIdData, required BuildContext context, required String currency, required String amountData}) async {
    orderId = orderIdData;
    amount = amountData;

    // ✅ Null-safe handling
    bool isSandbox = orangeMoneyModel.value.isSandbox ?? false;

    String apiUrl = isSandbox ? 'https://api.orange.com/orange-money-webpay/dev/v1/webpayment' : 'https://api.orange.com/orange-money-webpay/cm/v1/webpayment';

    Map<String, String> requestBody = {
      "merchant_key": orangeMoneyModel.value.merchantKey ?? '',
      "currency": isSandbox ? "OUV" : currency,
      "order_id": orderId,
      "amount": amount,
      "reference": 'Y-Note Test',
      "lang": "en",
      "return_url": orangeMoneyModel.value.returnUrl ?? "",
      "cancel_url": orangeMoneyModel.value.cancelUrl ?? "",
      "notif_url": orangeMoneyModel.value.notifUrl ?? "",
    };

    var response = await http.post(
      Uri.parse(apiUrl),
      headers: <String, String>{'Authorization': 'Bearer $accessToken', 'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: json.encode(requestBody),
    );

    if (response.statusCode == 201) {
      Map<String, dynamic> responseData = jsonDecode(response.body);
      if (responseData['message'] == 'OK') {
        payToken = responseData['pay_token'] ?? '';
        return responseData['payment_url'] ?? '';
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

  // static String accessToken = '';
  // static String payToken = '';
  // static String orderId = '';
  // static String amount = '';
  //
  // Future<void> orangeMakePayment({required String amount, required BuildContext context}) async {
  //   reset();
  //   var id = const Uuid().v4();
  //   var paymentURL = await fetchToken(context: context, orderId: id, amount: amount, currency: 'USD');
  //   ShowToastDialog.closeLoader();
  //   if (paymentURL.toString() != '') {
  //     Get.to(
  //       () => OrangeMoneyScreen(initialURl: paymentURL, accessToken: accessToken, amount: amount, orangePay: orangeMoneyModel.value, orderId: orderId, payToken: payToken),
  //     )!.then((value) {
  //       if (value == true) {
  //         ShowToastDialog.showToast("Payment Successful!!".tr);
  //         placeOrder();
  //         ();
  //       }
  //     });
  //   } else {
  //     ShowToastDialog.showToast("Payment Unsuccessful!!".tr);
  //   }
  // }
  //
  // Future fetchToken({required String orderId, required String currency, required BuildContext context, required String amount}) async {
  //   String apiUrl = 'https://api.orange.com/oauth/v3/token';
  //   Map<String, String> requestBody = {'grant_type': 'client_credentials'};
  //
  //   var response = await http.post(
  //     Uri.parse(apiUrl),
  //     headers: <String, String>{'Authorization': "Basic ${orangeMoneyModel.value.auth!}", 'Content-Type': 'application/x-www-form-urlencoded', 'Accept': 'application/json'},
  //     body: requestBody,
  //   );
  //
  //   // Handle the response
  //
  //   if (response.statusCode == 200) {
  //     Map<String, dynamic> responseData = jsonDecode(response.body);
  //
  //     accessToken = responseData['access_token'];
  //     // ignore: use_build_context_synchronously
  //     return await webpayment(context: context, amountData: amount, currency: currency, orderIdData: orderId);
  //   } else {
  //     ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
  //     return '';
  //   }
  // }
  //
  // Future webpayment({required String orderIdData, required BuildContext context, required String currency, required String amountData}) async {
  //   orderId = orderIdData;
  //   amount = amountData;
  //   String apiUrl =
  //       orangeMoneyModel.value.isSandbox! == true ? 'https://api.orange.com/orange-money-webpay/dev/v1/webpayment' : 'https://api.orange.com/orange-money-webpay/cm/v1/webpayment';
  //   Map<String, String> requestBody = {
  //     "merchant_key": orangeMoneyModel.value.merchantKey ?? '',
  //     "currency": orangeMoneyModel.value.isSandbox == true ? "OUV" : currency,
  //     "order_id": orderId,
  //     "amount": amount,
  //     "reference": 'Y-Note Test',
  //     "lang": "en",
  //     "return_url": orangeMoneyModel.value.returnUrl ?? "",
  //     "cancel_url": orangeMoneyModel.value.cancelUrl ?? "",
  //     "notif_url": orangeMoneyModel.value.notifUrl ?? "",
  //     // "return_url": orangeMoneyModel.value.returnUrl!.toString(),
  //     // "cancel_url": orangeMoneyModel.value.cancelUrl!.toString(),
  //     // "notif_url": orangeMoneyModel.value.notifUrl!.toString(),
  //   };
  //
  //   var response = await http.post(
  //     Uri.parse(apiUrl),
  //     headers: <String, String>{'Authorization': 'Bearer $accessToken', 'Content-Type': 'application/json', 'Accept': 'application/json'},
  //     body: json.encode(requestBody),
  //   );
  //
  //   // Handle the response
  //   if (response.statusCode == 201) {
  //     Map<String, dynamic> responseData = jsonDecode(response.body);
  //     if (responseData['message'] == 'OK') {
  //       payToken = responseData['pay_token'];
  //       return responseData['payment_url'];
  //     } else {
  //       return '';
  //     }
  //   } else {
  //     ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
  //     return '';
  //   }
  // }
  //
  // static void reset() {
  //   accessToken = '';
  //   payToken = '';
  //   orderId = '';
  //   amount = '';
  // }

  ///XenditPayment
  Future<void> xenditPayment(context, amount) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.xendit.name, amount);
    if (charge == null) return;
    ShowToastDialog.showLoader("Please wait".tr);
    await createXenditInvoice(amount: charge.amountNum, currency: charge.currency).then((model) {
      ShowToastDialog.closeLoader();
      if (model.id != null) {
        Get.to(() => XenditScreen(initialURl: model.invoiceUrl ?? '', transId: model.id ?? '', apiKey: xenditModel.value.apiKey!.toString()))!.then((value) {
          if (value == true) {
            ShowToastDialog.showToast("Payment Successful!!".tr);
            placeOrder();
            ();
          } else {
            ShowToastDialog.showToast("Payment Unsuccessful!!".tr);
          }
        });
      }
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
      final response = await http.post(Uri.parse(url), headers: headers, body: body);

      if (response.statusCode == 200 || response.statusCode == 201) {
        XenditModel model = XenditModel.fromJson(jsonDecode(response.body));
        return model;
      } else {
        return XenditModel();
      }
    } catch (e) {
      return XenditModel();
    }
  }

  /// MyCoolPay, MyPVIT, Sebpay (HostedGateways): opened and confirmed by the
  /// server. Every outcome but paid has already been told to the customer.
  Future<void> hostedGatewayPayment({required String amount}) async {
    final String method = selectedPaymentMethod.value;
    final GatewayCharge? charge = gatewayCharge(method, amount);
    if (charge == null) return;
    // An hourly booking, its extra charges or its tasks: the booking exists.
    final String? bookingId = onDemandOrderModel.value?.id;
    final HostedCheckoutOutcome outcome = await HostedGatewayCheckout.pay(
      method: method,
      charge: charge,
      regionId: _paymentRegionId,
      purpose: 'on_demand',
      refId: (bookingId != null && bookingId.isNotEmpty) ? bookingId : null,
      name: Constant.userModel?.fullName(),
      phone: Constant.userModel?.phoneNumber,
      email: Constant.userModel?.email,
    );
    if (outcome.paid) {
      ShowToastDialog.showToast("Payment Successful!!".tr);
      await placeOrder();
    }
  }
}
