import 'dart:async';
import 'dart:developer' show log;
import 'package:customer/utils/maintenance_mode.dart';
import 'package:customer/utils/wallet_checkout.dart';
import 'package:customer/payment/create_razor_pay_order_model.dart';
import 'package:customer/payment/rozorpay_conroller.dart';
import 'package:customer/utils/gateway_charge.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/models/payment_model/hosted_gateway_settings.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateway_checkout.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateways.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as maths;
import 'dart:math' hide log;
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/gift_cards_model.dart';
import 'package:customer/themes/app_them_data.dart';
import 'package:flutter_paypal/flutter_paypal.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import '../models/gift_cards_order_model.dart';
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
import '../models/user_model.dart';
import '../models/wallet_transaction_model.dart';
import '../payment/mercado_pago_screen.dart';
import '../payment/pay_fast_screen.dart';
import '../payment/get_paytm_txt_token.dart';
import '../payment/midtrans_screen.dart';
import '../payment/orange_pay_screen.dart';
import '../payment/paystack/pay_stack_screen.dart';
import '../payment/paystack/pay_stack_url_model.dart';
import '../payment/paystack/paystack_url_genrater.dart';
import '../payment/stripe_failed_model.dart';
import '../payment/xendit_model.dart';
import '../payment/xendit_screen.dart';
import '../screen_ui/multi_vendor_service/gift_card/history_gift_card.dart';
import '../screen_ui/multi_vendor_service/wallet_screen/wallet_screen.dart';
import '../service/fire_store_utils.dart';
import 'package:customer/utils/preferences.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../themes/show_toast_dialog.dart';
import '../utils/gateway_request.dart';
import '../utils/transaction_guard.dart';
import '../utils/external_wallet.dart';

/// A gift card purchase, ready to be saved.
class GiftCardPurchase {
  const GiftCardPurchase({required this.scope, required this.price, required this.card, required this.write});

  final String scope;
  final double price;
  final GiftCardsOrderModel card;
  final WalletOrderWrite write;
}

class GiftCardController extends GetxController {
  RxBool isLoading = true.obs;
  RxString selectedPaymentMethod = ''.obs;
  var pageController = PageController();

  @override
  void onInit() {
    // TODO: implement onInit
    getGiftCard();
    super.onInit();
  }

  List<GiftCardsModel> giftCardList = [];
  Rx<GiftCardsModel> selectedGiftCard = GiftCardsModel().obs;

  List amountList = ["1000", "2000", "5000"];
  RxString selectedAmount = "1000".obs;
  var selectedPageIndex = 0.obs;

  Rx<TextEditingController> amountController = TextEditingController().obs;
  Rx<TextEditingController> messageController = TextEditingController().obs;
  Rx<UserModel> userModel = UserModel().obs;

  Future<void> getGiftCard() async {
    // The region the card prices, the purchase and the redeem all use.
    await RegionService.ensureLoaded();
    await FireStoreUtils.getGiftCard(regionId: RegionService.customerRegionId).then((value) {
      giftCardList = value;
      if (giftCardList.isNotEmpty) {
        selectedGiftCard.value = giftCardList.first;
        messageController.value.text = selectedGiftCard.value.message.toString();
      }
    });

    isLoading.value = false;
    await FireStoreUtils.getUserProfile(FireStoreUtils.getCurrentUid()).then((value) {
      if (value != null) {
        userModel.value = value;
      }
    });
    await getPaymentSettings();
  }

  /// A payment is running: the Pay button waits.
  RxBool isPaying = false.obs;

  /// The gift card being bought, the same on every attempt (spec F27).
  String get _scope => 'giftcard:${selectedGiftCard.value.id}:${amountController.value.text}';

  /// The card a gateway is being paid for, built before the gateway is opened:
  /// nothing may fail any more once it took the money.
  GiftCardPurchase? _prepared;

