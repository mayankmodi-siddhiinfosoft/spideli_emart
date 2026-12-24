import 'package:customer/utils/maintenance_mode.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/gateway_charge.dart';
import 'package:customer/payment/create_razor_pay_order_model.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateway_checkout.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateways.dart';
import 'package:customer/payment/rozorpay_conroller.dart';
import 'package:customer/screen_ui/multi_vendor_service/wallet_screen/wallet_screen.dart' show PaymentGateway;
import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'dart:math' as maths;
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/collection_name.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/models/payment_model/flutter_wave_model.dart';
import 'package:customer/models/payment_model/hosted_gateway_settings.dart';
import 'package:customer/models/payment_model/mercado_pago_model.dart';
import 'package:customer/models/payment_model/mid_trans.dart';
import 'package:customer/models/payment_model/orange_money.dart';
import 'package:customer/models/payment_model/pay_fast_model.dart';
import 'package:customer/models/payment_model/pay_stack_model.dart';
import 'package:customer/models/payment_model/paypal_model.dart';
import 'package:customer/models/payment_model/razorpay_model.dart';
import 'package:customer/models/payment_model/stripe_model.dart';
import 'package:customer/models/payment_model/xendit.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/service/event_ticket_service.dart';
import 'package:customer/service/real_estate_service.dart';
import 'package:customer/service/re_rentals_service.dart';
import 'package:customer/service/carpool_service.dart';
import 'package:customer/themes/app_them_data.dart';
import 'package:flutter_paypal/flutter_paypal.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import '../payment/mercado_pago_screen.dart';
import '../payment/pay_fast_screen.dart';
import '../payment/midtrans_screen.dart';
import '../payment/orange_pay_screen.dart';
import '../payment/paystack/pay_stack_screen.dart';
import '../payment/paystack/pay_stack_url_model.dart';
import '../payment/paystack/paystack_url_genrater.dart';
import '../payment/stripe_failed_model.dart';
import '../payment/xendit_model.dart';
import '../payment/xendit_screen.dart';
import '../service/fire_store_utils.dart';
import 'package:customer/utils/preferences.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../themes/show_toast_dialog.dart';
import 'package:customer/utils/external_wallet.dart';
import 'package:customer/utils/gateway_request.dart';
import 'package:customer/utils/transaction_guard.dart';

class WalletController extends GetxController {
  RxBool isLoading = true.obs;

  Rx<TextEditingController> topUpAmountController = TextEditingController().obs;

  RxList<WalletTransactionModel> walletTransactionList = <WalletTransactionModel>[].obs;

  /// orderId -> regionId for order-based rows without their own `regionId`.
  RxMap<String, String> orderRegions = <String, String>{}.obs;

  /// Currency of a wallet row: a row tied to an order uses that order's
  /// region (history); a top-up uses the customer's region; otherwise global.
  CurrencyModel? currencyFor(WalletTransactionModel transaction) {
    final String? own = transaction.regionId;
    if (own != null && own.isNotEmpty) return RegionService.currencyForRecord(own);
    final String? orderId = transaction.orderId;
    if (orderId == null || orderId.isEmpty) return RegionService.customerCurrency;
    return RegionService.currencyForRecord(orderRegions[orderId]);
  }

  Rx<UserModel> userModel = UserModel().obs;
  RxString selectedPaymentMethod = "".obs;

  // ── Spideli Finance checkout (FinancePaymentService) ─────────────────
  // Finance payments run the same gateways. With [onPaid] set, a gateway
  // success calls it (gateway key, its transaction id when the gateway gives
  // one) instead of crediting the shopping wallet, a failed or cancelled
  // checkout calls [onPaymentFailed], and the shopping-wallet steps around
  // them (toasts, closing the top-up screen) are skipped. [chargeCurrency] /
  // [chargeUnits] are the currency the pay sheet charges and its amount in
  // the gateway's smallest unit (Stripe, PayStack, Razorpay). All null for
  // the shopping wallet, whose top-up is charged in the customer's currency
  // (the wallet's; [_charge]).
  Future<void> Function(String method, String? reference)? onPaid;
  void Function(String method, String? message)? onPaymentFailed;
  String? chargeCurrency;
  int? chargeUnits;
  String? _stripeIntentId;
  String? _midtransOrderId;

