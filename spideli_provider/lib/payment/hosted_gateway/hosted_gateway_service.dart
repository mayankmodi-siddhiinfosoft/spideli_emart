import 'package:spideliprovider/payment/hosted_gateway/hosted_gateway_direct.dart';

/// What the checkout screen asks: open a payment (its checkout page) and its
/// state. [DirectHostedPaymentBackend] calls the gateways with the keys of
/// their settings documents, like the app's other gateways.
class HostedPaymentStart {
  final String paymentId;
  final String checkoutUrl;

  /// The page the gateway sends the payer back to; the checkout screen
  /// stops there and asks the payment's state.
  final String returnUrl;

  /// An earlier attempt of the same purchase, whose answer was lost, turns out
  /// to be paid: nothing is left to pay.
  final bool paid;

  const HostedPaymentStart({required this.paymentId, required this.checkoutUrl, required this.returnUrl, this.paid = false});
}

/// A payment's state as the server tells it.
enum HostedPaymentState {
  pending,
  paid,
  failed,
  cancelled,
  expired,

  /// Paid for less than asked, or in another currency: not paid; the admin looks at it.
  mismatch;

  static HostedPaymentState of(Object? v) => HostedPaymentState.values.firstWhere((s) => s.name == v, orElse: () => HostedPaymentState.pending);

  bool get isSettled => this != HostedPaymentState.pending;
}

/// A refusal from the server: [reason] is one of payStart / payStatus's
/// reasons (gateway_off, gateway_not_in_region, region_unknown, bad_amount,
/// bad_currency, gateway_not_configured, gateway_refused, gateway_unreachable,
/// sign_in, ...).
class HostedPaymentException implements Exception {
  final String reason;
  final String? detail;

  const HostedPaymentException(this.reason, [this.detail]);

  @override
  String toString() => 'HostedPaymentException($reason${detail == null ? '' : ': $detail'})';
}

/// MyCoolPay's direct mobile money (#92, `paymentMode: "payin"`): no page;
/// the payer approves on their phone (a USSD code), after an SMS code
/// when MyCoolPay does not know the number yet.
class HostedPayinStart {
  final String paymentId;

  /// `PENDING` (approve on the phone with [ussd]) or `REQUIRE_OTP` (ask the
  /// SMS code, then [HostedPayinBackend.authorizePayin]).
  final String action;
  final String? ussd;

  const HostedPayinStart({required this.paymentId, required this.action, this.ussd});

  bool get needsCode => action == 'REQUIRE_OTP';
}

/// A backend that can take MyCoolPay's direct mobile money (#92).
abstract class HostedPayinBackend {
  /// Whether [method] is set to direct mobile money in [regionId]'s settings
  /// (read from Firestore in this app, hence a Future).
  Future<bool> payinMode(String method, String? regionId);

  /// Opens a direct mobile money payment (`/payin`): the request of
  /// [HostedPaymentBackend.start], with the payer's phone.
  Future<HostedPayinStart> startPayin(Map<String, dynamic> request);

  /// Sends the SMS [code] of a payment that needs it (`/payin/authorize`).
  Future<HostedPayinStart> authorizePayin(String paymentId, String code);
}

/// What the app asks the server; replaceable in tests.
abstract class HostedPaymentBackend {
  Future<HostedPaymentStart> start(Map<String, dynamic> request);

  Future<HostedPaymentState> status(String paymentId, {bool abandon = false});
}

/// A backend that remembers the payments it opened (spec F27): a purchase
/// whose result is not known is asked about before it is paid again.
abstract class HostedPaymentMemory {
  /// The caller of the checkout has the payment's result, [state].
  void ended(String paymentId, HostedPaymentState state);
}

abstract final class HostedGatewayService {
  static HostedPaymentBackend backend = DirectHostedPaymentBackend();
}
