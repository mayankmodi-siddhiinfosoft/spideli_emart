import 'package:flutter/foundation.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateway_payin_screen.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateway_screen.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateway_service.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateways.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/gateway_charge.dart';
import 'package:get/get.dart';

/// How a hosted payment ended. Every outcome but [paid] has already been
/// explained to the customer (unless the caller asked to show [message]
/// itself); the caller only goes on when [paid].
class HostedCheckoutOutcome {
  final HostedPaymentState state;

  /// The server's payment id (gateway_payments/{id}): the payment's
  /// reference, for Spideli Finance's receipts and for support.
  final String? paymentId;

  /// Why it was not paid, as the customer reads it; null when paid.
  final String? message;

  const HostedCheckoutOutcome(this.state, this.paymentId, [this.message]);

  bool get paid => state == HostedPaymentState.paid;
}

/// One hosted payment, the same for every checkout: the server opens it
/// (payStart), the customer pays on the provider's page, the server confirms
/// it (payStatus). The checkouts call [pay] where they call any gateway, with
/// the [GatewayCharge] they already worked out, and run their own success
/// step when the outcome is paid.
abstract final class HostedGatewayCheckout {
  /// Off in widget tests (no platform WebView there).
  @visibleForTesting
  static bool showWebView = true;

  /// [purpose] says what is paid (order, ride, rental, parcel, on_demand,
  /// gift_card, wallet_topup, subscription, finance); [refId] the order,
  /// ride or booking it pays when it exists already. With [showMessages]
  /// false the outcome's message is not shown, for a caller that shows it in
  /// its own way (Spideli Finance's pay sheet).
  static Future<HostedCheckoutOutcome> pay({
    required String method,
    required GatewayCharge charge,
    required String? regionId,
    required String purpose,
    String? refId,
    String? reason,
    String? name,
    String? phone,
    String? email,
    bool showMessages = true,
  }) async {
    void tell(String message) {
      if (showMessages) ShowToastDialog.showToast(message);
    }

    final HostedGateway? gateway = HostedGateways.of(method);
    if (gateway == null) {
      final String message = 'This payment method cannot be used right now. Choose another one.'.tr;
      tell(message);
      return HostedCheckoutOutcome(HostedPaymentState.failed, null, message);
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
    // MyCoolPay set to direct mobile money (#92): the customer's number and
    // a USSD approval instead of the payment page.
    final HostedPaymentBackend backend = HostedGatewayService.backend;
    if (backend is HostedPayinBackend && (backend as HostedPayinBackend).payinMode(gateway.method, regionId)) {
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
      if (message != null) tell(message);
      return HostedCheckoutOutcome(state, r?.paymentId, message);
    }
    ShowToastDialog.showLoader('Please wait'.tr);
    if (!await NetworkMonitor.check()) {
      ShowToastDialog.closeLoader();
      final String message = TransactionGuard.offlineMessage.tr;
      tell(message);
      return HostedCheckoutOutcome(HostedPaymentState.failed, null, message);
    }
    final HostedPaymentStart start;
    try {
      start = await backend.start(request);
    } on HostedPaymentException catch (e) {
      ShowToastDialog.closeLoader();
      final String message = refusalMessage(e.reason, gateway);
      tell(message);
      return HostedCheckoutOutcome(HostedPaymentState.failed, null, message);
    } catch (_) {
      ShowToastDialog.closeLoader();
      final String message = refusalMessage('gateway_unreachable', gateway);
      tell(message);
      return HostedCheckoutOutcome(HostedPaymentState.failed, null, message);
    }
    ShowToastDialog.closeLoader();
    // No result: the page was closed by something else than the customer.
    final HostedPaymentState state = start.paid
        ? HostedPaymentState.paid
        : await Get.to<HostedPaymentState>(() => HostedGatewayScreen(start: start, title: gateway.label, showWebView: showWebView)) ?? HostedPaymentState.pending;
    _ended(start.paymentId, state);
    final String? message = outcomeMessage(state, start.paymentId);
    if (message != null) tell(message);
    return HostedCheckoutOutcome(state, start.paymentId, message);
  }

  static void _ended(String paymentId, HostedPaymentState state) {
    final HostedPaymentBackend backend = HostedGatewayService.backend;
    if (backend is HostedPaymentMemory) (backend as HostedPaymentMemory).ended(paymentId, state);
  }

  /// What the customer reads when the server refused to open the payment.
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

  /// What the customer reads after the checkout page closed; null when paid.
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
