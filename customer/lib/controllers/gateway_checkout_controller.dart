import 'package:customer/utils/maintenance_mode.dart';
import 'package:customer/utils/customer_plan_service.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'dart:math' as maths;

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/payment_model/flutter_wave_model.dart';
import 'package:customer/models/payment_model/mercado_pago_model.dart';
import 'package:customer/models/payment_model/mid_trans.dart';
import 'package:customer/models/payment_model/orange_money.dart';
import 'package:customer/models/payment_model/pay_fast_model.dart';
import 'package:customer/models/payment_model/pay_stack_model.dart';
import 'package:customer/models/payment_model/paypal_model.dart';
import 'package:customer/models/payment_model/razorpay_model.dart';
import 'package:customer/models/payment_model/stripe_model.dart';
import 'package:customer/models/payment_model/wallet_setting_model.dart';
import 'package:customer/models/payment_model/xendit.dart';
import 'package:customer/models/payment_model/hosted_gateway_settings.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateway_checkout.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateways.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/payment/create_razor_pay_order_model.dart';
import 'package:customer/payment/mercado_pago_screen.dart';
import 'package:customer/payment/midtrans_screen.dart';
import 'package:customer/payment/orange_pay_screen.dart';
import 'package:customer/payment/pay_fast_screen.dart';
import 'package:customer/payment/paystack/pay_stack_screen.dart';
import 'package:customer/payment/paystack/pay_stack_url_model.dart';
import 'package:customer/payment/paystack/paystack_url_genrater.dart';
import 'package:customer/payment/rozorpay_conroller.dart';
import 'package:customer/payment/stripe_failed_model.dart';
import 'package:customer/payment/xendit_model.dart';
import 'package:customer/payment/xendit_screen.dart';
import 'package:customer/screen_ui/multi_vendor_service/wallet_screen/wallet_screen.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/app_them_data.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/gateway_charge.dart';
import 'package:customer/utils/gateway_purchase.dart';
import 'package:customer/utils/gateway_request.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:customer/utils/wallet_checkout.dart';
import 'package:customer/utils/saved_payment_methods.dart';
import 'package:flutter/material.dart';
import 'package:flutter_paypal/flutter_paypal.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:uuid/uuid.dart';
import 'package:customer/utils/external_wallet.dart';

/// A one-off payment (a subscription purchase) through the app's EXISTING
/// gateway integrations - the same calls the gift-card / wallet top-up flows
/// make - with no order attached. On success [purchase] is recorded (with the
/// debit itself, when paid from the wallet); the checkout screen then closes
/// with `true`.
///
/// Gateways are filtered by [regionId] (spec 18.7). Cash on delivery is not
/// offered (nothing is delivered against it).
class GatewayCheckoutController extends GetxController {
  final String amount;
  final String? regionId;

  /// The ISO code of the currency [amount] is shown in (the store's or the
  /// customer plan's); null = the currency of [regionId].
  final String? currency;
  final String description;
  final GatewayPurchase purchase;

  /// Optional last check run IMMEDIATELY BEFORE the money moves: it returns
  /// null to let the charge go ahead, or the message to refuse with. The
  /// customer plan purchase uses it to re-read `users/{uid}` and refuse a
  /// plan the customer already holds in date (WEB spec §5) - the disabled
  /// button on the plan card is a courtesy, this is the guard. It runs on
  /// every charge attempt, and never on a retry of the record step (that
  /// payment already happened).
  final Future<String?> Function()? preCharge;

  GatewayCheckoutController({required this.amount, required this.regionId, required this.description, required this.purchase, this.preCharge, this.currency});

  /// The currency the gateways charge: the one [amount] is shown in (GatewayCharge).
  String? get chargeCurrency => currency ?? RegionService.currencyForRecord(regionId)?.code;

  RxBool isLoading = true.obs;
  RxString selectedPaymentMethod = ''.obs;
  Rx<UserModel> userModel = UserModel().obs;

  /// A pay() call is running: the Pay button is disabled (no double charge).
  RxBool isPaying = false.obs;

