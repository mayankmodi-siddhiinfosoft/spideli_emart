import 'dart:developer';

import 'package:spideliprovider/utils/maintenance_mode.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/constant/show_toast_dialog.dart';
import 'package:spideliprovider/controller/dashboard_controller.dart';
import 'package:spideliprovider/main.dart';
import 'package:spideliprovider/model/payment_model/flutter_wave_model.dart';
import 'package:spideliprovider/model/payment_model/getPaytmTxtToken.dart';
import 'package:spideliprovider/model/payment_model/hosted_gateway_settings.dart';
import 'package:spideliprovider/model/payment_model/mercado_pago_model.dart';
import 'package:spideliprovider/model/payment_model/mid_trans.dart';
import 'package:spideliprovider/model/payment_model/orange_money.dart';
import 'package:spideliprovider/model/payment_model/pay_fast_model.dart';
import 'package:spideliprovider/model/payment_model/pay_stack_model.dart';
import 'package:spideliprovider/model/payment_model/paypal_model.dart';
import 'package:spideliprovider/model/payment_model/paytm_model.dart';
import 'package:spideliprovider/model/payment_model/razorpay_model.dart';
import 'package:spideliprovider/model/payment_model/wallet_setting_model.dart';
import 'package:spideliprovider/model/payment_model/xendit.dart';
import 'package:spideliprovider/model/sectionModel.dart';
import 'package:spideliprovider/model/stripeSettingData.dart';
import 'package:spideliprovider/model/subscription_plan_model.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/payment/MercadoPagoScreen.dart';
import 'package:spideliprovider/payment/PayFastScreen.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateway_checkout.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateways.dart';
import 'package:spideliprovider/payment/midtrans_screen.dart';
import 'package:spideliprovider/payment/rozorpayConroller.dart';
import 'package:spideliprovider/payment/orangePayScreen.dart';
import 'package:spideliprovider/payment/paystack/pay_stack_screen.dart';
import 'package:spideliprovider/payment/paystack/pay_stack_url_model.dart';
import 'package:spideliprovider/payment/paystack/paystack_url_genrater.dart';
import 'package:spideliprovider/payment/stripe_failed_model.dart';
import 'package:spideliprovider/payment/xenditModel.dart';
import 'package:spideliprovider/payment/xenditScreen.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/region_service.dart';
import 'package:spideliprovider/themes/app_colors.dart';
import 'package:spideliprovider/ui/dashboard/dashboard_screen.dart';
import 'package:spideliprovider/ui/subscription_plan_screen/app_not_access_screen.dart';
import 'package:flutter_paypal/flutter_paypal.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:get/get.dart';
import 'dart:convert';
import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'dart:math' as maths;
import 'package:http/http.dart' as http;
import 'package:razorpay_flutter/razorpay_flutter.dart';

import '../constant/constants.dart' as Constant;
import 'package:spideliprovider/utils/external_wallet.dart';
import 'package:spideliprovider/utils/plan_purchase.dart';
import 'package:spideliprovider/utils/transaction_guard.dart';

class SubscriptionController extends GetxController {
  RxBool isLoading = true.obs;
  RxBool isShowAppBar = false.obs;
  RxBool isDropdownDisable = false.obs;
  RxList<SubscriptionPlanModel> subscriptionPlanList = <SubscriptionPlanModel>[].obs;
  Rx<SubscriptionPlanModel> selectedSubscriptionPlan = SubscriptionPlanModel().obs;
  Rx<User> userModel = User().obs;

  RxDouble totalAmount = 0.0.obs;
  RxString selectedPaymentMethod = ''.obs;

  RxList<SectionModel> sectionsVal = <SectionModel>[].obs;
  Rx<SectionModel> selectedSectionModeldata = SectionModel().obs;

  @override
  void onInit() {
    getArgument();
    getInitPlanSettings();
    getPaymentSettings();
    super.onInit();
  }

  getArgument() async {
    try {
      dynamic argumentData = Get.arguments;
      if (argumentData != null) {
        isShowAppBar.value = argumentData['isShowAppBar'] ?? false;
        isDropdownDisable.value = argumentData['isDropdownDisable'] ?? false;
      }
    } catch (e) {
      log("Error :: ${e}");
    }
  }

  /// The plan being bought, worked out before its payment.
  PlanPurchase? _purchase;

  /// A purchase is under way: its button shows it and takes no other tap.
  final RxBool paying = false.obs;

  /// Pays the selected plan with the selected method.
  Future<void> payNow(BuildContext context) => _once(() => _pay(context));

  /// Takes the selected free (or commission) plan.
  Future<void> takeFreePlan() => _once(() async {
        selectedPaymentMethod.value = 'free';
        if (await _prepare()) await setOrder();
      }, free: true);

  Future<void> _once(Future<void> Function() action, {bool free = false}) async {
    if (paying.value) return;
    // Paid, and not saved yet: never paid again.
    if (!free && PlanPurchase.paidToSave) {
      TransactionGuard.show(const UnconfirmedException(paid: true));
      return;
    }
    paying.value = true;
    Object? failure;
    try {
      await action();
    } catch (e) {
      failure = e;
    } finally {
      paying.value = false;
    }
    if (failure != null) TransactionGuard.show(failure, refused: "Something went wrong, please contact admin.");
  }