  /// One tap on Pay Now: another one does nothing until [pay] is finished.
  Future<void> oneTap(Future<void> Function() pay) async {
    if (isPaying.value) return;
    isPaying.value = true;
    _prepared = null;
    try {
      await pay();
      await _placing;
    } finally {
      isPaying.value = false;
    }
  }

  Future<void>? _placing;

  /// Before a gateway is opened: online, and no purchase of this card still to
  /// be confirmed. False when the customer was told why not.
  Future<bool> prepareOrder() async {
    if (!await GatewayRequest.ready(_scope)) return false;
    return (_prepared = _tryBuild()) != null;
  }

  /// The card as chosen, or null after telling the customer that it cannot be
  /// bought (a validity the admin left empty, for example).
  GiftCardPurchase? _tryBuild() {
    try {
      return buildPurchase(FireStoreUtils.getCurrentUid());
    } catch (e) {
      log('gift card not built: $e');
      TransactionGuard.show(e);
      return null;
    }
  }

  Future<void> placeOrder() {
    isPaying.value = true;
    return _placing ??= _placeOrder().whenComplete(() {
      _placing = null;
      isPaying.value = false;
    });
  }

  Future<void> _placeOrder() async {
    if (_prepared == null && !await GatewayRequest.ready(_scope, paidOnly: true)) return;
    if (selectedPaymentMethod.value == PaymentGateway.wallet.name) {
      if (double.parse(userModel.value.walletAmount.toString()) >= double.parse(amountController.value.text)) {
        await setOrder();
      } else {
        ShowToastDialog.showToast("You don't have sufficient wallet balance to purchase gift card".tr);
      }
    } else {
      await setOrder();
    }
  }

  @visibleForTesting
  GiftCardPurchase buildPurchase(String userId) {
    final String scope = _scope;
    GiftCardsOrderModel giftCardsOrderModel = GiftCardsOrderModel();
    final double price = double.parse(amountController.value.text);
    final int validity = int.parse(selectedGiftCard.value.expiryDay ?? "2");
    giftCardsOrderModel.id = AttemptIds.of(scope, const Uuid().v4);
    giftCardsOrderModel.giftId = selectedGiftCard.value.id.toString();
    giftCardsOrderModel.giftTitle = selectedGiftCard.value.title.toString();
    giftCardsOrderModel.price = amountController.value.text;
    giftCardsOrderModel.redeem = false;
    giftCardsOrderModel.message = messageController.value.text;
    giftCardsOrderModel.giftPin = generateGiftPin();
    giftCardsOrderModel.giftCode = generateGiftCode();
    giftCardsOrderModel.paymentType = selectedPaymentMethod.value;
    giftCardsOrderModel.createdDate = Timestamp.now();
    giftCardsOrderModel.expireDate = Timestamp.fromDate(DateTime.now().add(Duration(days: validity)));
    giftCardsOrderModel.userid = userId;
    // Spec F45: bought in the customer's region, in its currency; redeemed
    // there only.
    final String? regionId = RegionService.customerRegionId;
    giftCardsOrderModel.regionId = regionId;
    giftCardsOrderModel.currency = RegionService.currencyForRegion(regionId)?.code;
    return GiftCardPurchase(scope: scope, price: price, card: giftCardsOrderModel, write: FireStoreUtils.giftCardOrderWrite(giftCardsOrderModel));
  }