  /// The gateway confirmed the payment. From then on a retry only re-runs the
  /// record step ([_record]) - it never charges again.
  RxBool isPaid = false.obs;
  String _paidMethod = '';

  /// What records the purchase, worked out before the gateway was opened.
  List<GuardWrite> _writes = const [];
  bool _recorded = false;
  bool _recording = false;

  Rx<WalletSettingModel> walletSettingModel = WalletSettingModel().obs;
  Rx<PayFastModel> payFastModel = PayFastModel().obs;
  Rx<MercadoPagoModel> mercadoPagoModel = MercadoPagoModel().obs;
  Rx<PayPalModel> payPalModel = PayPalModel().obs;
  Rx<StripeModel> stripeModel = StripeModel().obs;
  Rx<FlutterWaveModel> flutterWaveModel = FlutterWaveModel().obs;
  Rx<PayStackModel> payStackModel = PayStackModel().obs;
  Rx<RazorPayModel> razorPayModel = RazorPayModel().obs;
  Rx<MidTrans> midTransModel = MidTrans().obs;
  Rx<OrangeMoney> orangeMoneyModel = OrangeMoney().obs;
  Rx<Xendit> xenditModel = Xendit().obs;

  /// The hosted gateways' public settings (HostedGateways), by method name.
  final RxMap<String, HostedGatewaySettings> hostedSettings = <String, HostedGatewaySettings>{}.obs;

  final Razorpay razorPay = Razorpay();

  /// Wallet balance is account-level: shown in the customer's currency.
  CurrencyModel? get walletCurrency => RegionService.customerCurrency;

  /// The wallet holds the customer's region currency: it can't pay an amount
  /// priced in another region's currency (e.g. a store in another region).
  bool get walletUsable {
    final customerRegion = RegionService.customerRegionId;
    return regionId == null || customerRegion == null || regionId == customerRegion;
  }

  /// Phone for gateways that take one: the default saved Mobile Money / Wave
  /// number usable in this region, else the account phone.
  String? get payerPhone => SavedPaymentMethods.checkoutPhone(regionId: regionId, fallback: userModel.value.phoneNumber);

  @override
  void onInit() {
    _load();
    super.onInit();
  }

  @override
  void onClose() {
    razorPay.clear();
    super.onClose();
  }

  Future<void> _load() async {
    try {
      final user = await FireStoreUtils.getUserProfile(FireStoreUtils.getCurrentUid());
      if (user != null) userModel.value = user;
      await RegionService.ensureLoaded();
      await FireStoreUtils.getPaymentSettingsData();
      Map<String, dynamic> s(String key) => RegionService.gatewaySettings(key, regionId);
      payFastModel.value = PayFastModel.fromJson(s(Preferences.payFastSettings));
      mercadoPagoModel.value = MercadoPagoModel.fromJson(s(Preferences.mercadoPago));
      payPalModel.value = PayPalModel.fromJson(s(Preferences.paypalSettings));
      stripeModel.value = StripeModel.fromJson(s(Preferences.stripeSettings));
      flutterWaveModel.value = FlutterWaveModel.fromJson(s(Preferences.flutterWave));
      payStackModel.value = PayStackModel.fromJson(s(Preferences.payStack));
      razorPayModel.value = RazorPayModel.fromJson(s(Preferences.razorpaySettings));
      midTransModel.value = MidTrans.fromJson(s(Preferences.midTransSettings));
      orangeMoneyModel.value = OrangeMoney.fromJson(s(Preferences.orangeMoneySettings));
      xenditModel.value = Xendit.fromJson(s(Preferences.xenditSettings));
      walletSettingModel.value = WalletSettingModel.fromJson(s(Preferences.walletSettings));
      // Offered only in their own country (RegionService.gatewaySettings).
      hostedSettings.assignAll({for (final g in HostedGateways.all) g.method: HostedGatewaySettings.fromJson(s(g.prefsKey))});

      // A gateway that cannot charge [chargeCurrency] is listed greyed out
      // (GatewayAvailability), never chosen by default.
      final PaymentGateway? first = availableMethods.firstWhereOrNull((m) => GatewayCharge.canCharge(m.name, chargeCurrency) || GatewayCharge.codeOf(chargeCurrency) == null);
      if (first != null) selectedPaymentMethod.value = first.name;

      if (stripeModel.value.isEnabled == true) {
        Stripe.publishableKey = stripeModel.value.clientpublishableKey.toString();
        Stripe.merchantIdentifier = 'GoRide';
        // An invalid publishable key in the admin settings must not throw an
      // unhandled error when the checkout opens: Stripe stays unusable, the
      // other payment methods work.
      Stripe.instance.applySettings().catchError((Object e) => log('Stripe settings not applied: $e'));
      }
      _setRef();
      razorPay.on(Razorpay.EVENT_PAYMENT_SUCCESS, (PaymentSuccessResponse r) => _success());
      razorPay.on(Razorpay.EVENT_EXTERNAL_WALLET, (ExternalWalletResponse r) => ShowToastDialog.showToast(ExternalWallet.processingMessage(r.walletName)));
      razorPay.on(Razorpay.EVENT_PAYMENT_ERROR, (PaymentFailureResponse r) => ShowToastDialog.showToast("Payment Failed!!".tr));
    } catch (e, s) {
      log("GatewayCheckoutController load: $e", stackTrace: s);
    }
    isLoading.value = false;
  }

