import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/payment/hosted_gateway/hosted_gateways.dart';
import 'package:get/get.dart';

/// What a hosted gateway is asked to charge: [amountNum] whole units of
/// [currency]. The Customer app works this out with its GatewayCharge; the
/// Driver app has none (its other gateways send their own fixed currency), so
/// this checks the same two things for the four hosted gateways: the amount
/// is in the gateway's one currency, and it is a positive amount of it (XAF
/// and GNF have no decimals, so it is rounded to a whole number).
class HostedGatewayCharge {
  /// The `PaymentGateway` name ([HostedGateways]).
  final String method;

  /// The ISO code of the amount's currency (`XAF`).
  final String currency;

  /// The amount in major units, a whole number: 15000.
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
    return gateway != null && codeOf(currency) == gateway.currency;
  }

  /// What [method] charges for [amount] (major units: "15000", 15000.0) of
  /// [currency]; null when it cannot charge it ([refusal] says why).
  static HostedGatewayCharge? of(String method, Object? amount, String? currency) {
    final HostedGateway? gateway = HostedGateways.of(method);
    if (gateway == null || !canCharge(method, currency)) return null;
    final double? value = amount is num ? amount.toDouble() : double.tryParse('${amount ?? ''}'.trim());
    if (value == null || !value.isFinite || value <= 0) return null;
    final int whole = value.round();
    return whole > 0 ? HostedGatewayCharge._(gateway.method, gateway.currency, whole) : null;
  }

  /// Why [of] gave no charge, as the message the driver reads.
  static String refusal(String method, Object? amount, String? currency) {
    final HostedGateway? gateway = HostedGateways.of(method);
    if (gateway == null || codeOf(currency) == null) return 'This payment method cannot be used right now. Choose another one.'.tr;
    if (!canCharge(method, currency)) {
      return '@method cannot take payments in this currency. Choose another payment method.'.trParams({'method': gateway.label});
    }
    return '@method cannot charge this amount. Choose another payment method.'.trParams({'method': gateway.label});
  }

  /// [of], called where the top-up starts, before its loader: null after
  /// telling the driver why (the gateway is then not opened, and nothing is
  /// charged).
  static HostedGatewayCharge? start(String method, Object? amount, String? currency) {
    final HostedGatewayCharge? charge = of(method, amount, currency);
    if (charge == null) ShowToastDialog.showToast(refusal(method, amount, currency));
    return charge;
  }
}