  bool get _financeCheckout => onPaid != null;

  /// A finance checkout ended ([ok] true: paid, false: not, anything else: not
  /// known): true when it was one (the caller stops there).
  bool _financeResult(String method, Object? ok, String? reference) {
    if (!_financeCheckout) return false;
    if (ok == true) {
      onPaid!(method, reference);
    } else {
      onPaymentFailed?.call(method, ok == false ? null : TransactionGuard.unconfirmedMessage.tr);
    }
    return true;
  }

  /// A finance checkout failed before or inside the gateway: true when it was one.
  bool _financeFailed(String method, [String? message]) {
    if (!_financeCheckout) return false;
    onPaymentFailed?.call(method, message);
    return true;
  }

  @override
  void onInit() {
    // TODO: implement onInit
    getPaymentSettings();
    getWalletTransaction();
    super.onInit();
  }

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

  /// The region whose gateways [getPaymentSettings] loaded: the one a hosted
  /// payment is opened for (the server checks the gateway serves it).
  String? paymentRegionId;

  /// The gateways of [regionId] (Spideli Finance passes its own region); by
  /// default the customer's current region. One that cannot charge the
  /// top-up's currency ([topUpCurrency]) is listed greyed out
  /// (GatewayAvailability), as Spideli Finance's pay sheet lists it.
  Future<void> getPaymentSettings({String? regionId}) async {
    // A top-up is not tied to a store: methods of the customer's current
    // region when it resolves to one, else all of them (spec 18.7).
    await RegionService.ensureLoaded();
    final String? region = regionId ?? RegionService.customerRegionId;
    paymentRegionId = region;
    Map<String, dynamic> settings(String key) => RegionService.gatewaySettings(key, region);
    await FireStoreUtils.getPaymentSettingsData().then((value) {
      payFastModel.value = PayFastModel.fromJson(settings(Preferences.payFastSettings));
      mercadoPagoModel.value = MercadoPagoModel.fromJson(settings(Preferences.mercadoPago));
      payPalModel.value = PayPalModel.fromJson(settings(Preferences.paypalSettings));
      stripeModel.value = StripeModel.fromJson(settings(Preferences.stripeSettings));
      flutterWaveModel.value = FlutterWaveModel.fromJson(settings(Preferences.flutterWave));
      payStackModel.value = PayStackModel.fromJson(settings(Preferences.payStack));
      razorPayModel.value = RazorPayModel.fromJson(settings(Preferences.razorpaySettings));

      midTransModel.value = MidTrans.fromJson(settings(Preferences.midTransSettings));
      orangeMoneyModel.value = OrangeMoney.fromJson(settings(Preferences.orangeMoneySettings));
      xenditModel.value = Xendit.fromJson(settings(Preferences.xenditSettings));
      // Offered only in their own country (RegionService.gatewaySettings).
      hostedSettings.assignAll({for (final g in HostedGateways.all) g.method: HostedGatewaySettings.fromJson(settings(g.prefsKey))});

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

  Future<void> getWalletTransaction() async {
    if (Constant.userModel != null) {
      await FireStoreUtils.getWalletTransaction().then((value) {
        if (value != null) {
          walletTransactionList.value = value;
        }
      });
      // Region of order-based rows written before rows carried `regionId`.
      orderRegions.value = await RegionService.orderRegionIds(
        walletTransactionList.where((t) => (t.regionId ?? '').isEmpty && (t.orderId ?? '').isNotEmpty).map((t) => t.orderId),
      );
      // Spideli F5: an event purchase or refund is priced in its event order's region.
      try {
        orderRegions.addAll(await EventTicketService.walletOrderRegions(walletTransactionList));
      } catch (_) {}
      // Spideli Real Estate (RE3 2.3): a paid estimate is priced in its request's region.
      try {
        orderRegions.addAll(await RealEstateService.walletOrderRegions(walletTransactionList));
      } catch (_) {}
      // Spideli Real Estate (RE5 2.3): a rent's line is priced in its rent's region.
      try {
        orderRegions.addAll(await ReRentalsService.walletOrderRegions(walletTransactionList));
      } catch (_) {}
      // Spideli Carpool (spec 2.5): a seat, its refund or an earning is priced in its booking's region.
      try {
        orderRegions.addAll(await CarpoolService.walletOrderRegions(walletTransactionList));
      } catch (_) {}
      await FireStoreUtils.getUserProfile(FireStoreUtils.getCurrentUid()).then((value) {
        if (value != null) {
          userModel.value = value;
        }
      });
    }
    isLoading.value = false;
  }

  /// A top-up is running: the button waits.
  RxBool isPaying = false.obs;

  /// The top-up being paid: its wallet row's id is made before the gateway is
  /// opened, and is the same on every attempt (spec F27).
  ({String scope, String id, double amount, String method})? _topUp;

  /// One tap on Top-up: another one does nothing until [pay] is finished.
  Future<void> oneTap(Future<void> Function() pay) async {
    if (isPaying.value) return;
    isPaying.value = true;
    try {
      if (await _prepareTopUp()) {
        await pay();
        await _toppingUp;
      }
    } finally {
      isPaying.value = false;
    }
  }

  Future<bool> _prepareTopUp() async {
    final String amount = topUpAmountController.value.text;
    final double value = double.parse(amount);
    final String scope = '${FireStoreUtils.topUpScope}:$amount';
    if (!await GatewayRequest.ready(scope)) return false;
    _topUp = (scope: scope, id: AttemptIds.of(scope, Constant.getUuid), amount: value, method: selectedPaymentMethod.value);
    return true;
  }

  Future<void>? _toppingUp;

  Future<void> walletTopUp() {
    isPaying.value = true;
    return _toppingUp ??= _creditTopUp().whenComplete(() {
      _toppingUp = null;
      isPaying.value = false;
    });
  }

  /// The gateway was paid: the wallet row and the credit in one write, kept on
  /// the device until it is saved.
  Future<void> _creditTopUp() async {
    final String uid = FireStoreUtils.getCurrentUid();
    final String scope = _topUp?.scope ?? '${FireStoreUtils.topUpScope}:${topUpAmountController.value.text}';
    final String id = _topUp?.id ?? AttemptIds.of(scope, Constant.getUuid);
    WalletTransactionModel transactionModel = WalletTransactionModel(
      id: id,
      amount: _topUp?.amount ?? double.parse(topUpAmountController.value.text),
      date: Timestamp.now(),
      paymentMethod: _topUp?.method ?? selectedPaymentMethod.value,
      transactionUser: "user",
      userId: uid,
      isTopup: true,
      note: "Wallet Top-up",
      paymentStatus: "success",
    );
    _topUp = null;

    ShowToastDialog.showLoader("Please wait".tr);
    final int mark = TransactionGuard.mark();
    Object? error;
    try {
      await TransactionGuard.record(
        scope: scope,
        id: id,
        label: 'Wallet top-up',
        guard: '${CollectionName.wallet}/$id',
        writes: topUpWrites(transactionModel),
      );
      // The checkouts check this copy of the balance before a wallet payment.
      await TransactionGuard.after(() => FireStoreUtils.refreshWalletAmount(uid));
    } catch (e) {
      log('top-up not saved: $e');
      error = e;
    }
    ShowToastDialog.closeLoader();
    if (error != null && TransactionGuard.failureOf(error) == TransactionFailure.busy) return;
    getWalletTransaction();
    if (!TransactionGuard.leftSince(mark)) Get.back();
    if (error == null) {
      ShowToastDialog.showToast("Amount Top-up successfully".tr);
    } else {
      // Paid, and kept on the device until it is saved: the next top-up is
      // another one.
      AttemptIds.done(scope);
      TransactionGuard.show(const UnconfirmedException(paid: true));
    }
  }

  static List<GuardWrite> topUpWrites(WalletTransactionModel row) => [
        GuardWrite.set('${CollectionName.wallet}/${row.id}', row.toJson()),
        GuardWrite.update('${CollectionName.users}/${row.userId}', const {}, increments: {'wallet_amount': row.amount ?? 0}),
      ];

  /// A gateway request that takes no money yet ([GatewayRequest.send]): a
  /// finance payment is told its failure instead.
  Future<T?> _ask<T extends Object>(String financeMethod, Future<T?> Function() request) =>
      GatewayRequest.send<T>(request, failed: (message) => _financeFailed(financeMethod, message.tr));

  /// The currency of a shopping top-up: the customer's, the wallet's.
  String? get topUpCurrency => RegionService.customerCurrency?.code;

  /// What this checkout charges [method] for [amount] (major units): a
  /// Finance payment in the currency its pay sheet chose ([chargeCurrency]),
  /// a shopping top-up in the customer's currency, the wallet's
  /// (GatewayCharge). Null after the customer is told why it cannot: a
  /// Finance payment fails with that message, a top-up shows it.
  GatewayCharge? _charge(String method, Object? amount) {
    if (!_financeCheckout) return GatewayCharge.start(method, amount, topUpCurrency);
    final GatewayCharge? charge = GatewayCharge.of(method, amount, chargeCurrency);
    if (charge == null) _financeFailed(GatewayCharge.keyOf(method) ?? method, GatewayCharge.refusal(method, amount, chargeCurrency));
    return charge;
  }

  /// Razorpay for a top-up: its order, in the charge's currency and smallest
  /// unit, then its checkout. (A Finance payment creates its own order.)
  Future<void> razorpayMakePayment({required String amount}) async {
    final GatewayCharge? charge = _charge(PaymentGateway.razorpay.name, amount);
    if (charge == null) return;
    final CreateRazorPayOrderModel? order = await _ask(
      'razorpay',
      () => RazorPayController().createOrderRazorPay(amount: charge.amountNum.toDouble(), razorpayModel: razorPayModel.value, currency: charge.currency),
    );
    if (order == null) return;
    openCheckout(amount: amount, orderId: order.id);
  }

  // Strip
  Future<void> stripeMakePayment({required String amount}) async {
    final GatewayCharge? charge = _charge(PaymentGateway.stripe.name, amount);
    if (charge == null) return;
    try {
      final Map<String, dynamic>? paymentIntentData = await _ask('stripe', () => createStripeIntent(charge: charge));
      if (paymentIntentData == null) return;
      if (paymentIntentData.containsKey("error")) {
        if (_financeFailed('stripe')) return;
        Get.back();
        ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      } else {
        _stripeIntentId = paymentIntentData['id']?.toString();
        await Stripe.instance.initPaymentSheet(
          paymentSheetParameters: SetupPaymentSheetParameters(
            paymentIntentClientSecret: paymentIntentData['client_secret'],
            allowsDelayedPaymentMethods: false,
            googlePay: PaymentSheetGooglePay(merchantCountryCode: 'US', testEnv: true, currencyCode: charge.currency),
            // Not custom flow: presentPaymentSheet() itself confirms (charges),
            // for a top-up as for a Finance payment.
            customFlow: false,
            style: ThemeMode.system,
            appearance: PaymentSheetAppearance(colors: PaymentSheetAppearanceColors(primary: AppThemeData.primary300)),
            merchantDisplayName: 'GoRide',
          ),
        );
        await displayStripePaymentSheet(amount: amount);
      }
    } catch (e, s) {
      log("$e \n$s");
      if (_financeFailed('stripe')) return;
      // Never the raw exception and stack trace (17 Dec 2026).
      TransactionGuard.show(e);
    }
  }

  Future<void> displayStripePaymentSheet({required String amount}) async {
    try {
      MaintenanceMode.holdBriefly();
      await Stripe.instance.presentPaymentSheet();
      if (_financeResult('stripe', true, _stripeIntentId)) return;
      ShowToastDialog.showToast("Payment successfully".tr);
      await walletTopUp();
    } on StripeException catch (e) {
      var lo1 = jsonEncode(e);
      var lo2 = jsonDecode(lo1);
      StripePayFailedModel lom = StripePayFailedModel.fromJson(lo2);
      if (_financeFailed('stripe', lom.error.message)) return;
      ShowToastDialog.showToast(lom.error.message);
    } catch (e) {
      log("stripe sheet: $e");
      if (_financeFailed('stripe', e.toString())) return;
      TransactionGuard.show(e);
    }
  }

  Future<Map<String, dynamic>?> createStripeIntent({required GatewayCharge charge}) async {
    Map<String, dynamic> body = {
      'amount': (chargeUnits ?? charge.units).toString(),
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
    final GatewayCharge? charge = _charge(PaymentGateway.mercadoPago.name, amount);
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

    final response = await _ask('mercadopago', () => http.post(Uri.parse("https://api.mercadopago.com/checkout/preferences"), headers: headers, body: body));
    if (response == null) return null;

    if (response.statusCode == 200 || response.statusCode == 201) {
      final data = jsonDecode(response.body);
      ShowToastDialog.closeLoader();
      final value = await Get.to(MercadoPagoScreen(initialURl: data['init_point']));
      if (_financeResult('mercadopago', value, data['id']?.toString())) return null;
      if (GatewayRequest.paid(value)) await walletTopUp();
    } else {
      ShowToastDialog.closeLoader();
      if (_financeFailed('mercadopago')) return null;
      ShowToastDialog.showToast("Something want wrong please contact administrator".tr);
      print('Error creating preference: ${response.body}');
      return null;
    }
  }

  Future<void> paypalPaymentSheet(String amount, context) async {
    final GatewayCharge? charge = _charge(PaymentGateway.paypal.name, amount);
    if (charge == null) return;
    MaintenanceMode.holdBriefly();
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder:
            (BuildContext context) => _financePaypalPage(UsePaypal(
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
                if (_financeResult('paypal', true, params['paymentId']?.toString())) return;
                unawaited(GatewayRequest.afterPage(walletTopUp));
                ShowToastDialog.showToast("Payment Successful!!".tr);
              },
              // A finance checkout never pops here: the PayPal pages close
              // themselves, and an extra pop would close the finance screen.
              onError: (error) {
                if (_financeFailed('paypal', error is Map ? error['message']?.toString() : null)) return;
                if (GatewayRequest.payPalUnanswered(error)) return;
                Get.back();
                ShowToastDialog.showToast("Payment UnSuccessful!!".tr);
              },
              onCancel: (params) {
                if (_financeFailed('paypal')) return;
                Get.back();
                ShowToastDialog.showToast("Payment UnSuccessful!!".tr);
              },
            )),
      ),
    );
  }

  /// A finance checkout learns that the PayPal page was closed without paying
  /// (back button: PayPal reports nothing then). The shopping wallet's page is unchanged.
  Widget _financePaypalPage(Widget page) {
    if (!_financeCheckout) return page;
    return PopScope(onPopInvokedWithResult: (didPop, _) => didPop ? _financeFailed('paypal') : null, child: page);
  }

  ///PayStack Payment Method
  Future<void> payStackPayment(String totalAmount) async {
    final GatewayCharge? charge = _charge(PaymentGateway.payStack.name, totalAmount);
    if (charge == null) return;
    ShowToastDialog.showLoader("Please wait".tr);
    final PayStackUrlModel? payStackModel0 = await _ask(
      'paystack',
      () async => await PayStackURLGen.payStackURLGen(
        amount: (chargeUnits ?? charge.units).toString(),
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
    if (_financeResult('paystack', value, payStackModel0.data.reference)) return;
    if (GatewayRequest.paid(value)) await walletTopUp();
  }

  //flutter wave Payment Method
  Future<Null> flutterWaveInitiatePayment({required BuildContext context, required String amount}) async {
    final GatewayCharge? charge = _charge(PaymentGateway.flutterWave.name, amount);
    if (charge == null) return null;
    ShowToastDialog.showLoader("Please wait".tr);
    final url = Uri.parse('https://api.flutterwave.com/v3/payments');
    final headers = {'Authorization': 'Bearer ${flutterWaveModel.value.secretKey}', 'Content-Type': 'application/json'};

    // A finance payment has its own unique reference; it lets Flutterwave
    // offer every method of the currency (Mobile Money in XAF / XOF...).
    final String? txRef = _financeCheckout ? 'SPF-${const Uuid().v4()}' : _ref;
    final body = jsonEncode({
      "tx_ref": txRef,
      "amount": charge.amount,
      "currency": charge.currency,
      "redirect_url": "${Constant.globalUrl}payment/success",
      if (!_financeCheckout) "payment_options": "ussd, card, barter, payattitude",
      "customer": {
        "email": userModel.value.email.toString(),
        "phonenumber": userModel.value.phoneNumber, // Add a real phone number
        "name": userModel.value.fullName(), // Add a real customer name
      },
      "customizations": {"title": "Payment for Services", "description": "Payment for XYZ services"},
    });

    final response = await _ask('flutterwave', () => http.post(url, headers: headers, body: body));
    if (response == null) return null;

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      ShowToastDialog.closeLoader();
      final value = await Get.to(MercadoPagoScreen(initialURl: data['data']['link']));
      if (_financeResult('flutterwave', value, txRef)) return null;
      if (GatewayRequest.paid(value)) await walletTopUp();
    } else {
      ShowToastDialog.closeLoader();
      if (_financeFailed('flutterwave')) return null;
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
    final GatewayCharge? charge = _charge(PaymentGateway.payFast.name, amount);
    if (charge == null) return;
    ShowToastDialog.showLoader("Please wait".tr);
    final String? html = await _ask('payfast', () => PayStackURLGen.getPayHTML(payFastSettingData: payFastModel.value, amount: charge.amount, userModel: userModel.value));
    if (html == null) return;
    ShowToastDialog.closeLoader();
    final dynamic done = await Get.to(PayFastScreen(htmlData: html, payFastSettingData: payFastModel.value));
    // Closing the page (no result) is never a confirmed payment.
    if (_financeResult('payfast', done, null)) return;
    Get.back();
    if (GatewayRequest.paid(done, paid: "Payment successfully", notPaid: "Payment Failed")) await walletTopUp();
  }

  ///RazorPay payment function
  final Razorpay razorPay = Razorpay();

  void openCheckout({required amount, required orderId}) async {
    final GatewayCharge? charge = _charge(PaymentGateway.razorpay.name, amount);
    if (charge == null) return;
    var options = {
      'key': razorPayModel.value.razorpayKey,
      // The exact amount in paise (a Finance payment's chargeUnits).
      'amount': chargeUnits ?? charge.units,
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
      _financeFailed('razorpay');
    }
  }

  void handlePaymentSuccess(PaymentSuccessResponse response) {
    if (_financeResult('razorpay', true, response.paymentId)) return;
    ShowToastDialog.showToast("Payment Successful!!".tr);
    walletTopUp();
  }

  void handleExternalWaller(ExternalWalletResponse response) {
    // An external wallet's outcome is not reported back: not a confirmed finance payment.
    if (_financeFailed('razorpay')) return;
    Get.back();
    ShowToastDialog.showToast(ExternalWallet.processingMessage(response.walletName));
  }

  void handlePaymentError(PaymentFailureResponse response) {
    if (_financeFailed('razorpay', response.message)) return;
    Get.back();
    ShowToastDialog.showToast("Payment Failed!!".tr);
  }

  //Midtrans payment
  Future<void> midtransMakePayment({required String amount, required BuildContext context}) async {
    final GatewayCharge? charge = _charge(PaymentGateway.midTrans.name, amount);
    if (charge == null) return;
    ShowToastDialog.showLoader("Please wait".tr);
    final String? url = await _ask('midtrans', () => createPaymentLink(amount: charge.units));
    if (url == null) return;
    ShowToastDialog.closeLoader();
    if (url != '') {
      final String? orderId = _midtransOrderId;
      final value = await Get.to(() => MidtransScreen(initialURl: url));
      if (_financeResult('midtrans', value, orderId)) return;
      if (GatewayRequest.paid(value, notPaid: "Payment Unsuccessful!!")) await walletTopUp();
    } else {
      _financeFailed('midtrans');
    }
  }

  Future<String> createPaymentLink({required dynamic amount}) async {
    var ordersId = const Uuid().v1();
    _midtransOrderId = ordersId;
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
    final GatewayCharge? charge = _charge(PaymentGateway.orangeMoney.name, amount);
    if (charge == null) return;
    ShowToastDialog.showLoader("Please wait".tr);
    reset();
    var id = const Uuid().v4();
    final Object? paymentURL = await _ask<Object>('orange_money', () async => await fetchToken(context: context, orderId: id, amount: charge.amount, currency: charge.currency));
    if (paymentURL == null) return;
    ShowToastDialog.closeLoader();
    if (paymentURL.toString() != '') {
      final String paidOrder = orderId;
      final value = await Get.to(
        () => OrangeMoneyScreen(initialURl: paymentURL.toString(), accessToken: accessToken, amount: charge.amount, orangePay: orangeMoneyModel.value, orderId: orderId, payToken: payToken),
      );
      if (_financeResult('orange_money', value, paidOrder)) return;
      if (GatewayRequest.paid(value, notPaid: null)) await walletTopUp();
    } else {
      if (_financeFailed('orange_money')) return;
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

    if (response.statusCode == 200) {
      Map<String, dynamic> responseData = jsonDecode(response.body);

      accessToken = responseData['access_token'];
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
    print(response.statusCode);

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
    final GatewayCharge? charge = _charge(PaymentGateway.xendit.name, amount);
    if (charge == null) return;
    ShowToastDialog.showLoader("Please wait".tr);
    final XenditModel? model = await _ask('xendit', () => createXenditInvoice(amount: charge.amountNum, currency: charge.currency));
    if (model == null) return;
    ShowToastDialog.closeLoader();
    if (model.id != null) {
      final value = await Get.to(() => XenditScreen(initialURl: model.invoiceUrl ?? '', transId: model.id ?? '', apiKey: xenditModel.value.apiKey!.toString()));
      if (_financeResult('xendit', value, model.id)) return;
      if (GatewayRequest.paid(value, notPaid: "Payment Unsuccessful!!")) await walletTopUp();
    } else {
      _financeFailed('xendit');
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

  /// MyCoolPay, MyPVIT, Sebpay (HostedGateways): opened and confirmed by the
  /// server, in [paymentRegionId]. [method] is the selected one unless given
  /// (a Finance payment names it). HostedGatewayCheckout has already told the
  /// customer why a payment did not go through.
  Future<void> hostedGatewayPayment({required String amount, String? method}) async {
    final String gateway = method ?? selectedPaymentMethod.value;
    final String financeKey = HostedGateways.of(gateway)?.financeKey ?? gateway;
    final GatewayCharge? charge = _charge(gateway, amount);
    if (charge == null) return;
    final HostedCheckoutOutcome outcome = await HostedGatewayCheckout.pay(
      method: gateway,
      charge: charge,
      regionId: paymentRegionId,
      purpose: _financeCheckout ? 'finance' : 'wallet_topup',
      name: userModel.value.fullName(),
      phone: userModel.value.phoneNumber,
      email: userModel.value.email,
      // Spideli Finance's pay sheet shows why it did not go through itself
      // (its "Try again" dialog): one message, not two.
      showMessages: !_financeCheckout,
    );
    if (_financeCheckout) {
      outcome.paid ? _financeResult(financeKey, true, outcome.paymentId) : _financeFailed(financeKey, outcome.message);
      return;
    }
    if (outcome.paid) {
      ShowToastDialog.showToast("Payment Successful!!".tr);
      await walletTopUp();
    }
  }
}