  /// Enabled gateways for this region, in the app's usual order.
  List<PaymentGateway> get availableMethods => [
    if (walletSettingModel.value.isEnabled == true && walletUsable) PaymentGateway.wallet,
    if (stripeModel.value.isEnabled == true) PaymentGateway.stripe,
    if (payPalModel.value.isEnabled == true) PaymentGateway.paypal,
    if (payStackModel.value.isEnable == true) PaymentGateway.payStack,
    if (mercadoPagoModel.value.isEnabled == true) PaymentGateway.mercadoPago,
    if (flutterWaveModel.value.isEnable == true) PaymentGateway.flutterWave,
    if (payFastModel.value.isEnable == true) PaymentGateway.payFast,
    if (razorPayModel.value.isEnabled == true) PaymentGateway.razorpay,
    if (midTransModel.value.enable == true) PaymentGateway.midTrans,
    if (orangeMoneyModel.value.enable == true) PaymentGateway.orangeMoney,
    if (xenditModel.value.enable == true) PaymentGateway.xendit,
    for (final g in HostedGateways.all)
      if (hostedSettings[g.method]?.enable == true) PaymentGateway.values.byName(g.method),
  ];

  static String imageOf(PaymentGateway g) {
    switch (g) {
      case PaymentGateway.wallet:
        return "assets/images/ic_wallet.png";
      case PaymentGateway.stripe:
        return "assets/images/stripe.png";
      case PaymentGateway.paypal:
        return "assets/images/paypal.png";
      case PaymentGateway.payStack:
        return "assets/images/paystack.png";
      case PaymentGateway.mercadoPago:
        return "assets/images/mercado-pago.png";
      case PaymentGateway.flutterWave:
        return "assets/images/flutterwave_logo.png";
      case PaymentGateway.payFast:
        return "assets/images/payfast.png";
      case PaymentGateway.razorpay:
        return "assets/images/razorpay.png";
      case PaymentGateway.midTrans:
        return "assets/images/midtrans.png";
      case PaymentGateway.orangeMoney:
        return "assets/images/orange_money.png";
      case PaymentGateway.xendit:
        return "assets/images/xendit.png";
      case PaymentGateway.cod:
        return "assets/images/cod.png";
      case PaymentGateway.myCoolPay:
      case PaymentGateway.myPvit:
      case PaymentGateway.sebpayCm:
      case PaymentGateway.sebpayGn:
      case PaymentGateway.pispi:
        return HostedGateways.of(g.name)!.logo;
    }
  }

  // ---------------------------------------------------------------- Pay

