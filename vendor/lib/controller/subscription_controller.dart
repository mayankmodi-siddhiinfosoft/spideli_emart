import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:vendor/utils/maintenance_mode.dart';
import 'package:flutter/material.dart';
import 'package:flutter_paypal/flutter_paypal.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:vendor/app/dash_board_screens/app_not_access_screen.dart';
import 'package:vendor/app/dash_board_screens/dash_board_screen.dart';
import 'package:vendor/constant/collection_name.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/constant/show_toast_dialog.dart';
import 'package:vendor/controller/stripe_failed_model.dart';
import 'package:vendor/models/section_model.dart';
import 'package:vendor/models/payment_model/flutter_wave_model.dart';
import 'package:vendor/models/payment_model/get_paytm_txt_token.dart';
import 'package:vendor/models/payment_model/hosted_gateway_settings.dart';
import 'package:vendor/models/payment_model/mercado_pago_model.dart';
import 'package:vendor/models/payment_model/mid_trans.dart';
import 'package:vendor/models/payment_model/orange_money.dart';
import 'package:vendor/models/payment_model/pay_fast_model.dart';
import 'package:vendor/models/payment_model/pay_stack_model.dart';
import 'package:vendor/models/payment_model/paypal_model.dart';
import 'package:vendor/models/payment_model/paytm_model.dart';
import 'package:vendor/models/payment_model/razorpay_model.dart';
import 'package:vendor/models/payment_model/stripe_model.dart';
import 'package:vendor/models/payment_model/wallet_setting_model.dart';
import 'package:vendor/models/payment_model/xendit.dart';
import 'package:vendor/models/subscription_plan_model.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/payment/create_razor_pay_order_model.dart';
import 'package:vendor/payment/mercado_pago_screen.dart';
import 'package:vendor/payment/pay_fast_screen.dart';
import 'package:vendor/payment/hosted_gateway/hosted_gateway_charge.dart';
import 'package:vendor/payment/hosted_gateway/hosted_gateway_checkout.dart';
import 'package:vendor/payment/hosted_gateway/hosted_gateways.dart';
import 'package:vendor/payment/midtrans_screen.dart';
import 'package:vendor/payment/orange_pay_screen.dart';
import 'package:vendor/payment/paystack/pay_stack_screen.dart';
import 'package:vendor/payment/paystack/pay_stack_url_model.dart';
import 'package:vendor/payment/paystack/paystack_url_genrater.dart';
import 'package:vendor/payment/rozorpay_conroller.dart';
import 'package:vendor/payment/xendit_model.dart';
import 'package:vendor/payment/xendit_screen.dart';
import 'package:vendor/themes/app_them_data.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/preferences.dart';
import 'package:vendor/utils/region_service.dart';
import 'package:vendor/utils/external_wallet.dart';
import 'package:vendor/utils/store_money.dart';
import 'package:vendor/utils/transaction_guard.dart';

class SubscriptionController extends GetxController {
  RxList<SubscriptionPlanModel> subscriptionPlanList = <SubscriptionPlanModel>[].obs;
  Rx<SubscriptionPlanModel> selectedSubscriptionPlan = SubscriptionPlanModel().obs;
  RxBool isLoading = true.obs;

  @override
  void onInit() {
    getInitPlanSettings();
    TransactionGuard.settled[StorePlanPurchase.scopePrefix] = _onSettled;
    super.onInit();
  }

  @override
  void onClose() {
    if (TransactionGuard.settled[StorePlanPurchase.scopePrefix] == _onSettled) TransactionGuard.settled.remove(StorePlanPurchase.scopePrefix);
    super.onClose();
  }

  RxList<SectionModel> sectionsList = <SectionModel>[].obs;
  Rx<SectionModel> selectedSectionModel = SectionModel().obs;
  Rx<VendorModel> vendorModel = VendorModel().obs;

  /// What a wallet payment is checked against: the current store's balance
  /// when there is a store, otherwise (a vendor buying before creating one)
  /// the account total.
  num get walletBalance => (userModel.value.vendorID ?? '').isNotEmpty ? (vendorModel.value.storeWalletAmount ?? 0) : (userModel.value.walletAmount ?? 0);