  Future<void> setOrder() async {
    final GiftCardPurchase? purchase = _prepared ?? _tryBuild();
    _prepared = null;
    if (purchase == null) return;
    final String scope = purchase.scope;
    final GiftCardsOrderModel giftCardsOrderModel = purchase.card;
    final WalletOrderWrite write = purchase.write;
    ShowToastDialog.showLoader("Please wait...".tr);
    final int mark = TransactionGuard.mark();
    if (giftCardsOrderModel.paymentType == PaymentGateway.wallet.name) {
      WalletTransactionModel transactionModel = WalletTransactionModel(
        id: AttemptIds.of('$scope#wallet', Constant.getUuid),
        amount: purchase.price,
        date: Timestamp.now(),
        paymentMethod: PaymentGateway.wallet.name,
        transactionUser: "user",
        userId: FireStoreUtils.getCurrentUid(),
        isTopup: false,
        orderId: giftCardsOrderModel.id,
        note: "Gift card purchase amount debited".tr,
        paymentStatus: "success",
      );
      // The debit, its wallet row and the gift card in ONE transaction
      // (WalletCheckout): never money taken without the card.
      final WalletPayOutcome outcome = await WalletCheckout.pay(
        commit: () => FireStoreUtils.payFromWallet(
          amount: purchase.price,
          userId: FireStoreUtils.getCurrentUid(),
          walletTransaction: transactionModel,
          orderWrites: [write],
          scope: scope,
          label: 'Gift card',
        ),
      );
      if (outcome != WalletPayOutcome.paid) {
        ShowToastDialog.closeLoader();
        WalletCheckout.showFailure(outcome);
        return;
      }
    } else {
      try {
        await TransactionGuard.record(
          scope: scope,
          id: giftCardsOrderModel.id.toString(),
          label: 'Gift card',
          guard: write.ref.path,
          writes: [GuardWrite.set(write.ref.path, write.data)],
        );
      } catch (e) {
        ShowToastDialog.closeLoader();
        if (TransactionGuard.failureOf(e) == TransactionFailure.busy) return;
        // Paid, and kept on the device until it is saved: the checkout closes,
        // so that it is not paid again.
        AttemptIds.done(scope);
        if (!TransactionGuard.leftSince(mark)) Get.off(const HistoryGiftCard());
        TransactionGuard.show(const UnconfirmedException(paid: true));
        return;
      }
    }
    ShowToastDialog.closeLoader();
    if (!TransactionGuard.leftSince(mark)) Get.off(const HistoryGiftCard());
    ShowToastDialog.showToast("Gift card Purchases successfully".tr);
  }

  String generateGiftCode() {
    var rng = Random();
    String generatedNumber = '';
    for (int i = 0; i < 16; i++) {
      generatedNumber += (rng.nextInt(9) + 1).toString();
    }
    return generatedNumber;
  }

