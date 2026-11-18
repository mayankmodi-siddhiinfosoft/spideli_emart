import 'package:get/get.dart';
import 'package:vendor/constant/show_toast_dialog.dart';
import 'package:vendor/payment/hosted_gateway/hosted_gateways.dart';

/// What a hosted gateway (MyCoolPay, MyPVIT, Sebpay) is asked to charge: a
/// whole amount of its one currency (XAF and GNF have no decimals).
///
/// The customer app works this out with its `GatewayCharge` (Spideli
/// Finance's table of every gateway); the store app's other gateways still
/// send their fixed currencies, so only the four hosted ones are covered here.
/// The server checks the currency and the amount again (payStart).
class HostedGatewayCharge {
  /// The `PaymentGateway` name.
  final String method;

  /// The ISO code of the currency charged (`XAF`).
  final String currency;

  /// The amount in whole units of [currency]: 15000 XAF -> 15000.
  final int amountNum;

  const HostedGatewayCharge._(this.method, this.currency, this.amountNum);

  /// [currency] as an ISO code ("xaf " -> "XAF"); null when unknown.
  static String? codeOf(String? currency) {
    final String code = (currency ?? '').trim().toUpperCase();
    return code.isEmpty ? null : code;
  }

  /// Whether the hosted gateway [method] can charge [currency] at all.
  static bool canCharge(String method, String? currency) {
    final HostedGateway? gateway = HostedGateways.of(method);
    final String? code = codeOf(currency);
    return gateway != null && code != null && code == gateway.currency;
  }

  /// What [method] charges for [amount] (major units: "15000.0", 15000) of
  /// [currency], rounded to a whole unit; null when it is not a hosted
  /// gateway, [currency] is not its own, or the amount is not positive.
  static HostedGatewayCharge? of(String method, Object? amount, String? currency) {
    final HostedGateway? gateway = HostedGateways.of(method);
    final String? code = codeOf(currency);
    if (gateway == null || code == null || code != gateway.currency) return null;
    final double? value = amount is num ? amount.toDouble() : double.tryParse('${amount ?? ''}'.trim());
    if (value == null || !value.isFinite || value <= 0) return null;
    final int whole = value.round();
    return whole > 0 ? HostedGatewayCharge._(gateway.method, code, whole) : null;
  }

  /// Why [of] gave no charge, as the message the store reads.
  static String refusal(String method, Object? amount, String? currency) {
    final HostedGateway? gateway = HostedGateways.of(method);
    final String? code = codeOf(currency);
    if (gateway == null || code == null) return 'This payment method cannot be used right now. Choose another one.'.tr;
    if (!canCharge(method, code)) {
      return '@method cannot take payments in this currency. Choose another payment method.'.trParams({'method': gateway.label});
    }
    return '@method cannot charge this amount. Choose another payment method.'.trParams({'method': gateway.label});
  }

  /// [of], called where a checkout starts, before its loader: null after
  /// telling the store why (the gateway is then not opened, and nothing is
  /// charged).
  static HostedGatewayCharge? start(String method, Object? amount, String? currency) {
    final HostedGatewayCharge? charge = of(method, amount, currency);
    if (charge == null) ShowToastDialog.showToast(refusal(method, amount, currency));
    return charge;
  }
}