  /// A read before the payment, on a connection that answers nothing.
  static const Duration _readLimit = Duration(seconds: 15);

  Future<void> pay(BuildContext context) async {
    if (isPaying.value || _recorded) return;
    // Already paid, only the record step failed: retry that, never charge again.
    if (isPaid.value) {
      isPaying.value = true;
      try {
        await _record();
      } finally {
        isPaying.value = false;
      }
      return;
    }
    final method = selectedPaymentMethod.value;
    if (method.isEmpty) {
      ShowToastDialog.showToast("Please select payment method".tr);
      return;
    }
    isPaying.value = true;
    try {
      if (!await GatewayRequest.ready(purchase.scope, paidOnly: method == PaymentGateway.wallet.name, oneAtATime: true)) return;
      try {
        // Where the money moves: the caller's own last check, on fresh data.
        // Not for an earlier wallet payment without an answer: what it bought
        // is not a second purchase, and the guard looks for its result.
        final String? refusal = TransactionGuard.pendingOf(purchase.scope) != null ? null : await preCharge?.call().timeout(_readLimit);
        if (refusal != null) {
          ShowToastDialog.showToast(refusal);
          return;
        }
        _writes = await purchase.writes(method, (name) => AttemptIds.of('${purchase.scope}#$name', Constant.getUuid)).timeout(_readLimit);
      } catch (e) {
        log("GatewayCheckoutController purchase not prepared: $e");
        TransactionGuard.show(StateError('not prepared'));
        return;
      }
      if (!context.mounted) return;
      await _charge(context, method);
    } finally {
      isPaying.value = false;
    }
  }

  Future<void> _charge(BuildContext context, String method) async {
    if (method == PaymentGateway.wallet.name) {
      await _payWithWallet();
      return;
    }
    // The gateway charges [amount] in [chargeCurrency], in its own unit; it
    // is not opened when it cannot (the customer is told why).
    final GatewayCharge? charge = GatewayCharge.start(method, amount, chargeCurrency);
    if (charge == null) return;
    if (method == PaymentGateway.stripe.name) {
      await _stripe(charge);
    } else if (method == PaymentGateway.paypal.name) {
      await _paypal(context, charge);
    } else if (method == PaymentGateway.payStack.name) {
      await _payStack(charge);
    } else if (method == PaymentGateway.mercadoPago.name) {
      await _mercadoPago(charge);
    } else if (method == PaymentGateway.flutterWave.name) {
      await _flutterWave(charge);
    } else if (method == PaymentGateway.payFast.name) {
      await _payFast(charge);
    } else if (method == PaymentGateway.razorpay.name) {
      await _razorpay(charge);
    } else if (method == PaymentGateway.midTrans.name) {
      await _midtrans(charge);
    } else if (method == PaymentGateway.orangeMoney.name) {
      await _orangeMoney(context, charge);
    } else if (method == PaymentGateway.xendit.name) {
      await _xendit(charge);
    } else if (HostedGateways.isHosted(method)) {
      // MyCoolPay, MyPVIT, Sebpay: opened and confirmed by the server.
      final HostedCheckoutOutcome outcome = await HostedGatewayCheckout.pay(
        method: method,
        charge: charge,
        regionId: regionId,
        purpose: 'subscription',
        reason: description,
        name: userModel.value.fullName(),
        phone: payerPhone,
        email: userModel.value.email,
      );
      if (outcome.paid) await _success();
    }
  }

  /// Payment confirmed: remember it (so a retry never charges again), then
  /// record it.
  Future<void> _success() async {
    if (!isPaid.value) {
      isPaid.value = true;
      _paidMethod = selectedPaymentMethod.value;
    }
    await _record();
  }