  /// The purchase, with its id and what it writes, before any payment: a gateway
  /// is not opened when the services it must write to cannot be read. False when
  /// a plan came on the account since this screen read it (an earlier payment,
  /// saved meanwhile): the app opens with it and nothing is paid.
  Future<bool> _prepare() async {
    final User before = userModel.value;
    final User? now = before.id.isEmpty ? null : await FireStoreUtils.beforeSending(() => FireStoreUtils.getCurrentUser(before.id));
    if (now != null) {
      userModel.value = now;
      if (now.subscriptionPlanId != null && planStamp(now) != planStamp(before)) {
        MyAppState.currentUser = now;
        if (now.sectionId.isNotEmpty) selectedSectionModel = await FireStoreUtils.beforeSending(() => FireStoreUtils.getSectionsById(now.sectionId));
        _planReady(left: false);
        return false;
      }
    }
    _purchase = PlanPurchase(
      plan: selectedSubscriptionPlan.value,
      section: selectedSectionModeldata.value,
      user: userModel.value,
      method: selectedPaymentMethod.value,
      amount: totalAmount.value,
      serviceIds: await FireStoreUtils.beforeSending(FireStoreUtils.getProviderServiceIds),
    );
    return true;
  }

  /// Tells one plan on an account from the next, a renewal of the same included.
  static String planStamp(User user) => '${user.subscriptionPlanId}|${user.subscriptionExpiryDate}|${user.subscriptionPlan?.createdAt}';

  Future<void> _pay(BuildContext context) async {
    final String method = selectedPaymentMethod.value;
    final String amount = totalAmount.value.toString();
    if (method == '') {
      ShowToastDialog.showToast("Please Select Payment Method.".tr);
      return;
    }
    if (method == PaymentGateway.wallet.name && userModel.value.walletAmount < totalAmount.value) {
      ShowToastDialog.showToast("You don't have sufficient wallet balance to purchase the subscription plan".tr);
      return;
    }
    if (method != PaymentGateway.wallet.name) await TransactionGuard.requireOnline();
    if (!await _prepare()) return;
    if (method == PaymentGateway.wallet.name) {
      await setOrder();
    } else if (method == PaymentGateway.stripe.name) {
      await stripeMakePayment(amount: amount);
    } else if (method == PaymentGateway.paypal.name) {
      if (context.mounted) paypalPaymentSheet(amount, context);
    } else if (method == PaymentGateway.payStack.name) {
      await payStackPayment(amount);
    } else if (method == PaymentGateway.mercadoPago.name) {
      await mercadoPagoMakePayment(amount: amount);
    } else if (method == PaymentGateway.flutterWave.name) {
      await flutterWaveInitiatePayment(amount: amount);
    } else if (method == PaymentGateway.payFast.name) {
      await payFastPayment(amount: amount);
    } else if (method == PaymentGateway.paytm.name) {
      await getPaytmCheckSum(amount: double.parse(amount));
    } else if (method == PaymentGateway.midTrans.name) {
      await midtransMakePayment(amount: amount);
    } else if (method == PaymentGateway.orangeMoney.name) {
      await orangeMakePayment(amount: amount);
    } else if (method == PaymentGateway.xendit.name) {
      await xenditPayment(amount);
    } else if (method == PaymentGateway.razorpay.name) {
      final result = await TransactionGuard.gateway(() => RazorPayController().createOrderRazorPay(amount: double.parse(amount).toInt(), razorpayModel: razorPayModel.value));
      if (result == null) {
        ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      } else {
        openCheckout(amount: amount, orderId: result.id);
      }
    } else if (HostedGateways.isHosted(method)) {
      await hostedGatewayPayment(amount: amount);
    } else {
      ShowToastDialog.showToast("Please select payment method".tr);
    }
  }

  /// A payment page closed: [result] true = paid, false = refused or left by the
  /// user, null = not confirmed.
  Future<void> _pageClosed(Object? result, {String unsuccessful = "Payment UnSuccessful!!"}) async {
    if (result == true) {
      ShowToastDialog.showToast("Payment Successful!!".tr);
      await setOrder();
    } else if (result == false) {
      ShowToastDialog.showToast(unsuccessful);
    } else {
      TransactionGuard.show(const UnconfirmedException());
    }
  }