  Future<void> getInitPlanSettings() async {
    await FireStoreUtils.fireStore.collection(CollectionName.settings).doc('vendor').get().then((value) {
      Constant.autoApproveVendor = value.data()!['auto_approve_vendor'];
      Constant.autoApproveStore = value.data()!['auto_approve_store'];
      Constant.isSubscriptionModelApplied = value.data()!['subscription_model'];
    });

    userModel.value = await FireStoreUtils.getUserProfile(FireStoreUtils.getCurrentUid()) ?? UserModel();
    if (userModel.value.vendorID != null && userModel.value.vendorID!.isNotEmpty) {
      await FireStoreUtils.getVendorById(userModel.value.vendorID.toString()).then((value) {
        if (value != null) {
          vendorModel.value = value;
        }
      });
    }
    // Plan prices are live amounts: show them in the store's region currency.
    // Also gives the store region used to filter sections and gateways.
    await RegionService.applyStore(vendorModel.value.id != null ? vendorModel.value : null);
    await FireStoreUtils.getSection().then((value) async {
      sectionsList.value = value
          .where((element) => element.serviceTypeFlag == "ecommerce-service" || element.serviceTypeFlag == "delivery-service")
          // Sections not offered in the store's region are hidden (the store's
          // own section always stays).
          .where((element) => element.id == userModel.value.sectionId || RegionService.isAvailableInRegion(element.regionIds, RegionService.storeRegionId))
          .toList();

      // `.first` threw a StateError on an empty match - the account's section
      // filtered out by region, or no section available at all. Nothing caught
      // it, so `isLoading` was never cleared and the screen stayed on its
      // skeleton for ever. It also handed the section dropdown a value that was
      // not one of its items. Falling back to the first available section, or to
      // none, leaves the dropdown on its "Select Section" hint instead.
      final SectionModel? ownSection = sectionsList.where((element) => element.id == userModel.value.sectionId).firstOrNull;
      selectedSectionModel.value = ownSection ?? (sectionsList.isEmpty ? SectionModel() : sectionsList.first);
    });
    await getSubscriptionPlanList();
    await getPaymentSettings();
    isLoading.value = false;
  }

  Future<void> getSubscriptionPlanList() async {
    subscriptionPlanList.clear();
    await FireStoreUtils.getSubscriptionCommissionPlanById(selectedSectionModel.value.id ?? '').then((value) {
      for (var element in value) {
        // The commission plan by its flag, never its name: the admin can
        // rename it (as the section names, F62).
        if (selectedSectionModel.value.adminCommision?.isEnabled == true && element.isCommissionPlan == true) {
          subscriptionPlanList.add(element);
        }
      }
    });
    if (Constant.isSubscriptionModelApplied && selectedSectionModel.value.id != null) {
      await FireStoreUtils.getAllSubscriptionPlans(selectedSectionModel.value.id ?? '').then((value) {
        for (var element in value) {
          subscriptionPlanList.add(element);
        }
      });
    }
    // No plan at all (no commission on the section and no subscription
    // model): `.first` threw, and the screen stayed on its skeleton.
    if (userModel.value.subscriptionPlanId == null && subscriptionPlanList.isNotEmpty) {
      selectedSubscriptionPlan.value = subscriptionPlanList.first;
    }
  }

  Rx<UserModel> userModel = UserModel().obs;

  RxString selectedPaymentMethod = ''.obs;

  Rx<WalletSettingModel> walletSettingModel = WalletSettingModel().obs;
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

  final Razorpay razorPay = Razorpay();