  String generateGiftPin() {
    var rng = Random();
    String generatedNumber = '';
    for (int i = 0; i < 6; i++) {
      generatedNumber += (rng.nextInt(9) + 1).toString();
    }
    return generatedNumber;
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

  Future<void> getPaymentSettings() async {
    // Not tied to a store: the customer's current region (spec 18.7).
    await RegionService.ensureLoaded();
    await FireStoreUtils.getPaymentSettingsData().then((value) {
      payFastModel.value = PayFastModel.fromJson(RegionService.gatewaySettings(Preferences.payFastSettings, RegionService.customerRegionId));
      mercadoPagoModel.value = MercadoPagoModel.fromJson(RegionService.gatewaySettings(Preferences.mercadoPago, RegionService.customerRegionId));
      payPalModel.value = PayPalModel.fromJson(RegionService.gatewaySettings(Preferences.paypalSettings, RegionService.customerRegionId));
      stripeModel.value = StripeModel.fromJson(RegionService.gatewaySettings(Preferences.stripeSettings, RegionService.customerRegionId));
      flutterWaveModel.value = FlutterWaveModel.fromJson(RegionService.gatewaySettings(Preferences.flutterWave, RegionService.customerRegionId));
      payStackModel.value = PayStackModel.fromJson(RegionService.gatewaySettings(Preferences.payStack, RegionService.customerRegionId));
      paytmModel.value = PaytmModel.fromJson(RegionService.gatewaySettings(Preferences.paytmSettings, RegionService.customerRegionId));
      razorPayModel.value = RazorPayModel.fromJson(RegionService.gatewaySettings(Preferences.razorpaySettings, RegionService.customerRegionId));
      cashOnDeliverySettingModel.value = CodSettingModel.fromJson(RegionService.gatewaySettings(Preferences.codSettings, RegionService.customerRegionId));
      midTransModel.value = MidTrans.fromJson(RegionService.gatewaySettings(Preferences.midTransSettings, RegionService.customerRegionId));
      orangeMoneyModel.value = OrangeMoney.fromJson(RegionService.gatewaySettings(Preferences.orangeMoneySettings, RegionService.customerRegionId));
      xenditModel.value = Xendit.fromJson(RegionService.gatewaySettings(Preferences.xenditSettings, RegionService.customerRegionId));
      walletSettingModel.value = WalletSettingModel.fromJson(RegionService.gatewaySettings(Preferences.walletSettings, RegionService.customerRegionId));
      // MyCoolPay, MyPVIT, Sebpay: offered only in their own country (RegionService.gatewaySettings).
      hostedSettings.assignAll({for (final g in HostedGateways.all) g.method: HostedGatewaySettings.fromJson(RegionService.gatewaySettings(g.prefsKey, RegionService.customerRegionId))});
      if (walletSettingModel.value.isEnabled == true) {
        selectedPaymentMethod.value = PaymentGateway.wallet.name;
      } else if (stripeModel.value.isEnabled == true && GatewayCharge.canChargeIn(PaymentGateway.stripe.name, RegionService.customerRegionId)) {
        selectedPaymentMethod.value = PaymentGateway.stripe.name;
      } else if (payPalModel.value.isEnabled == true && GatewayCharge.canChargeIn(PaymentGateway.paypal.name, RegionService.customerRegionId)) {
        selectedPaymentMethod.value = PaymentGateway.paypal.name;
      } else if (payStackModel.value.isEnable == true && GatewayCharge.canChargeIn(PaymentGateway.payStack.name, RegionService.customerRegionId)) {
        selectedPaymentMethod.value = PaymentGateway.payStack.name;
      } else if (mercadoPagoModel.value.isEnabled == true && GatewayCharge.canChargeIn(PaymentGateway.mercadoPago.name, RegionService.customerRegionId)) {
        selectedPaymentMethod.value = PaymentGateway.mercadoPago.name;
      } else if (flutterWaveModel.value.isEnable == true && GatewayCharge.canChargeIn(PaymentGateway.flutterWave.name, RegionService.customerRegionId)) {
        selectedPaymentMethod.value = PaymentGateway.flutterWave.name;
      } else if (payFastModel.value.isEnable == true && GatewayCharge.canChargeIn(PaymentGateway.payFast.name, RegionService.customerRegionId)) {
        selectedPaymentMethod.value = PaymentGateway.payFast.name;
      } else if (razorPayModel.value.isEnabled == true && GatewayCharge.canChargeIn(PaymentGateway.razorpay.name, RegionService.customerRegionId)) {
        selectedPaymentMethod.value = PaymentGateway.razorpay.name;
      } else if (midTransModel.value.enable == true && GatewayCharge.canChargeIn(PaymentGateway.midTrans.name, RegionService.customerRegionId)) {
        selectedPaymentMethod.value = PaymentGateway.midTrans.name;
      } else if (orangeMoneyModel.value.enable == true && GatewayCharge.canChargeIn(PaymentGateway.orangeMoney.name, RegionService.customerRegionId)) {
        selectedPaymentMethod.value = PaymentGateway.orangeMoney.name;
      } else if (xenditModel.value.enable == true && GatewayCharge.canChargeIn(PaymentGateway.xendit.name, RegionService.customerRegionId)) {
        selectedPaymentMethod.value = PaymentGateway.xendit.name;
      } else {
        // MyCoolPay, MyPVIT, Sebpay (HostedGateways), last.
        final HostedGateway? hosted = HostedGateways.all.where((g) => hostedSettings[g.method]?.enable == true && GatewayCharge.canChargeIn(g.method, RegionService.customerRegionId)).firstOrNull;
        if (hosted != null) selectedPaymentMethod.value = hosted.method;
      }
      Stripe.publishableKey = stripeModel.value.clientpublishableKey.toString();
      Stripe.merchantIdentifier = 'GoRide';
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

  // final _flutterPaypalNativePlugin = FlutterPaypalNative.instance;

  // void initPayPal() async {
  //   //set debugMode for error logging
  //   FlutterPaypalNative.isDebugMode = paytmModel.value.isSandboxEnabled == true ? true : false;

  //   //initiate payPal plugin
  //   await _flutterPaypalNativePlugin.init(
  //     //your app id !!! No Underscore!!! see readme.md for help
  //     returnUrl: "com.parkme://paypalpay",
  //     //client id from developer dashboard
  //     clientID: payPalModel.value.paypalClient.toString(),
  //     //sandbox, staging, live etc
  //     payPalEnvironment: payPalModel.value.isLive == false ? FPayPalEnvironment.sandbox : FPayPalEnvironment.live,
  //     //what currency do you plan to use? default is US dollars
  //     currencyCode: FPayPalCurrencyCode.usd,
  //     //action paynow?
  //     action: FPayPalUserAction.payNow,
  //   );

  //   //call backs for payment
  //   _flutterPaypalNativePlugin.setPayPalOrderCallback(
  //     callback: FPayPalOrderCallback(
  //       onCancel: () {
  //         //user canceled the payment
  //         ShowToastDialog.showToast("Payment canceled");
  //       },
  //       onSuccess: (data) {
  //         //successfully paid
  //         //remove all items from queue
  //         // _flutterPaypalNativePlugin.removeAllPurchaseItems();
  //         ShowToastDialog.showToast("Payment Successful!!");
  //         placeOrder();
  //       },
  //       onError: (data) {
  //         //an error occured
  //         ShowToastDialog.showToast("error: ${data.reason}");
  //       },
  //       onShippingChange: (data) {
  //         //the user updated the shipping address
  //         ShowToastDialog.showToast("shipping change: ${data.shippingChangeAddress?.adminArea1 ?? ""}");
  //       },
  //     ),
  //   );
  // }

  // paypalPaymentSheet(String amount) {
  //   //add 1 item to cart. Max is 4!
  //   if (_flutterPaypalNativePlugin.canAddMorePurchaseUnit) {
  //     _flutterPaypalNativePlugin.addPurchaseUnit(
  //       FPayPalPurchaseUnit(
  //         // random prices
  //         amount: double.parse(amount),

  //         ///please use your own algorithm for referenceId. Maybe ProductID?
  //         referenceId: FPayPalStrHelper.getRandomString(16),
  //       ),
  //     );
  //   }
  //   // initPayPal();
  //   _flutterPaypalNativePlugin.makeOrder(
  //     action: FPayPalUserAction.payNow,
  //   );
  // }

  /// The currency this checkout charges: the one its amounts are shown in,
  /// the customer's region's, as gift cards are priced (GatewayCharge).
  String? get chargeCurrency => RegionService.customerCurrency?.code;

  /// What [method] charges for [amount] here, or null after telling the
  /// customer why it cannot (the gateway is then not opened).
  GatewayCharge? gatewayCharge(String method, Object? amount) => GatewayCharge.start(method, amount, chargeCurrency);

  /// Razorpay: its order, in the charge's currency and smallest unit, then
  /// its checkout.
  Future<void> razorpayMakePayment({required String amount}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.razorpay.name, amount);
    if (charge == null) return;
    final CreateRazorPayOrderModel? order = await GatewayRequest.send(
      () => RazorPayController().createOrderRazorPay(amount: charge.amountNum.toDouble(), razorpayModel: razorPayModel.value, currency: charge.currency),
    );
    if (order == null) return;
    openCheckout(amount: amount, orderId: order.id);
  }

  // Strip
  Future<void> stripeMakePayment({required String amount}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.stripe.name, amount);
    if (charge == null) return;
    try {
      final Map<String, dynamic>? paymentIntentData = await GatewayRequest.send(() => createStripeIntent(charge: charge));
      if (paymentIntentData == null) return;
      if (paymentIntentData.containsKey("error")) {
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
        await displayStripePaymentSheet(amount: amount);
      }
    } catch (e, s) {
      debugPrint("stripe: $e \n$s");
      // Never the raw exception and stack trace (17 Dec 2026).
      TransactionGuard.show(e);
    }
  }

  Future<void> displayStripePaymentSheet({required String amount}) async {
    try {
      MaintenanceMode.holdBriefly();
      await Stripe.instance.presentPaymentSheet();
      ShowToastDialog.showToast("Payment successfully".tr);
      await placeOrder();
    } on StripeException catch (e) {
      var lo1 = jsonEncode(e);
      var lo2 = jsonDecode(lo1);
      StripePayFailedModel lom = StripePayFailedModel.fromJson(lo2);
      ShowToastDialog.showToast(lom.error.message);
    } catch (e) {
      debugPrint("stripe sheet: $e");
      TransactionGuard.show(e);
    }
  }

  Future<Map<String, dynamic>?> createStripeIntent({required GatewayCharge charge}) async {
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
    );

    return jsonDecode(response.body);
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
      "payer": {"email": userModel.value.email},
      "back_urls": {"failure": "${Constant.globalUrl}payment/failure", "pending": "${Constant.globalUrl}payment/pending", "success": "${Constant.globalUrl}payment/success"},
      "auto_return": "approved", // Automatically return after payment is approved
    });