  /// Saves the plan of [_purchase]: free or by wallet, all in one transaction;
  /// paid by a gateway, recorded until it is saved.
  Future<void> setOrder() async {
    final PlanPurchase? purchase = _purchase;
    if (purchase == null) return;
    final int mark = TransactionGuard.mark();
    // Also when a gateway's callback brought us here, its page closed already.
    paying.value = true;
    ShowToastDialog.showLoader("Please wait".tr);
    Object? failure;
    num? balance;
    try {
      if (purchase.byGateway) {
        await TransactionGuard.record(
          scope: purchase.scope,
          id: purchase.id,
          label: 'Subscription',
          guard: '$subscriptionHistory/${purchase.id}',
          writes: purchase.paidWrites(Timestamp.now(), regionId: FireStoreUtils.ownProviderRegionId()),
        );
      } else {
        balance = await FireStoreUtils.buyPlan(purchase);
      }
    } catch (e) {
      failure = e;
    } finally {
      paying.value = false;
      ShowToastDialog.closeLoader();
    }
    if (failure is InsufficientBalanceException) {
      ShowToastDialog.showToast("You don't have sufficient wallet balance to purchase the subscription plan".tr);
    } else if (failure != null && purchase.byGateway) {
      // Refused or not, it was paid: it stays on the device to be saved.
      TransactionGuard.show(TransactionGuard.failureOf(failure) == TransactionFailure.busy ? failure : const UnconfirmedException(paid: true));
    } else if (failure != null) {
      TransactionGuard.show(failure);
    } else {
      purchase.applyTo(userModel.value, Timestamp.now());
      if (balance != null) userModel.value.walletAmount = balance;
      selectedSectionModel = purchase.section;
      MyAppState.currentUser = userModel.value;
      _planReady(left: TransactionGuard.leftSince(mark));
    }
  }

  /// The plan is on the account: the app opens, unless the provider went on with
  /// something else of it meanwhile.
  static void _planReady({required bool left}) {
    final User? user = MyAppState.currentUser;
    if (user?.subscriptionPlan?.features?.ownerMobileApp == true) {
      if (!left || !Get.isRegistered<DashBoardController>()) {
        DashBoardController dashBoardController = Get.put(DashBoardController());
        dashBoardController.selectedDrawerIndex.value = 0;
        Get.offAll(const DashBoardScreen(), arguments: {'user': user});
      }
      ShowToastDialog.showToast("Success! You’ve unlocked your subscription benefits starting today.".tr);
    } else if (!left) {
      Get.offAll(AppNotAccessScreen());
    }
  }

  /// A purchase whose answer was lost turned out to be saved (registered in
  /// GlobalSettingController, for the whole app).
  static Future<void> planSettled(PendingTransaction t, bool done) async {
    final User? account = MyAppState.currentUser;
    // Nobody signed in yet: the splash reads the account with its plan.
    if (!done || account == null || account.id != t.uid) return;
    final User? saved = await FireStoreUtils.getCurrentUser(account.id).timeout(const Duration(seconds: 8));
    if (saved == null) return;
    MyAppState.currentUser = saved;
    if (saved.sectionId.isNotEmpty) selectedSectionModel = await FireStoreUtils.getSectionsById(saved.sectionId).timeout(const Duration(seconds: 8));
    _planReady(left: true);
  }

  getInitPlanSettings() async {
    userModel.value = await FireStoreUtils.getCurrentUser(MyAppState.currentUser!.id) ?? User();
    // Plan prices are live amounts: the provider's region currency.
    await RegionService.apply(userModel.value);
    await FireStoreUtils.getSections().then(
      (value) async {
        value.forEach((element) {
          if (element.serviceTypeFlag == "ondemand-service") {
            log('ondemand-service :: ${element.name} :: ${element.serviceTypeFlag}');
            sectionsVal.add(element);
          }
        });
        if (MyAppState.currentUser!.sectionId.isNotEmpty) {
          selectedSectionModeldata.value = sectionsVal.firstWhere((element) => element.id == MyAppState.currentUser!.sectionId);
        } else {
          selectedSectionModeldata.value = sectionsVal.first;
        }

        if (selectedSectionModeldata.value.id != null) await getSubscriptionPlanList();

        isLoading.value = false;
      },
    );
    // await getSubscriptionPlanList();
  }

  getSubscriptionPlanList() async {
    isLoading.value = true;
    await FireStoreUtils.getSubscriptionCommissionPlanById(selectedSectionModeldata.value.id.toString()).then(
      (value) {
        value.forEach(
          (element) {
            // The commission plan by its flag, never its name: the admin can
            // rename it (as the section names, F62).
            if (selectedSectionModeldata.value.adminCommision?.enable == true && element.isCommissionPlan == true) {
              subscriptionPlanList.add(element);
            }
          },
        );
      },
    );

    if (isSubscriptionModelApplied && selectedSectionModeldata.value.id != null) {
      await FireStoreUtils.getAllSubscriptionPlans(selectedSectionModeldata.value.id.toString()).then(
        (value) {
          value.forEach(
            (element) {
              subscriptionPlanList.add(element);
            },
          );
        },
      );
    }

    isLoading.value = false;
    update();
  }