  Future<void> getPaymentSettings() async {
    await FireStoreUtils.getPaymentSettingsData().then((value) {
      stripeModel.value = StripeModel.fromJson(jsonDecode(Preferences.getString(Preferences.stripeSettings)));
      payPalModel.value = PayPalModel.fromJson(jsonDecode(Preferences.getString(Preferences.paypalSettings)));
      payStackModel.value = PayStackModel.fromJson(jsonDecode(Preferences.getString(Preferences.payStack)));
      mercadoPagoModel.value = MercadoPagoModel.fromJson(jsonDecode(Preferences.getString(Preferences.mercadoPago)));
      flutterWaveModel.value = FlutterWaveModel.fromJson(jsonDecode(Preferences.getString(Preferences.flutterWave)));
      paytmModel.value = PaytmModel.fromJson(jsonDecode(Preferences.getString(Preferences.paytmSettings)));
      payFastModel.value = PayFastModel.fromJson(jsonDecode(Preferences.getString(Preferences.payFastSettings)));
      razorPayModel.value = RazorPayModel.fromJson(jsonDecode(Preferences.getString(Preferences.razorpaySettings)));
      midTransModel.value = MidTrans.fromJson(jsonDecode(Preferences.getString(Preferences.midTransSettings)));
      orangeMoneyModel.value = OrangeMoney.fromJson(jsonDecode(Preferences.getString(Preferences.orangeMoneySettings)));
      xenditModel.value = Xendit.fromJson(jsonDecode(Preferences.getString(Preferences.xenditSettings)));
      walletSettingModel.value = WalletSettingModel.fromJson(jsonDecode(Preferences.getString(Preferences.walletSettings)));
    });
    // Hide gateways not offered in the store's region (non-empty `regionIds`
    // that excludes it). Done before Stripe setup and the wallet default.
    await RegionService.loadGatewayRegionIds();
    final String? regionId = RegionService.storeRegionId;
    bool offered(String docName) => RegionService.isGatewayAvailable(docName, regionId);
    if (!offered("stripeSettings")) stripeModel.value.isEnabled = false;
    if (!offered("paypalSettings")) payPalModel.value.isEnabled = false;
    if (!offered("payStack")) payStackModel.value.isEnable = false;
    if (!offered("MercadoPago")) mercadoPagoModel.value.isEnabled = false;
    if (!offered("flutterWave")) flutterWaveModel.value.isEnable = false;
    if (!offered("PaytmSettings")) paytmModel.value.isEnabled = false;
    if (!offered("payFastSettings")) payFastModel.value.isEnable = false;
    if (!offered("razorpaySettings")) razorPayModel.value.isEnabled = false;
    if (!offered("midtrans_settings")) midTransModel.value.enable = false;
    if (!offered("orange_money_settings")) orangeMoneyModel.value.enable = false;
    if (!offered("xendit_settings")) xenditModel.value.enable = false;
    if (!offered("walletSettings")) walletSettingModel.value.isEnabled = false;
    // Offered only when the store's region is known and in their own country
    // (RegionService.gatewaySettings).
    hostedSettings.assignAll({for (final g in HostedGateways.all) g.method: HostedGatewaySettings.fromJson(RegionService.gatewaySettings(g.prefsKey, regionId))});

    if (stripeModel.value.isEnabled == true) {
      Stripe.publishableKey = stripeModel.value.clientpublishableKey.toString();
      Stripe.merchantIdentifier = 'spideli Store';
      Stripe.instance.applySettings();
    }
    razorPay.on(Razorpay.EVENT_PAYMENT_SUCCESS, handlePaymentSuccess);
    razorPay.on(Razorpay.EVENT_EXTERNAL_WALLET, handleExternalWaller);
    razorPay.on(Razorpay.EVENT_PAYMENT_ERROR, handlePaymentError);
    if (walletSettingModel.value.isEnabled == true) {
      selectedPaymentMethod.value = PaymentGateway.wallet.name;
    }
    isLoading.value = false;
  }

  void handlePaymentSuccess(PaymentSuccessResponse response) {
    Get.back();
    ShowToastDialog.showToast("Payment Successful!!".tr);
    final StorePlanPurchase? purchase = _razorPayPurchase;
    if (purchase != null) unawaited(recordPaid(purchase));
  }

  void handleExternalWaller(ExternalWalletResponse response) {
    Get.back();
    ShowToastDialog.showToast(ExternalWallet.processingMessage(response.walletName));
  }

  void handlePaymentError(PaymentFailureResponse response) {
    Get.back();
    if (response.code == Razorpay.NETWORK_ERROR) {
      TransactionGuard.show(const UnconfirmedException());
      return;
    }
    ShowToastDialog.showToast("Payment Failed!!".tr);
  }

  /// A payment or a purchase is being sent: one tap, one request.
  RxBool busy = false.obs;

