import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:spideliprovider/constant/show_toast_dialog.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateway_payin_screen.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateway_screen.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateway_service.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateways.dart';
import 'package:spideliprovider/utils/transaction_guard.dart';

/// What a hosted gateway is asked to charge: a whole amount of the one
/// currency it takes (XAF and GNF have no minor unit, the server takes whole
/// amounts only). This app has no GatewayCharge (its other gateways send a
/// fixed currency); a hosted gateway charges the currency the plan's price is
/// shown in, and only when that is its own.
class HostedGatewayCharge {
  /// The ISO code of the currency (`XAF`).
  final String currency;

  /// The amount in whole units of [currency].
  final int amount;

  const HostedGatewayCharge._(this.currency, this.amount);

  /// The amount as the server takes it: 15000.
  num get amountNum => amount;

  /// What [method] charges for [amount] (major units, "15000.0") of
  /// [currency]; null when it cannot charge it ([refusal] says why).
  static HostedGatewayCharge? of(String method, Object? amount, String? currency) {
    final HostedGateway? gateway = HostedGateways.of(method);
    final String code = (currency ?? '').trim().toUpperCase();
    if (gateway == null || code != gateway.currency) return null;
    final double? value = amount is num ? amount.toDouble() : double.tryParse('${amount ?? ''}'.trim());
    if (value == null || !value.isFinite) return null;
    final int whole = value.round();
    return whole > 0 ? HostedGatewayCharge._(code, whole) : null;
  }

  /// Why [of] gave no charge, as the message the provider reads.
  static String refusal(String method, Object? amount, String? currency) {
    final HostedGateway? gateway = HostedGateways.of(method);
    if (gateway == null) return 'This payment method cannot be used right now. Choose another one.'.tr;
    if ((currency ?? '').trim().toUpperCase() != gateway.currency) return HostedGatewayCheckout.refusalMessage('bad_currency', gateway);
    return HostedGatewayCheckout.refusalMessage('bad_amount', gateway);
  }

  /// [of], called where the checkout starts, before its loader: null after
  /// telling the provider why (the gateway is then not opened, and nothing
  /// is charged).
  static HostedGatewayCharge? start(String method, Object? amount, String? currency) {
    final HostedGatewayCharge? charge = of(method, amount, currency);
    if (charge == null) ShowToastDialog.showToast(refusal(method, amount, currency));
    return charge;
  }
}

/// How a hosted payment ended. Every outcome but [paid] has already been
/// explained to the provider; the caller only goes on when [paid].
class HostedCheckoutOutcome {
  final HostedPaymentState state;

  /// The server's payment id (gateway_payments/{id}): the payment's
  /// reference, for Spideli Finance's receipts and for support.
  final String? paymentId;

  const HostedCheckoutOutcome(this.state, this.paymentId);

  bool get paid => state == HostedPaymentState.paid;
}

/// One hosted payment: the server opens it (payStart), the provider pays on
/// the gateway's page, the server confirms it (payStatus). The plan checkout
/// calls [pay] where it calls any gateway, with the [HostedGatewayCharge] it
/// worked out, and runs its own success step when the outcome is paid.
abstract final class HostedGatewayCheckout {
  /// Off in widget tests (no platform WebView there).
  @visibleForTesting
  static bool showWebView = true;