  getPaymentSettings() async {
    walletSettingModel.value = await FireStoreUtils.getWalletSettingData();
    razorPayModel.value = await FireStoreUtils.getRazorPayDemo();
    payPalModel.value = await FireStoreUtils.getPaypalSettingData();
    stripeModel.value = await FireStoreUtils.getStripeSettingData();
    payStackModel.value = await FireStoreUtils.getPayStackSettingData();
    flutterWaveModel.value = await FireStoreUtils.getFlutterWaveSettingData();
    paytmModel.value = await FireStoreUtils.getPaytmSettingData();
    payFastModel.value = await FireStoreUtils.getPayFastSettingData();
    mercadoPagoModel.value = await FireStoreUtils.getMercadoPagoSettingData();
    orangeMoneyModel.value = await FireStoreUtils.getOrangeMoneySettingData();
    xenditModel.value = await FireStoreUtils.getXenditSettingData();
    midTransModel.value = await FireStoreUtils.getMidTransSettingData();
    final Map<String, HostedGatewaySettings> hosted = await FireStoreUtils.getHostedGatewaySettings();

    await _applyRegionToGateways();
    // MyCoolPay, MyPVIT, Sebpay: offered only in their own country, so none
    // while the provider's region is unknown (RegionService.hostedGatewaySettings).
    hostedSettings.assignAll({for (final g in HostedGateways.all) g.method: RegionService.hostedGatewaySettings(g, hosted[g.method], RegionService.providerRegionId)});

    if (stripeModel.value?.isEnabled == true) {
      Stripe.publishableKey = stripeModel.value?.clientpublishableKey ?? '';
      Stripe.merchantIdentifier = 'spideli';
      await Stripe.instance.applySettings();
    }

    razorPay.on(Razorpay.EVENT_PAYMENT_SUCCESS, handlePaymentSuccess);
    razorPay.on(Razorpay.EVENT_EXTERNAL_WALLET, handleExternalWaller);
    razorPay.on(Razorpay.EVENT_PAYMENT_ERROR, handlePaymentError);

    setRef();
  }

  /// Payment methods per region (spec 18.7): a gateway whose settings doc
  /// lists `regionIds` is offered only in those regions; the provider pays, so
  /// the provider's region decides. Unknown region / empty list = unchanged.
  Future<void> _applyRegionToGateways() async {
    await RegionService.apply(MyAppState.currentUser);
    await RegionService.loadGatewayRegionIds();
    final String? regionId = RegionService.providerRegionId;
    bool off(String doc) => !RegionService.isGatewayAvailable(doc, regionId);
    if (off('walletSettings')) walletSettingModel.value?.isEnabled = false;
    if (off('razorpaySettings')) razorPayModel.value?.isEnabled = false;
    if (off('paypalSettings')) payPalModel.value?.isEnabled = false;
    if (off('stripeSettings')) stripeModel.value?.isEnabled = false;
    if (off('payStack')) payStackModel.value?.isEnable = false;
    if (off('flutterWave')) flutterWaveModel.value?.isEnable = false;
    if (off('PaytmSettings')) paytmModel.value?.isEnabled = false;
    if (off('payFastSettings')) payFastModel.value?.isEnable = false;
    if (off('MercadoPago')) mercadoPagoModel.value?.isEnabled = false;
    if (off('orange_money_settings')) orangeMoneyModel.value?.enable = false;
    if (off('xendit_settings')) xenditModel.value?.enable = false;
    if (off('midtrans_settings')) midTransModel.value?.enable = false;
    walletSettingModel.refresh();
    stripeModel.refresh();
  }

  Rx<WalletSettingModel?> walletSettingModel = WalletSettingModel().obs;
  Rx<PayFastModel?> payFastModel = PayFastModel().obs;
  Rx<MercadoPagoModel?> mercadoPagoModel = MercadoPagoModel().obs;
  Rx<PayPalModel?> payPalModel = PayPalModel().obs;
  Rx<StripeSettingData?> stripeModel = StripeSettingData().obs;
  Rx<FlutterWaveModel?> flutterWaveModel = FlutterWaveModel().obs;
  Rx<PayStackModel?> payStackModel = PayStackModel().obs;
  Rx<PaytmModel?> paytmModel = PaytmModel().obs;
  Rx<RazorPayModel?> razorPayModel = RazorPayModel().obs;
  Rx<MidTrans?> midTransModel = MidTrans().obs;
  Rx<OrangeMoney?> orangeMoneyModel = OrangeMoney().obs;
  Rx<Xendit?> xenditModel = Xendit().obs;

  /// The hosted gateways' public settings (HostedGateways), by method name.
  final RxMap<String, HostedGatewaySettings> hostedSettings = <String, HostedGatewaySettings>{}.obs;

  final Razorpay razorPay = Razorpay();

  void handlePaymentSuccess(PaymentSuccessResponse response) {
    Get.back();
    ShowToastDialog.showToast("Payment Successful!!".tr);
    setOrder();
  }

  void handleExternalWaller(ExternalWalletResponse response) {
    Get.back();
    ShowToastDialog.showToast(ExternalWallet.processingMessage(response.walletName));
  }

  void handlePaymentError(PaymentFailureResponse response) {
    Get.back();
    if (response.code == Razorpay.NETWORK_ERROR) {
      TransactionGuard.show(const UnconfirmedException());
    } else {
      ShowToastDialog.showToast("Payment Failed!!".tr);
    }
  }

  String? _ref;

  setRef() {
    maths.Random numRef = maths.Random();
    int year = DateTime.now().year;
    int refNumber = numRef.nextInt(20000);
    if (Platform.isAndroid) {
      _ref = "AndroidRef$year$refNumber";
    } else if (Platform.isIOS) {
      _ref = "IOSRef$year$refNumber";
    }
  }