  /// What is bought with [method], identified before anything is paid.
  StorePlanPurchase _purchase(String method) => StorePlanPurchase.of(
    user: userModel.value,
    plan: selectedSubscriptionPlan.value,
    section: selectedSectionModel.value,
    method: method,
    amount: totalAmount.value,
    userId: FireStoreUtils.getCurrentUid(),
  );

  /// Opens the selected gateway: nothing is opened offline, nor while a plan
  /// already paid for is still to be saved.
  Future<void> openPayment(Future<void> Function(StorePlanPurchase purchase) open) async {
    if (busy.value) return;
    busy.value = true;
    try {
      await TransactionGuard.requireOnline();
      if (StorePlanPurchase.paidNotSaved) throw const UnconfirmedException(paid: true);
      await open(_purchase(selectedPaymentMethod.value));
    } catch (e) {
      ShowToastDialog.closeLoader();
      TransactionGuard.show(e, refused: "Something went wrong, please contact admin.");
    } finally {
      busy.value = false;
    }
  }

  /// A request that opens a payment and takes no money: bounded, and its
  /// loader always closes.
  Future<T> _request<T>(Future<T> Function() send) async {
    ShowToastDialog.showLoader("Please wait".tr);
    try {
      return await TransactionGuard.gateway(send);
    } finally {
      ShowToastDialog.closeLoader();
    }
  }

  /// How a payment page ended: null is not known.
  Future<void> _pageClosed(Object? result, StorePlanPurchase purchase, {String? unsuccessful = "Payment UnSuccessful!!"}) async {
    if (result == true) {
      ShowToastDialog.showToast("Payment Successful!!".tr);
      await recordPaid(purchase);
    } else if (result == null) {
      TransactionGuard.show(const UnconfirmedException());
    } else if (unsuccessful != null) {
      ShowToastDialog.showToast(unsuccessful.tr);
    }
  }

  /// The currency [createStripeIntent] asks Stripe for (the amount in its cents).
  static const String stripeCurrency = 'USD';

  /// Null when Stripe can charge a plan priced in [currency] (the store's
  /// live currency), else why not. The intent is in [stripeCurrency]: since
  /// the sheet charges (21 Dec 2026), a 15000 XAF plan would be charged
  /// 15000 USD. Until this app charges its own currency, as the customer app
  /// does (GatewayCharge), Stripe takes plans in [stripeCurrency] only.
  static String? stripeRefusal(String? currency) => (currency ?? '').trim().toUpperCase() == stripeCurrency
      ? null
      : '@method cannot take payments in this currency. Choose another payment method.'.trParams({'method': 'Stripe'});

  // Strip
  Future<void> stripeMakePayment({required String amount, required StorePlanPurchase purchase}) async {
    final String? refusal = stripeRefusal(RegionService.liveCurrency?.code);
    if (refusal != null) {
      ShowToastDialog.showToast(refusal);
      return;
    }
    final Map<String, dynamic> paymentIntentData = await _request(() => createStripeIntent(amount: amount));
    if (paymentIntentData.containsKey("error")) {
      Get.back();
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      return;
    }
    await Stripe.instance.initPaymentSheet(
      paymentSheetParameters: SetupPaymentSheetParameters(
        paymentIntentClientSecret: paymentIntentData['client_secret'],
        allowsDelayedPaymentMethods: false,
        googlePay: const PaymentSheetGooglePay(merchantCountryCode: 'US', testEnv: true, currencyCode: "USD"),
        // Not custom flow: presentPaymentSheet() itself confirms (charges).
        customFlow: false,
        style: ThemeMode.system,
        appearance: PaymentSheetAppearance(colors: PaymentSheetAppearanceColors(primary: AppThemeData.primary300)),
        merchantDisplayName: 'GoRide',
      ),
    );
    await displayStripePaymentSheet(purchase: purchase);
  }

  Future<void> displayStripePaymentSheet({required StorePlanPurchase purchase}) async {
    try {
      MaintenanceMode.holdBriefly();
      await Stripe.instance.presentPaymentSheet();
    } on StripeException catch (e) {
      var lo1 = jsonEncode(e);
      var lo2 = jsonDecode(lo1);
      StripePayFailedModel lom = StripePayFailedModel.fromJson(lo2);
      ShowToastDialog.showToast(lom.error.message);
      return;
    }
    ShowToastDialog.showToast("Payment successfully".tr);
    Get.back(result: true);
    await recordPaid(purchase);
  }