  /// Records the paid purchase once, then closes the checkout with true. On
  /// failure the screen stays open and "Pay Now" retries only this step.
  Future<void> _record() async {
    if (_recorded || _recording) return;
    _recording = true;
    ShowToastDialog.showLoader("Please wait...".tr);
    final int mark = TransactionGuard.mark();
    try {
      await purchase.record(_writes, _paidMethod);
      _close(mark, true);
    } catch (e) {
      ShowToastDialog.closeLoader();
      log("GatewayCheckoutController record failed: $e");
      switch (TransactionGuard.failureOf(e)) {
        case TransactionFailure.busy:
          break;
        case TransactionFailure.refused:
          ShowToastDialog.showToast("${"Payment received but saving failed. Tap the button to try saving again, or contact support.".tr} $e");
        default:
          // Kept on the device until it is saved: nothing is left to do here.
          _close(mark, null);
          TransactionGuard.show(const UnconfirmedException(paid: true));
      }
    } finally {
      _recording = false;
    }
  }

  /// The purchase is over: nothing can be paid here any more.
  void _close(int mark, bool? result) {
    _recorded = true;
    ShowToastDialog.closeLoader();
    if (!TransactionGuard.leftSince(mark)) Get.back(result: result);
  }

  void _failed() => ShowToastDialog.showToast("Payment UnSuccessful!!".tr);

  Future<void> _payWithWallet() async {
    if (!walletUsable) {
      ShowToastDialog.showToast("Wallet can't be used for a purchase in another region".tr);
      return;
    }
    final double value = double.tryParse(amount) ?? 0;
    if (value <= 0) {
      _failed();
      return;
    }
    final tx = WalletTransactionModel(
      id: AttemptIds.of('${purchase.scope}#wallet', Constant.getUuid),
      amount: value,
      date: Timestamp.now(),
      // "Wallet", as the web panel writes it (APP-SPEC-WEB.md section 5).
      paymentMethod: CustomerPlanService.gatewayLabel(PaymentGateway.wallet.name),
      transactionUser: "user",
      userId: FireStoreUtils.getCurrentUid(),
      isTopup: false,
      orderId: purchase.id,
      note: description,
      paymentStatus: "success",
      regionId: regionId ?? RegionService.customerRegionId,
    );
    // One transaction: re-reads the balance, refuses to go below zero, and
    // writes the wallet row and the purchase only when the debit happens.
    ShowToastDialog.showLoader("Please wait...".tr);
    final int mark = TransactionGuard.mark();
    final WalletPayOutcome outcome = await WalletCheckout.pay(
      commit: () => FireStoreUtils.payFromWallet(
        amount: value,
        userId: FireStoreUtils.getCurrentUid(),
        walletTransaction: tx,
        orderWrites: GatewayPurchase.walletWrites(_writes),
        scope: purchase.scope,
        label: purchase.label,
      ),
    );
    if (outcome == WalletPayOutcome.paid) {
      _close(mark, true);
      return;
    }
    ShowToastDialog.closeLoader();
    if (outcome == WalletPayOutcome.insufficient) {
      ShowToastDialog.showToast("You don't have sufficient wallet balance".tr);
      await TransactionGuard.after(() async {
        final fresh = await FireStoreUtils.getUserProfile(FireStoreUtils.getCurrentUid());
        if (fresh != null) userModel.value = fresh;
      });
      return;
    }
    WalletCheckout.showFailure(outcome);
  }