  /// The currency [createStripeIntent] asks Stripe for (the amount in its cents).
  static const String stripeCurrency = 'USD';

  /// Null when Stripe can charge a plan priced in [currency] (the provider's
  /// live currency), else why not. The intent is in [stripeCurrency]: since
  /// the sheet charges (21 Dec 2026), a 5000 XAF plan would be charged 5000
  /// USD. Until this app charges its own currency, as the customer app does
  /// (GatewayCharge), Stripe takes plans in [stripeCurrency] only.
  static String? stripeRefusal(String? currency) => (currency ?? '').trim().toUpperCase() == stripeCurrency
      ? null
      : '@method cannot take payments in this currency. Choose another payment method.'.trParams({'method': 'Stripe'});

  // Strip
  Future<void> stripeMakePayment({required String amount}) async {
    final String? refusal = stripeRefusal(RegionService.liveCurrency?.code);
    if (refusal != null) {
      ShowToastDialog.showToast(refusal);
      return;
    }
    bool paid = false;
    try {
      Map<String, dynamic>? paymentIntentData = await createStripeIntent(amount: amount);

      if (paymentIntentData == null || paymentIntentData.containsKey("error")) {
        ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
        return;
      }
      await Stripe.instance.initPaymentSheet(
          paymentSheetParameters: SetupPaymentSheetParameters(
              paymentIntentClientSecret: paymentIntentData['client_secret'],
              allowsDelayedPaymentMethods: false,
              googlePay: const PaymentSheetGooglePay(
                merchantCountryCode: 'US',
                testEnv: true,
                currencyCode: "USD",
              ),
              // Not custom flow: presentPaymentSheet() itself confirms (charges).
              customFlow: false,
              style: ThemeMode.system,
              appearance: PaymentSheetAppearance(
                colors: PaymentSheetAppearanceColors(
                  primary: AppColors.colorPrimary,
                ),
              ),
              merchantDisplayName: 'spideli'));
      paid = await displayStripePaymentSheet();
    } catch (e, s) {
      log("stripe: $e", stackTrace: s);
      // Never the raw exception (17 Dec 2026).
      TransactionGuard.show(e);
    }
    if (!paid) return;
    ShowToastDialog.showToast("Payment successfully".tr);
    await setOrder();
  }

  /// True when the sheet was paid.
  Future<bool> displayStripePaymentSheet() async {
    try {
      MaintenanceMode.holdBriefly();
      await Stripe.instance.presentPaymentSheet();
      return true;
    } on StripeException catch (e) {
      var lo1 = jsonEncode(e);
      var lo2 = jsonDecode(lo1);
      StripePayFailedModel lom = StripePayFailedModel.fromJson(lo2);
      ShowToastDialog.showToast(lom.error.message);
    } catch (e) {
      log("stripe sheet: $e");
      TransactionGuard.show(e);
    }
    return false;
  }

  createStripeIntent({required String amount}) async {
    try {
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
      var stripeSecret = stripeModel.value?.stripeSecret;
      var response = await TransactionGuard.gateway(() =>
          http.post(Uri.parse('https://api.stripe.com/v1/payment_intents'), body: body, headers: {'Authorization': 'Bearer $stripeSecret', 'Content-Type': 'application/x-www-form-urlencoded'}));

      return jsonDecode(response.body);
    } catch (e) {
      // No answer, or offline: said as it is.
      if (TransactionGuard.failureOf(e) != TransactionFailure.refused) rethrow;
      print(e.toString());
    }
  }