  Future<Map<String, dynamic>> createStripeIntent({required String amount}) async {
    Map<String, dynamic> body = {
      'amount': ((double.parse(amount) * 100).round()).toString(),
      'currency': stripeCurrency,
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
    );

    return jsonDecode(response.body);
  }

  //mercadoo
  Future<void> mercadoPagoMakePayment({required String amount, required StorePlanPurchase purchase}) async {
    final headers = {'Authorization': 'Bearer ${mercadoPagoModel.value.accessToken}', 'Content-Type': 'application/json'};

    final body = jsonEncode({
      "items": [
        {
          "title": "Test",
          "description": "Test Payment",
          "quantity": 1,
          "currency_id": "BRL", // or your preferred currency
          "unit_price": double.parse(amount),
        },
      ],
      "payer": {"email": userModel.value.email},
      "back_urls": {"failure": "${Constant.globalUrl}payment/failure", "pending": "${Constant.globalUrl}payment/pending", "success": "${Constant.globalUrl}payment/success"},
      "auto_return": "approved", // Automatically return after payment is approved
    });

    final response = await _request(() => http.post(Uri.parse("https://api.mercadopago.com/checkout/preferences"), headers: headers, body: body));

    if (response.statusCode == 200 || response.statusCode == 201) {
      final data = jsonDecode(response.body);
      await _pageClosed(await Get.to(MercadoPagoScreen(initialURl: data['init_point'])), purchase);
    } else {
      print('Error creating preference: ${response.body}');
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
    }
  }