  // Stripe
  Future<void> _stripe(GatewayCharge charge) async {
    try {
      final body = {
        'amount': charge.units.toString(),
        'currency': charge.currency,
        'payment_method_types[]': 'card',
        "description": description,
        "shipping[name]": userModel.value.fullName(),
        "shipping[address][line1]": "510 Townsend St",
        "shipping[address][postal_code]": "98140",
        "shipping[address][city]": "San Francisco",
        "shipping[address][state]": "CA",
        "shipping[address][country]": "US",
      };
      final response = await GatewayRequest.send(
        () => http.post(
          Uri.parse('https://api.stripe.com/v1/payment_intents'),
          body: body,
          headers: {'Authorization': 'Bearer ${stripeModel.value.stripeSecret}', 'Content-Type': 'application/x-www-form-urlencoded'},
        ),
      );
      if (response == null) return;
      final Map<String, dynamic> intent = jsonDecode(response.body);
      if (intent.containsKey("error")) {
        ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
        return;
      }
      await Stripe.instance.initPaymentSheet(
        paymentSheetParameters: SetupPaymentSheetParameters(
          paymentIntentClientSecret: intent['client_secret'],
          allowsDelayedPaymentMethods: false,
          googlePay: PaymentSheetGooglePay(merchantCountryCode: 'US', testEnv: true, currencyCode: charge.currency),
          // Not custom flow: presentPaymentSheet() itself confirms (charges).
          customFlow: false,
          style: ThemeMode.system,
          appearance: PaymentSheetAppearance(colors: PaymentSheetAppearanceColors(primary: AppThemeData.primary300)),
          merchantDisplayName: 'GoRide',
        ),
      );
      MaintenanceMode.holdBriefly();
      await Stripe.instance.presentPaymentSheet();
      await _success();
    } on StripeException catch (e) {
      final lom = StripePayFailedModel.fromJson(jsonDecode(jsonEncode(e)));
      ShowToastDialog.showToast(lom.error.message);
    } catch (e) {
      log("GatewayCheckoutController stripe: $e");
      TransactionGuard.show(e);
    }
  }