  /// [purpose] says what is paid (provider_subscription); [refId] the record
  /// it pays when it exists already.
  static Future<HostedCheckoutOutcome> pay({
    required String method,
    required HostedGatewayCharge charge,
    required String? regionId,
    required String purpose,
    String? refId,
    String? reason,
    String? name,
    String? phone,
    String? email,
  }) async {
    final HostedGateway? gateway = HostedGateways.of(method);
    if (gateway == null) {
      ShowToastDialog.showToast('This payment method cannot be used right now. Choose another one.'.tr);
      return const HostedCheckoutOutcome(HostedPaymentState.failed, null);
    }
    final Map<String, dynamic> request = {
      'gateway': gateway.method,
      'amount': charge.amountNum,
      'currency': charge.currency,
      'regionId': regionId,
      'purpose': {'kind': purpose, if (refId != null && refId.isNotEmpty) 'refId': refId},
      'reason': ?reason,
      'lang': Get.locale?.languageCode == 'en' ? 'en' : 'fr',
      'customer': {
        if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
        if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
        if (email != null && email.trim().isNotEmpty) 'email': email.trim(),
      },
    };
    // MyCoolPay set to direct mobile money (#92): the payer's number and
    // a USSD approval instead of the payment page.
    final HostedPaymentBackend backend = HostedGatewayService.backend;
    ShowToastDialog.showLoader('Please wait'.tr);
    if (!await NetworkMonitor.check()) {
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast(TransactionGuard.offlineMessage.tr);
      return const HostedCheckoutOutcome(HostedPaymentState.failed, null);
    }
    if (backend is HostedPayinBackend) {
      bool payin = false;
      try {
        payin = await (backend as HostedPayinBackend).payinMode(gateway.method, regionId);
      } catch (_) {
        // The settings could not be read: the payment page decides below.
      }
      if (payin) {
        ShowToastDialog.closeLoader();
        final HostedPayinResult? r = await Get.to<HostedPayinResult>(
          () => HostedPayinScreen(
          request: request,
          title: gateway.label,
          backend: backend as HostedPayinBackend,
          phone: phone,
          // PI-SPI (#92): asked every 3 s while the request lasts (150 s).
          pollEvery: gateway.method == HostedGateways.pispi ? const Duration(seconds: 3) : const Duration(seconds: 5),
          pollFor: gateway.method == HostedGateways.pispi ? const Duration(seconds: 160) : const Duration(minutes: 2),
        ),
        );
        final HostedPaymentState state = r?.state ?? HostedPaymentState.cancelled;
        if (r?.paymentId != null) _ended(r!.paymentId!, state);
        final String? message = outcomeMessage(state, r?.paymentId ?? '');
        if (message != null) ShowToastDialog.showToast(message);
        return HostedCheckoutOutcome(state, r?.paymentId);
      }
    }
    final HostedPaymentStart start;
    try {
      start = await backend.start(request);
    } on HostedPaymentException catch (e) {
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast(refusalMessage(e.reason, gateway));
      return const HostedCheckoutOutcome(HostedPaymentState.failed, null);
    } catch (_) {
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast(refusalMessage('gateway_unreachable', gateway));
      return const HostedCheckoutOutcome(HostedPaymentState.failed, null);
    }
    ShowToastDialog.closeLoader();
    // No result: the page was closed by something else than the customer.
    final HostedPaymentState state = start.paid
        ? HostedPaymentState.paid
        : await Get.to<HostedPaymentState>(() => HostedGatewayScreen(start: start, title: gateway.label, showWebView: showWebView)) ?? HostedPaymentState.pending;
    _ended(start.paymentId, state);
    final String? message = outcomeMessage(state, start.paymentId);
    if (message != null) ShowToastDialog.showToast(message);
    return HostedCheckoutOutcome(state, start.paymentId);
  }

  static void _ended(String paymentId, HostedPaymentState state) {
    final HostedPaymentBackend backend = HostedGatewayService.backend;
    if (backend is HostedPaymentMemory) (backend as HostedPaymentMemory).ended(paymentId, state);
  }

  /// What the provider reads when the server refused to open the payment.
  static String refusalMessage(String reason, HostedGateway gateway) {
    switch (reason) {
      case 'gateway_off':
      case 'gateway_not_configured':
        return '@method is not available right now. Choose another payment method.'.trParams({'method': gateway.label});
      case 'gateway_not_in_region':
      case 'region_unknown':
        return '@method is not available in your country. Choose another payment method.'.trParams({'method': gateway.label});
      case 'bad_currency':
        return '@method cannot take payments in this currency. Choose another payment method.'.trParams({'method': gateway.label});
      case 'bad_amount':
        return '@method cannot charge this amount. Choose another payment method.'.trParams({'method': gateway.label});
      case 'sign_in':
      case 'unauthenticated':
        return 'Please sign in again to pay.'.tr;
      case 'gateway_refused':
        return '@method refused the payment. Try again or choose another payment method.'.trParams({'method': gateway.label});
      case 'alias_not_found':
        return 'This PI-SPI payment address was not found. Check it in your bank or wallet app.'.tr;
      default:
        return 'The payment service did not answer. Please try again in a moment.'.tr;
    }
  }

  /// What the provider reads after the checkout page closed; null when paid.
  static String? outcomeMessage(HostedPaymentState state, String paymentId) {
    switch (state) {
      case HostedPaymentState.paid:
        return null;
      case HostedPaymentState.cancelled:
        return 'Payment cancelled'.tr;
      case HostedPaymentState.pending:
        return 'We have not received the payment confirmation yet. If you were charged, contact support with the reference @ref.'.trParams({'ref': paymentId});
      case HostedPaymentState.mismatch:
        return 'The amount received does not match this payment. Contact support with the reference @ref.'.trParams({'ref': paymentId});
      case HostedPaymentState.expired:
        return 'The payment page expired. Please try again.'.tr;
      case HostedPaymentState.failed:
        return 'Payment UnSuccessful!!'.tr;
    }
  }
}