  //Paypal
  Future<void> paypalPaymentSheet(String amount, context, StorePlanPurchase purchase) async {
    MaintenanceMode.holdBriefly();
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (BuildContext context) => UsePaypal(
          sandboxMode: payPalModel.value.isLive == true ? false : true,
          clientId: payPalModel.value.paypalClient ?? '',
          secretKey: payPalModel.value.paypalSecret ?? '',
          returnURL: "com.parkme://paypalpay",
          cancelURL: "com.parkme://paypalpay",
          transactions: [
            {
              "amount": {
                "total": amount,
                "currency": "USD",
                "details": {"subtotal": amount},
              },
            },
          ],
          note: "Contact us for any questions on your order.",
          onSuccess: (Map params) async {
            unawaited(recordPaid(purchase, pageCloses: true));
            ShowToastDialog.showToast("Payment Successful!!".tr);
          },
          onError: (error) {
            // The answer of the payment itself was lost: its page offers to
            // ask again for the same payment.
            final Object? cause = error is Map ? error['message'] : null;
            if (cause != null && TransactionGuard.failureOf(cause) == TransactionFailure.unconfirmed) {
              TransactionGuard.show(const UnconfirmedException());
              return;
            }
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
  Future<void> payStackPayment(String totalAmount, StorePlanPurchase purchase) async {
    final PayStackUrlModel? value = await _request(
      () async => await PayStackURLGen.payStackURLGen(
        amount: (double.parse(totalAmount) * 100).toString(),
        currency: "ZAR",
        secretKey: payStackModel.value.secretKey.toString(),
        userModel: userModel.value,
      ),
    );
    if (value == null) {
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      return;
    }
    final result = await Get.to(
      PayStackScreen(
        secretKey: payStackModel.value.secretKey.toString(),
        callBackUrl: payStackModel.value.callbackURL.toString(),
        initialURl: value.data.authorizationUrl,
        amount: totalAmount,
        reference: value.data.reference,
      ),
    );
    await _pageClosed(result, purchase);
  }

  //flutter wave Payment Method
  Future<void> flutterWaveInitiatePayment({required String amount, required StorePlanPurchase purchase}) async {
    final url = Uri.parse('https://api.flutterwave.com/v3/payments');
    final headers = {'Authorization': 'Bearer ${flutterWaveModel.value.secretKey}', 'Content-Type': 'application/json'};

    final body = jsonEncode({
      // One reference per purchase, the same on every attempt.
      "tx_ref": "${Platform.isAndroid ? 'AndroidRef' : 'IOSRef'}${DateTime.now().year}${purchase.id}",
      "amount": amount,
      "currency": "NGN",
      "redirect_url": "${Constant.globalUrl}payment/success",
      "payment_options": "ussd, card, barter, payattitude",
      "customer": {
        "email": userModel.value.email.toString(),
        "phonenumber": userModel.value.phoneNumber, // Add a real phone number
        "name": userModel.value.fullName(), // Add a real customer name
      },
      "customizations": {"title": "Payment for Services", "description": "Payment for XYZ services"},
    });

    final response = await _request(() => http.post(url, headers: headers, body: body));

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      await _pageClosed(await Get.to(MercadoPagoScreen(initialURl: data['data']['link'])), purchase);
    } else {
      print('Payment initialization failed: ${response.body}');
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
    }
  }

  // payFast
  Future<void> payFastPayment({required String amount, required StorePlanPurchase purchase}) async {
    final String html = await _request(() => PayStackURLGen.getPayHTML(payFastSettingData: payFastModel.value, amount: amount.toString(), userModel: userModel.value));
    final Object? isDone = await Get.to(PayFastScreen(htmlData: html, payFastSettingData: payFastModel.value));
    if (isDone == true) {
      Get.back();
      ShowToastDialog.showToast("Payment successfully".tr);
      await recordPaid(purchase);
    } else if (isDone == null) {
      TransactionGuard.show(const UnconfirmedException());
    } else {
      Get.back();
      ShowToastDialog.showToast("Payment Failed".tr);
    }
  }

  ///Paytm payment function
  Future<void> getPaytmCheckSum(context, {required double amount}) async {
    final String orderId = DateTime.now().millisecondsSinceEpoch.toString();
    String getChecksum = "${Constant.globalUrl}payments/getpaytmchecksum";

    final response = await _request(
      () => http.post(
        Uri.parse(getChecksum),
        headers: {},
        body: {"mid": paytmModel.value.paytmMID.toString(), "order_id": orderId, "key_secret": paytmModel.value.pAYTMMERCHANTKEY.toString()},
      ),
    );

    final data = jsonDecode(response.body);
    await _request(() => verifyCheckSum(checkSum: data["code"], amount: amount, orderId: orderId));
    final GetPaymentTxtTokenModel result = await _request(() => initiatePayment(amount: amount, orderId: orderId));
    String callback = "";
    if (paytmModel.value.isSandboxEnabled == true) {
      callback = "${callback}https://securegw-stage.paytm.in/theia/paytmCallback?ORDER_ID=$orderId";
    } else {
      callback = "${callback}https://securegw.paytm.in/theia/paytmCallback?ORDER_ID=$orderId";
    }
    await startTransaction(context, txnTokenBy: result.body.txnToken, orderId: orderId, amount: amount, callBackURL: callback, isStaging: paytmModel.value.isSandboxEnabled);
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

  /// What the open Razorpay checkout pays for.
  StorePlanPurchase? _razorPayPurchase;

  Future<void> razorPayPayment(StorePlanPurchase purchase) async {
    final CreateRazorPayOrderModel? result = await _request(
      () => RazorPayController().createOrderRazorPay(amount: (double.parse(totalAmount.value.toString()) * 100).round(), razorpayModel: razorPayModel.value),
    );
    if (result == null) {
      Get.back();
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      return;
    }
    _razorPayPurchase = purchase;
    openCheckout(amount: totalAmount.value.toString(), orderId: result.id);
  }

  void openCheckout({required amount, required orderId}) async {
    var options = {
      'key': razorPayModel.value.razorpayKey,
      'amount': amount * 100,
      'name': 'spideli',
      'order_id': orderId,
      "currency": "INR",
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

  RxDouble totalAmount = 0.0.obs;

  /// A free plan, or one paid from the wallet.
  Future<void> placeOrder() async {
    if (busy.value) return;
    busy.value = true;
    ShowToastDialog.showLoader("Please wait".tr);
    final int mark = TransactionGuard.mark();
    StorePlanPurchase? purchase;
    try {
      // A plan paid by a gateway and not saved yet must not be bought again.
      if (StorePlanPurchase.paidNotSaved) throw const UnconfirmedException(paid: true);
      purchase = _purchase(selectedPaymentMethod.value);
      final num? newTotal = await purchase.buy();
      if (newTotal != null) userModel.value.walletAmount = newTotal;
      ShowToastDialog.closeLoader();
      _granted(purchase, navigate: !TransactionGuard.leftSince(mark));
    } on InsufficientStoreFunds {
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast("You don't have sufficient wallet balance to purchase the subscription plan".tr);
    } catch (e) {
      ShowToastDialog.closeLoader();
      if (purchase != null) _waitFor(purchase);
      TransactionGuard.show(e, refused: "Payment failed. Please try again.");
    } finally {
      busy.value = false;
    }
  }

  /// A gateway has taken the money for [purchase]. [pageCloses]: the gateway's
  /// page closes itself right after.
  Future<void> recordPaid(StorePlanPurchase purchase, {bool pageCloses = false}) async {
    Object? error;
    final Future<void> saving = purchase.recordPaid().catchError((Object e) {
      error = e;
    });
    if (pageCloses) await Future<void>.delayed(const Duration(milliseconds: 500));
    ShowToastDialog.showLoader("Please wait".tr);
    final int mark = TransactionGuard.mark();
    await saving;
    ShowToastDialog.closeLoader();
    final Object? e = error;
    if (e == null) {
      _granted(purchase, navigate: !TransactionGuard.leftSince(mark));
      return;
    }
    if (TransactionGuard.failureOf(e) == TransactionFailure.busy) return;
    _waitFor(purchase);
    // Refused or not, it is kept and saved later: never "failed", never again.
    TransactionGuard.show(const UnconfirmedException(paid: true));
  }

  /// The purchase whose result is not known, and the page the store was on.
  ({StorePlanPurchase purchase, String route})? _waiting;

  void _waitFor(StorePlanPurchase purchase) => _waiting = (purchase: purchase, route: Get.currentRoute);

  void _onSettled(PendingTransaction t, bool done) {
    final waiting = _waiting;
    if (!done || waiting == null || waiting.purchase.id != t.id) return;
    _waiting = null;
    final bool navigate = Get.currentRoute == waiting.route;
    // The "could not confirm" message, when it is still open.
    if (navigate && Get.isDialogOpen == true) Get.back();
    _granted(waiting.purchase, navigate: navigate);
  }

  /// The plan is bought: the session follows it.
  void _granted(StorePlanPurchase purchase, {required bool navigate}) {
    final UserModel user = userModel.value;
    user.subscriptionPlanId = purchase.plan.id;
    user.subscriptionPlan = purchase.plan;
    user.subscriptionExpiryDate = purchase.expiry;
    user.sectionId = purchase.section.id;
    user.adminCommissionModel = purchase.section.adminCommision;
    if (purchase.vendorId.isNotEmpty) Constant.vendorAdminCommission = purchase.section.adminCommision;
    Constant.userModel = user;
    if (!navigate) return;
    if (purchase.plan.features?.ownerMobileApp == true) {
      dynamic argumentData = Get.arguments;
      if (argumentData == null) {
        Get.offAll(const DashBoardScreen());
      } else {
        Get.back(result: true);
      }
      ShowToastDialog.showToast("Success! You’ve unlocked your subscription benefits starting today.".tr);
    } else {
      Get.offAll(const AppNotAccessScreen());
    }
  }

  //Midtrans payment
  Future<void> midtransMakePayment({required String amount, required StorePlanPurchase purchase}) async {
    final String url = await _request(() => createPaymentLink(amount: amount));
    if (url != '') {
      await _pageClosed(await Get.to(() => MidtransScreen(initialURl: url)), purchase, unsuccessful: "Payment Unsuccessful!!");
    } else {
      ShowToastDialog.showToast("something went wrong, please contact admin.".tr);
    }
  }

  Future<String> createPaymentLink({required amount}) async {
    var ordersId = Constant.getUuid();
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

  Future<void> orangeMakePayment({required String amount, required BuildContext context, required StorePlanPurchase purchase}) async {
    reset();
    var id = Constant.getUuid();
    final String paymentURL = '${await _request<Object?>(() async => await fetchToken(context: context, orderId: id, amount: amount, currency: 'USD')) ?? ''}';
    if (paymentURL != '') {
      final result = await Get.to(
        () => OrangeMoneyScreen(initialURl: paymentURL, accessToken: accessToken, amount: amount, orangePay: orangeMoneyModel.value, orderId: orderId, payToken: payToken),
      );
      await _pageClosed(result, purchase, unsuccessful: null);
    } else {
      ShowToastDialog.showToast("Payment Unsuccessful!!".tr);
    }
  }

  Future fetchToken({required String orderId, required String currency, required BuildContext context, required String amount}) async {
    String apiUrl = 'https://api.orange.com/oauth/v3/token';
    Map<String, String> requestBody = {'grant_type': 'client_credentials'};

    var response = await http.post(
      Uri.parse(apiUrl),
      headers: <String, String>{'Authorization': "Basic ${orangeMoneyModel.value.auth!}", 'Content-Type': 'application/x-www-form-urlencoded', 'Accept': 'application/json'},
      body: requestBody,
    );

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
    );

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
  Future<void> xenditPayment(String amount, StorePlanPurchase purchase) async {
    final XenditModel model = await _request(() => createXenditInvoice(amount: amount));
    if (model.id == null) {
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      return;
    }
    final result = await Get.to(() => XenditScreen(initialURl: model.invoiceUrl ?? '', transId: model.id ?? '', apiKey: xenditModel.value.apiKey!.toString()));
    await _pageClosed(result, purchase, unsuccessful: "Payment Unsuccessful!!");
  }

  // MyCoolPay, MyPVIT, Sebpay: opened and confirmed by the server
  // (payments/functions); the plan is granted only when the server says paid.
  Future<void> hostedGatewayPayment({required String amount, required StorePlanPurchase purchase}) async {
    final String method = selectedPaymentMethod.value;
    final HostedGatewayCharge? charge = HostedGatewayCharge.start(method, amount, RegionService.liveCurrency?.code);
    if (charge == null) return;
    final HostedCheckoutOutcome outcome = await HostedGatewayCheckout.pay(
      method: method,
      charge: charge,
      regionId: RegionService.storeRegionId,
      purpose: 'store_subscription',
      reason: selectedSubscriptionPlan.value.name,
      name: userModel.value.fullName(),
      phone: userModel.value.phoneNumber,
      email: userModel.value.email,
    );
    if (outcome.paid) {
      ShowToastDialog.showToast("Payment Successful!!".tr);
      await recordPaid(purchase);
    }
  }

  Future<XenditModel> createXenditInvoice({required amount}) async {
    const url = 'https://api.xendit.co/v2/invoices';
    var headers = {
      'Content-Type': 'application/json',
      'Authorization': generateBasicAuthHeader(xenditModel.value.apiKey!.toString()),
      // 'Cookie': '__cf_bm=yERkrx3xDITyFGiou0bbKY1bi7xEwovHNwxV1vCNbVc-1724155511-1.0.1.1-jekyYQmPCwY6vIJ524K0V6_CEw6O.dAwOmQnHtwmaXO_MfTrdnmZMka0KZvjukQgXu5B.K_6FJm47SGOPeWviQ',
    };

    final body = jsonEncode({
      'external_id': Constant.getUuid(),
      'amount': amount,
      'payer_email': 'customer@domain.com',
      'description': 'Test - VA Successful invoice payment',
      'currency': 'IDR', //IDR, PHP, THB, VND, MYR
    });

    final response = await http.post(Uri.parse(url), headers: headers, body: body);

    if (response.statusCode == 200 || response.statusCode == 201) {
      XenditModel model = XenditModel.fromJson(jsonDecode(response.body));
      return model;
    } else {
      return XenditModel();
    }
  }
}

enum PaymentGateway { payFast, mercadoPago, paypal, stripe, flutterWave, payStack, paytm, razorpay, cod, wallet, midTrans, orangeMoney, xendit, myCoolPay, myPvit, sebpayCm, sebpayGn, pispi }