    final response = await GatewayRequest.send(() => http.post(Uri.parse("https://api.mercadopago.com/checkout/preferences"), headers: headers, body: body));
    if (response == null) return null;

    if (response.statusCode == 200 || response.statusCode == 201) {
      final data = jsonDecode(response.body);
      ShowToastDialog.closeLoader();
      final value = await Get.to(MercadoPagoScreen(initialURl: data['init_point']));
      if (GatewayRequest.paid(value)) await placeOrder();
    } else {
      ShowToastDialog.closeLoader();
      print('Error creating preference: ${response.body}');
      return null;
    }
  }

  ///PayStack Payment Method
  Future<void> payStackPayment(String totalAmount) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.payStack.name, totalAmount);
    if (charge == null) return;
    ShowToastDialog.showLoader("Please wait".tr);
    final PayStackUrlModel? payStackModel0 = await GatewayRequest.send(
      () async => await PayStackURLGen.payStackURLGen(
        amount: charge.units.toString(),
        currency: charge.currency,
        secretKey: payStackModel.value.secretKey.toString(),
        userModel: userModel.value,
      ),
    );
    if (payStackModel0 == null) return;
    ShowToastDialog.closeLoader();
    final value = await Get.to(
      PayStackScreen(
        secretKey: payStackModel.value.secretKey.toString(),
        callBackUrl: payStackModel.value.callbackURL.toString(),
        initialURl: payStackModel0.data.authorizationUrl,
        amount: totalAmount,
        reference: payStackModel0.data.reference,
      ),
    );
    if (GatewayRequest.paid(value)) await placeOrder();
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
      "customer": {
        "email": userModel.value.email.toString(),
        "phonenumber": userModel.value.phoneNumber, // Add a real phone number
        "name": userModel.value.fullName(), // Add a real customer name
      },
      "customizations": {"title": "Payment for Services", "description": "Payment for XYZ services"},
    });

    final response = await GatewayRequest.send(() => http.post(url, headers: headers, body: body));
    if (response == null) return null;

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      ShowToastDialog.closeLoader();
      final value = await Get.to(MercadoPagoScreen(initialURl: data['data']['link']));
      if (GatewayRequest.paid(value)) await placeOrder();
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
  Future<void> payFastPayment({required BuildContext context, required String amount}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.payFast.name, amount);
    if (charge == null) return;
    ShowToastDialog.showLoader("Please wait".tr);
    final String? html = await GatewayRequest.send(() => PayStackURLGen.getPayHTML(payFastSettingData: payFastModel.value, amount: charge.amount, userModel: userModel.value));
    if (html == null) return;
    ShowToastDialog.closeLoader();
    final isDone = await Get.to(PayFastScreen(htmlData: html, payFastSettingData: payFastModel.value));
    Get.back();
    if (GatewayRequest.paid(isDone, paid: "Payment successfully", notPaid: "Payment Failed")) await placeOrder();
  }

  //PayPal
  Future<void> paypalPaymentSheet(String amount, context) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.paypal.name, amount);
    if (charge == null) return;
    MaintenanceMode.holdBriefly();
    await Navigator.of(context).push(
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
                unawaited(GatewayRequest.afterPage(placeOrder));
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
    //       ShowToastDialog.showToast("Payment Successful!!");
    //       placeOrder();
    //     }
    //   }).catchError((onError) {
    //     if (onError is PlatformException) {
    //       Get.back();
    //
    //       ShowToastDialog.showToast(onError.message.toString());
    //     } else {
    //       print("======>>2");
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

  //Midtrans payment
  Future<void> midtransMakePayment({required String amount, required BuildContext context}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.midTrans.name, amount);
    if (charge == null) return;
    ShowToastDialog.showLoader("Please wait".tr);
    final String? url = await GatewayRequest.send(() => createPaymentLink(amount: charge.units));
    if (url == null) return;
    ShowToastDialog.closeLoader();
    if (url != '') {
      final value = await Get.to(() => MidtransScreen(initialURl: url));
      if (GatewayRequest.paid(value, notPaid: "Payment Unsuccessful!!")) await placeOrder();
    }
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

  //Orangepay payment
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
    final Object? paymentURL = await GatewayRequest.send<Object>(() async => await fetchToken(context: context, orderId: id, amount: charge.amount, currency: charge.currency));
    if (paymentURL == null) return;
    ShowToastDialog.closeLoader();
    if (paymentURL.toString() != '') {
      final value = await Get.to(
        () => OrangeMoneyScreen(initialURl: paymentURL.toString(), accessToken: accessToken, amount: charge.amount, orangePay: orangeMoneyModel.value, orderId: orderId, payToken: payToken),
      );
      if (GatewayRequest.paid(value, notPaid: null)) await placeOrder();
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
  Future<void> xenditPayment(context, amount) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.xendit.name, amount);
    if (charge == null) return;
    ShowToastDialog.showLoader("Please wait".tr);
    final XenditModel? model = await GatewayRequest.send(() => createXenditInvoice(amount: charge.amountNum, currency: charge.currency));
    if (model == null) return;
    ShowToastDialog.closeLoader();
    if (model.id != null) {
      final value = await Get.to(() => XenditScreen(initialURl: model.invoiceUrl ?? '', transId: model.id ?? '', apiKey: xenditModel.value.apiKey!.toString()));
      if (GatewayRequest.paid(value, notPaid: "Payment Unsuccessful!!")) await placeOrder();
    }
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

    final response = await http.post(Uri.parse(url), headers: headers, body: body);

    if (response.statusCode == 200 || response.statusCode == 201) {
      XenditModel model = XenditModel.fromJson(jsonDecode(response.body));
      return model;
    } else {
      return XenditModel();
    }
  }

  /// MyCoolPay, MyPVIT, Sebpay (HostedGateways): the server opens the
  /// payment and confirms it; the gift card is bought only once it is paid.
  /// Every other outcome was already explained to the customer.
  Future<void> hostedGatewayPayment({required String amount}) async {
    final String method = selectedPaymentMethod.value;
    final GatewayCharge? charge = gatewayCharge(method, amount);
    if (charge == null) return;
    final HostedCheckoutOutcome outcome = await HostedGatewayCheckout.pay(
      method: method,
      charge: charge,
      regionId: RegionService.customerRegionId,
      purpose: 'gift_card',
      name: userModel.value.fullName(),
      phone: userModel.value.phoneNumber,
      email: userModel.value.email,
    );
    if (outcome.paid) await placeOrder();
  }
}