  // PayPal
  Future<void> _paypal(BuildContext context, GatewayCharge charge) async {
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
              note: description,
              onSuccess: (Map params) async => unawaited(GatewayRequest.afterPage(_success)),
              onError: (error) => GatewayRequest.payPalUnanswered(error) ? null : _failed(),
              onCancel: (params) => _failed(),
            ),
      ),
    );
  }

  // PayStack
  Future<void> _payStack(GatewayCharge charge) async {
    ShowToastDialog.showLoader("Please wait".tr);
    final PayStackUrlModel? url = await GatewayRequest.send(
      () async => await PayStackURLGen.payStackURLGen(
        amount: charge.units.toString(),
        currency: charge.currency,
        secretKey: payStackModel.value.secretKey.toString(),
        userModel: userModel.value,
      ),
    );
    if (url == null) return;
    ShowToastDialog.closeLoader();
    final result = await Get.to(
      PayStackScreen(
        secretKey: payStackModel.value.secretKey.toString(),
        callBackUrl: payStackModel.value.callbackURL.toString(),
        initialURl: url.data.authorizationUrl,
        amount: amount,
        reference: url.data.reference,
      ),
    );
    if (GatewayRequest.paid(result, paid: '')) await _success();
  }

  // Mercado Pago
  Future<void> _mercadoPago(GatewayCharge charge) async {
    ShowToastDialog.showLoader("Please wait".tr);
    final response = await GatewayRequest.send(
      () => http.post(
        Uri.parse("https://api.mercadopago.com/checkout/preferences"),
        headers: {'Authorization': 'Bearer ${mercadoPagoModel.value.accessToken}', 'Content-Type': 'application/json'},
        body: jsonEncode({
          "items": [
            {"title": description, "description": description, "quantity": 1, "currency_id": charge.currency, "unit_price": charge.amountNum},
          ],
          "payer": {"email": userModel.value.email},
          "back_urls": {"failure": "${Constant.globalUrl}payment/failure", "pending": "${Constant.globalUrl}payment/pending", "success": "${Constant.globalUrl}payment/success"},
          "auto_return": "approved",
        }),
      ),
    );
    if (response == null) return;
    ShowToastDialog.closeLoader();
    if (response.statusCode != 200 && response.statusCode != 201) {
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      return;
    }
    final data = jsonDecode(response.body);
    final result = await Get.to(MercadoPagoScreen(initialURl: data['init_point']));
    if (GatewayRequest.paid(result, paid: '')) await _success();
  }

  // Flutterwave (takes the payer's phone: prefilled from the saved method)
  String? _ref;

  void _setRef() {
    final int refNumber = maths.Random().nextInt(20000);
    final int year = DateTime.now().year;
    _ref = Platform.isIOS ? "IOSRef$year$refNumber" : "AndroidRef$year$refNumber";
  }

  Future<void> _flutterWave(GatewayCharge charge) async {
    ShowToastDialog.showLoader("Please wait".tr);
    final response = await GatewayRequest.send(
      () => http.post(
        Uri.parse('https://api.flutterwave.com/v3/payments'),
        headers: {'Authorization': 'Bearer ${flutterWaveModel.value.secretKey}', 'Content-Type': 'application/json'},
        body: jsonEncode({
          "tx_ref": _ref,
          "amount": charge.amount,
          "currency": charge.currency,
          "redirect_url": "${Constant.globalUrl}payment/success",
          "payment_options": "ussd, card, barter, payattitude",
          "customer": {"email": userModel.value.email.toString(), "phonenumber": payerPhone, "name": userModel.value.fullName()},
          "customizations": {"title": description, "description": description},
        }),
      ),
    );
    if (response == null) return;
    ShowToastDialog.closeLoader();
    if (response.statusCode != 200) {
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      return;
    }
    final data = jsonDecode(response.body);
    final result = await Get.to(MercadoPagoScreen(initialURl: data['data']['link']));
    if (GatewayRequest.paid(result, paid: '')) await _success();
  }

  // PayFast
  Future<void> _payFast(GatewayCharge charge) async {
    ShowToastDialog.showLoader("Please wait".tr);
    final String? html = await GatewayRequest.send(() => PayStackURLGen.getPayHTML(payFastSettingData: payFastModel.value, amount: charge.amount, userModel: userModel.value));
    if (html == null) return;
    ShowToastDialog.closeLoader();
    final result = await Get.to(PayFastScreen(htmlData: html, payFastSettingData: payFastModel.value));
    if (GatewayRequest.paid(result, paid: '')) await _success();
  }

  // Razorpay (contact prefilled from the saved method)
  Future<void> _razorpay(GatewayCharge charge) async {
    final CreateRazorPayOrderModel? order = await GatewayRequest.send(
      () => RazorPayController().createOrderRazorPay(amount: charge.amountNum.toDouble(), razorpayModel: razorPayModel.value, currency: charge.currency),
    );
    if (order == null) return;
    try {
      MaintenanceMode.holdBriefly();
      razorPay.open({
        'key': razorPayModel.value.razorpayKey,
        'amount': charge.units,
        'name': 'spideli',
        'order_id': order.id,
        "currency": charge.currency,
        'description': description,
        'retry': {'enabled': true, 'max_count': 1},
        'send_sms_hash': true,
        'prefill': {'contact': payerPhone, 'email': userModel.value.email},
        'external': {
          'wallets': ['paytm'],
        },
      });
    } catch (e) {
      debugPrint('Error: $e');
    }
  }

  // Midtrans
  Future<void> _midtrans(GatewayCharge charge) async {
    ShowToastDialog.showLoader("Please wait".tr);
    final ordersId = const Uuid().v1();
    final response = await GatewayRequest.send(
      () => http.post(
        Uri.parse(midTransModel.value.isSandbox == true ? 'https://api.sandbox.midtrans.com/v1/payment-links' : 'https://api.midtrans.com/v1/payment-links'),
        headers: {'Accept': 'application/json', 'Content-Type': 'application/json', 'Authorization': _basicAuth(midTransModel.value.serverKey ?? '')},
        body: jsonEncode({
          'transaction_details': {'order_id': ordersId, 'gross_amount': charge.units},
          'usage_limit': 2,
          "callbacks": {"finish": "https://www.google.com?merchant_order_id=$ordersId"},
        }),
      ),
    );
    if (response == null) return;
    ShowToastDialog.closeLoader();
    if (response.statusCode != 200 && response.statusCode != 201) {
      ShowToastDialog.showToast("something went wrong, please contact admin.".tr);
      return;
    }
    final url = jsonDecode(response.body)['payment_url'];
    final result = await Get.to(() => MidtransScreen(initialURl: url));
    if (GatewayRequest.paid(result, paid: '')) await _success();
  }

  String _basicAuth(String apiKey) => 'Basic ${base64Encode(utf8.encode('$apiKey:'))}';

  // Orange Money (web payment: the payer enters the number on Orange's page)
  Future<void> _orangeMoney(BuildContext context, GatewayCharge charge) async {
    ShowToastDialog.showLoader("Please wait".tr);
    String accessToken = '';
    String payToken = '';
    final String orderId = const Uuid().v4();
    String paymentUrl = '';
    try {
      final tokenResponse = await TransactionGuard.gateway(
        () => http.post(
          Uri.parse('https://api.orange.com/oauth/v3/token'),
          headers: {'Authorization': "Basic ${orangeMoneyModel.value.auth ?? ''}", 'Content-Type': 'application/x-www-form-urlencoded', 'Accept': 'application/json'},
          body: {'grant_type': 'client_credentials'},
        ),
      );
      if (tokenResponse.statusCode == 200) {
        accessToken = jsonDecode(tokenResponse.body)['access_token'];
        final response = await http.post(
          Uri.parse(orangeMoneyModel.value.isSandbox == true ? 'https://api.orange.com/orange-money-webpay/dev/v1/webpayment' : 'https://api.orange.com/orange-money-webpay/cm/v1/webpayment'),
          headers: {'Authorization': 'Bearer $accessToken', 'Content-Type': 'application/json', 'Accept': 'application/json'},
          body: json.encode({
            "merchant_key": orangeMoneyModel.value.merchantKey ?? '',
            "currency": orangeMoneyModel.value.isSandbox == true ? "OUV" : charge.currency,
            "order_id": orderId,
            "amount": charge.amount,
            "reference": description,
            "lang": "en",
            "return_url": orangeMoneyModel.value.returnUrl.toString(),
            "cancel_url": orangeMoneyModel.value.cancelUrl.toString(),
            "notif_url": orangeMoneyModel.value.notifUrl.toString(),
          }),
        ).timeout(TransactionGuard.gatewayLimit);
        if (response.statusCode == 201) {
          final data = jsonDecode(response.body);
          if (data['message'] == 'OK') {
            payToken = data['pay_token'];
            paymentUrl = data['payment_url'];
          }
        }
      }
    } catch (e) {
      log("Orange Money: $e");
      ShowToastDialog.closeLoader();
      TransactionGuard.show(e, refused: "Something went wrong, please contact admin.");
      return;
    }
    ShowToastDialog.closeLoader();
    if (paymentUrl.isEmpty) {
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      return;
    }
    final result = await Get.to(() => OrangeMoneyScreen(initialURl: paymentUrl, accessToken: accessToken, amount: charge.amount, orangePay: orangeMoneyModel.value, orderId: orderId, payToken: payToken));
    if (GatewayRequest.paid(result, paid: '')) await _success();
  }

  // Xendit
  Future<void> _xendit(GatewayCharge charge) async {
    ShowToastDialog.showLoader("Please wait".tr);
    final XenditModel? model = await GatewayRequest.send(() async {
      final response = await http.post(
        Uri.parse('https://api.xendit.co/v2/invoices'),
        headers: {'Content-Type': 'application/json', 'Authorization': _basicAuth(xenditModel.value.apiKey.toString())},
        body: jsonEncode({'external_id': const Uuid().v1(), 'amount': charge.amountNum, 'payer_email': userModel.value.email ?? 'customer@domain.com', 'description': description, 'currency': charge.currency}),
      );
      return response.statusCode == 200 || response.statusCode == 201 ? XenditModel.fromJson(jsonDecode(response.body)) : XenditModel();
    });
    if (model == null) return;
    ShowToastDialog.closeLoader();
    if (model.id == null) {
      _failed();
      return;
    }
    final result = await Get.to(() => XenditScreen(initialURl: model.invoiceUrl ?? '', transId: model.id ?? '', apiKey: xenditModel.value.apiKey.toString()));
    if (GatewayRequest.paid(result, paid: '')) await _success();
  }
}