  //mercadoo
  Future<void> mercadoPagoMakePayment({required String amount}) async {
    final headers = {
      'Authorization': 'Bearer ${mercadoPagoModel.value?.accessToken}',
      'Content-Type': 'application/json',
    };

    final body = jsonEncode({
      "items": [
        {
          "title": "Test",
          "description": "Test Payment",
          "quantity": 1,
          "currency_id": "BRL", // or your preferred currency
          "unit_price": double.parse(amount),
        }
      ],
      "payer": {"email": userModel.value.email},
      "back_urls": {
        "failure": "${globalUrl}payment/failure",
        "pending": "${globalUrl}payment/pending",
        "success": "${globalUrl}payment/success",
      },
      "auto_return": "approved" // Automatically return after payment is approved
    });

    final response = await TransactionGuard.gateway(() => http.post(
          Uri.parse("https://api.mercadopago.com/checkout/preferences"),
          headers: headers,
          body: body,
        ));

    if (response.statusCode == 200 || response.statusCode == 201) {
      final data = jsonDecode(response.body);
      await _pageClosed(await Get.to(MercadoPagoScreen(initialURl: data['init_point'])));
    } else {
      print('Error creating preference: ${response.body}');
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
    }
  }

//Paypal
  paypalPaymentSheet(String amount, context) {
    MaintenanceMode.holdBriefly();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (BuildContext context) => UsePaypal(
            sandboxMode: payPalModel.value?.isLive == true ? false : true,
            clientId: payPalModel.value?.paypalClient ?? '',
            secretKey: payPalModel.value?.paypalSecret ?? '',
            returnURL: "com.parkme://paypalpay",
            cancelURL: "com.parkme://paypalpay",
            transactions: [
              {
                "amount": {
                  "total": amount,
                  "currency": "USD",
                  "details": {"subtotal": amount}
                },
              }
            ],
            note: "Contact us for any questions on your order.",
            onSuccess: (Map params) {
              ShowToastDialog.showToast("Payment Successful!!".tr);
              // PayPal's page closes itself right after this: the plan is saved
              // once it has, or its closing would count as leaving.
              Future<void>(setOrder);
            },
            onError: (error) {
              Get.back();
              // Only `message`: the payment was sent and its answer never came.
              if (error is Map && error.length == 1 && error.containsKey('message')) {
                TransactionGuard.show(const UnconfirmedException());
              } else {
                ShowToastDialog.showToast("Payment UnSuccessful!!".tr);
              }
            },
            onCancel: (params) {
              Get.back();
              ShowToastDialog.showToast("Payment UnSuccessful!!".tr);
            }),
      ),
    );
  }

  ///PayStack Payment Method
  Future<void> payStackPayment(String totalAmount) async {
    final value = await TransactionGuard.gateway(
        () => PayStackURLGen.payStackURLGen(amount: (double.parse(totalAmount) * 100).toString(), currency: "ZAR", secretKey: payStackModel.value?.secretKey ?? '', userModel: userModel.value));
    if (value != null) {
      PayStackUrlModel payStackModel0 = value;
      await _pageClosed(await Get.to(PayStackScreen(
        secretKey: payStackModel.value?.secretKey ?? '',
        callBackUrl: payStackModel.value?.callbackURL ?? '',
        initialURl: payStackModel0.data.authorizationUrl,
        amount: totalAmount,
        reference: payStackModel0.data.reference,
      )));
    } else {
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
    }
  }

  //flutter wave Payment Method
  Future<void> flutterWaveInitiatePayment({required String amount}) async {
    final url = Uri.parse('https://api.flutterwave.com/v3/payments');
    final headers = {
      'Authorization': 'Bearer ${flutterWaveModel.value?.secretKey}',
      'Content-Type': 'application/json',
    };

    final body = jsonEncode({
      "tx_ref": _ref,
      "amount": amount,
      "currency": "NGN",
      "redirect_url": "${globalUrl}payment/success",
      "payment_options": "ussd, card, barter, payattitude",
      "customer": {
        "email": userModel.value.email.toString(),
        "phonenumber": userModel.value.phoneNumber, // Add a real phone number
        "name": userModel.value.fullName(), // Add a real customer name
      },
      "customizations": {
        "title": "Payment for Services",
        "description": "Payment for XYZ services",
      }
    });

    final response = await TransactionGuard.gateway(() => http.post(url, headers: headers, body: body));

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      await _pageClosed(await Get.to(MercadoPagoScreen(initialURl: data['data']['link'])));
    } else {
      print('Payment initialization failed: ${response.body}');
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
    }
  }

  // payFast
  Future<void> payFastPayment({required String amount}) async {
    final String html = await TransactionGuard.gateway(() => PayStackURLGen.getPayHTML(payFastSettingData: payFastModel.value!, amount: amount.toString(), userModel: userModel.value));
    await _pageClosed(await Get.to(PayFastScreen(htmlData: html, payFastSettingData: payFastModel.value!)), unsuccessful: "Payment Failed");
  }

  ///Paytm payment function
  Future<void> getPaytmCheckSum({required double amount}) async {
    final String orderId = DateTime.now().millisecondsSinceEpoch.toString();
    String getChecksum = "${globalUrl}payments/getpaytmchecksum";

    final response = await TransactionGuard.gateway(() => http.post(
            Uri.parse(
              getChecksum,
            ),
            headers: {},
            body: {
              "mid": paytmModel.value?.paytmMID,
              "order_id": orderId,
              "key_secret": paytmModel.value?.pAYTMMERCHANTKEY.toString(),
            }));

    final data = jsonDecode(response.body);
    await verifyCheckSum(checkSum: data["code"], amount: amount, orderId: orderId);
    final GetPaymentTxtTokenModel? result = await initiatePayment(amount: amount, orderId: orderId);
    if (result == null) return;
    String callback = "";
    if (paytmModel.value?.isSandboxEnabled == true) {
      callback = "${callback}https://securegw-stage.paytm.in/theia/paytmCallback?ORDER_ID=$orderId";
    } else {
      callback = "${callback}https://securegw.paytm.in/theia/paytmCallback?ORDER_ID=$orderId";
    }
    await startTransaction(txnTokenBy: result.body.txnToken, orderId: orderId, amount: amount, callBackURL: callback, isStaging: paytmModel.value?.isSandboxEnabled);
  }

  Future<void> startTransaction({required String txnTokenBy, required orderId, required double amount, required callBackURL, required isStaging}) async {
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
    //       setOrder()();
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
    String getChecksum = "${globalUrl}payments/validatechecksum";
    final response = await TransactionGuard.gateway(() => http.post(
            Uri.parse(
              getChecksum,
            ),
            headers: {},
            body: {
              "mid": paytmModel.value?.paytmMID.toString(),
              "order_id": orderId,
              "key_secret": paytmModel.value?.pAYTMMERCHANTKEY.toString(),
              "checksum_value": checkSum,
            }));
    final data = jsonDecode(response.body);
    return data['status'];
  }

  Future<GetPaymentTxtTokenModel?> initiatePayment({required double amount, required orderId}) async {
    String initiateURL = "${globalUrl}payments/initiatepaytmpayment";
    String callback = "";
    if (paytmModel.value?.isSandboxEnabled == true) {
      callback = "${callback}https://securegw-stage.paytm.in/theia/paytmCallback?ORDER_ID=$orderId";
    } else {
      callback = "${callback}https://securegw.paytm.in/theia/paytmCallback?ORDER_ID=$orderId";
    }
    final response = await TransactionGuard.gateway(() => http.post(Uri.parse(initiateURL), headers: {}, body: {
          "mid": paytmModel.value?.paytmMID,
          "order_id": orderId,
          "key_secret": paytmModel.value?.pAYTMMERCHANTKEY,
          "amount": amount.toString(),
          "currency": "INR",
          "callback_url": callback,
          "custId": FireStoreUtils.getCurrentUid(),
          "issandbox": paytmModel.value?.isSandboxEnabled == true ? "1" : "2",
        }));

    final data = jsonDecode(response.body);
    if (data["body"]["txnToken"] == null || data["body"]["txnToken"].toString().isEmpty) {
      ShowToastDialog.showToast("something went wrong, please contact admin.".tr);
      return null;
    }
    return GetPaymentTxtTokenModel.fromJson(data);
  }

  void openCheckout({required amount, required orderId}) async {
    var options = {
      'key': razorPayModel.value?.razorpayKey,
      'amount': amount * 100,
      'name': 'GoRide',
      'order_id': orderId,
      "currency": "INR",
      'description': 'wallet Topup',
      'retry': {'enabled': true, 'max_count': 1},
      'send_sms_hash': true,
      'prefill': {
        'contact': userModel.value.phoneNumber,
        'email': userModel.value.email,
      },
      'external': {
        'wallets': ['paytm']
      }
    };

    try {
      MaintenanceMode.holdBriefly();
      razorPay.open(options);
    } catch (e) {
      debugPrint('Error: $e');
    }
  }

  //Midtrans payment
  Future<void> midtransMakePayment({required String amount}) async {
    final String url = await createPaymentLink(amount: amount);
    if (url != '') await _pageClosed(await Get.to(() => MidtransScreen(initialURl: url)), unsuccessful: "Payment Unsuccessful!!");
  }

  Future<String> createPaymentLink({required amount}) async {
    var ordersId = getUuid();
    final url = Uri.parse(midTransModel.value?.isSandbox == true ? 'https://api.sandbox.midtrans.com/v1/payment-links' : 'https://api.midtrans.com/v1/payment-links');

    final response = await TransactionGuard.gateway(() => http.post(
          url,
          headers: {
            'Accept': 'application/json',
            'Content-Type': 'application/json',
            'Authorization': generateBasicAuthHeader(midTransModel.value?.serverKey ?? ''),
          },
          body: jsonEncode({
            'transaction_details': {
              'order_id': ordersId,
              'gross_amount': double.parse(amount.toString()).toInt(),
            },
            'usage_limit': 2,
            "callbacks": {"finish": "https://www.google.com?merchant_order_id=$ordersId"},
          }),
        ));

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

  Future<void> orangeMakePayment({required String amount}) async {
    reset();
    var id = Constant.getUuid();
    var paymentURL = await fetchToken(orderId: id, amount: amount, currency: 'USD');
    if (paymentURL.toString() != '') {
      await _pageClosed(
          await Get.to(() => OrangeMoneyScreen(
                initialURl: paymentURL,
                accessToken: accessToken,
                amount: amount,
                orangePay: orangeMoneyModel.value!,
                orderId: orderId,
                payToken: payToken,
              )),
          unsuccessful: "Payment Unsuccessful!!");
    } else {
      ShowToastDialog.showToast("Payment Unsuccessful!!".tr);
    }
  }

  Future fetchToken({required String orderId, required String currency, required String amount}) async {
    String apiUrl = 'https://api.orange.com/oauth/v3/token';
    Map<String, String> requestBody = {
      'grant_type': 'client_credentials',
    };

    var response = await TransactionGuard.gateway(() => http.post(Uri.parse(apiUrl),
        headers: <String, String>{
          'Authorization': "Basic ${orangeMoneyModel.value!.auth!}",
          'Content-Type': 'application/x-www-form-urlencoded',
          'Accept': 'application/json',
        },
        body: requestBody));

    // Handle the response

    // Status only: the body is the Orange Money OAuth access token.
    print("Response Status Code: ${response.statusCode}");
    if (response.statusCode == 200) {
      Map<String, dynamic> responseData = jsonDecode(response.body);

      accessToken = responseData['access_token'];
      return await webpayment(amountData: amount, currency: currency, orderIdData: orderId);
    } else {
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      return '';
    }
  }

  Future webpayment({required String orderIdData, required String currency, required String amountData}) async {
    orderId = orderIdData;
    amount = amountData;
    String apiUrl = orangeMoneyModel.value!.isSandbox! == true ? 'https://api.orange.com/orange-money-webpay/dev/v1/webpayment' : 'https://api.orange.com/orange-money-webpay/cm/v1/webpayment';
    Map<String, String> requestBody = {
      "merchant_key": orangeMoneyModel.value!.merchantKey ?? '',
      "currency": orangeMoneyModel.value!.isSandbox == true ? "OUV" : currency,
      "order_id": orderId,
      "amount": amount,
      "reference": 'Y-Note Test',
      "lang": "en",
      "return_url": orangeMoneyModel.value!.returnUrl!.toString(),
      "cancel_url": orangeMoneyModel.value!.cancelUrl!.toString(),
      "notif_url": orangeMoneyModel.value!.returnUrl!.toString(),
    };

    var response = await TransactionGuard.gateway(() => http.post(
          Uri.parse(apiUrl),
          headers: <String, String>{'Authorization': 'Bearer $accessToken', 'Content-Type': 'application/json', 'Accept': 'application/json'},
          body: json.encode(requestBody),
        ));

    // Status only: the request carries the merchant key and the response the
    // pay/notif tokens.
    print("Webpayment Response Status Code: ${response.statusCode}");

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

  static reset() {
    accessToken = '';
    payToken = '';
    orderId = '';
    amount = '';
  }

  //XenditPayment
  Future<void> xenditPayment(amount) async {
    final XenditModel model = await createXenditInvoice(amount: amount);
    if (model.id == null) {
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      return;
    }
    await _pageClosed(
        await Get.to(() => XenditScreen(
              initialURl: model.invoiceUrl ?? '',
              transId: model.id ?? '',
              apiKey: xenditModel.value?.apiKey ?? '',
            )),
        unsuccessful: "Payment Unsuccessful!!");
  }

  Future<XenditModel> createXenditInvoice({required amount}) async {
    const url = 'https://api.xendit.co/v2/invoices';
    var headers = {
      'Content-Type': 'application/json',
      'Authorization': generateBasicAuthHeader(xenditModel.value?.apiKey ?? ''),
      // 'Cookie': '__cf_bm=yERkrx3xDITyFGiou0bbKY1bi7xEwovHNwxV1vCNbVc-1724155511-1.0.1.1-jekyYQmPCwY6vIJ524K0V6_CEw6O.dAwOmQnHtwmaXO_MfTrdnmZMka0KZvjukQgXu5B.K_6FJm47SGOPeWviQ',
    };

    final body = jsonEncode({
      'external_id': getUuid(),
      'amount': amount,
      'payer_email': 'customer@domain.com',
      'description': 'Test - VA Successful invoice payment',
      'currency': 'IDR', //IDR, PHP, THB, VND, MYR
    });

    try {
      final response = await TransactionGuard.gateway(() => http.post(Uri.parse(url), headers: headers, body: body));

      if (response.statusCode == 200 || response.statusCode == 201) {
        XenditModel model = XenditModel.fromJson(jsonDecode(response.body));
        return model;
      } else {
        return XenditModel();
      }
    } catch (e) {
      if (TransactionGuard.failureOf(e) != TransactionFailure.refused) rethrow;
      return XenditModel();
    }
  }

  /// A payment of MyCoolPay, MyPVIT or Sebpay is under way (one at a time).
  bool _hostedPaying = false;

  /// MyCoolPay, MyPVIT, Sebpay: opened and confirmed by the server
  /// (HostedGatewayCheckout), which has already told the provider about any
  /// outcome but paid; the plan is given only when the server says paid.
  Future<void> hostedGatewayPayment({required String amount}) async {
    if (_hostedPaying) return;
    final String method = selectedPaymentMethod.value;
    // The plan's price is a live amount: the provider's region currency.
    final HostedGatewayCharge? charge = HostedGatewayCharge.start(method, amount, RegionService.liveCurrency?.code);
    if (charge == null) return;
    _hostedPaying = true;
    try {
      final HostedCheckoutOutcome outcome = await HostedGatewayCheckout.pay(
        method: method,
        charge: charge,
        regionId: RegionService.providerRegionId,
        purpose: 'provider_subscription',
        reason: selectedSubscriptionPlan.value.name,
        name: userModel.value.fullName(),
        phone: userModel.value.phoneNumber,
        email: userModel.value.email,
      );
      if (outcome.paid) {
        ShowToastDialog.showToast("Payment Successful!!".tr);
        await setOrder();
      }
    } finally {
      _hostedPaying = false;
    }
  }
}

enum PaymentGateway { payFast, mercadoPago, paypal, stripe, flutterWave, payStack, paytm, razorpay, cod, wallet, midTrans, orangeMoney, xendit, myCoolPay, myPvit, sebpayCm, sebpayGn, pispi }
