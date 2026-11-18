/// What a customer checkout gives a payment gateway: the order's own currency
/// and its total in the unit that gateway takes. Unit tested in
/// test/gateway_charge_test.dart.
///
/// Until 12 Nov 2026 every checkout (cart, wallet top-up, gift card, ride,
/// intercity, parcel, rental, on-demand service, plan purchase) sent each
/// gateway a fixed currency (Stripe and PayPal USD, PayStack ZAR, Flutterwave
/// NGN, Razorpay INR, Orange Money USD, Xendit IDR, Mercado Pago BRL) with the
/// order's total in the store's currency: a 15 000 XAF cart paid by Stripe
/// asked for 15 000 USD.
///
/// Now a checkout charges the currency its amounts are shown in (the store's,
/// the ride's, the customer's region...), with Spideli Finance's table of what
/// each integration can charge and in which unit ([FinanceGateways]). A
/// gateway the admin switched on that cannot charge that currency is still
/// listed, greyed out with [unavailableReason] and not selectable, as Spideli
/// Finance's pay sheet shows it (GatewayAvailability); it is never picked by
/// default ([canChargeIn]) and is refused if it is still chosen ([start]).
library;

import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/finance_payment_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/region_service.dart';
import 'package:get/get.dart';

class GatewayCharge {
  /// The gateway ([FinanceGateways] key: `stripe`, `paystack`, `orange_money`...).
  final String gateway;

  /// The ISO code of the order's currency (`XAF`).
  final String currency;

  /// The amount in minor units of [currency] (its ISO exponent): 15000 XAF
  /// -> 15000, 12.50 USD -> 1250.
  final int minor;

  const GatewayCharge._(this.gateway, this.currency, this.minor);

  /// The amount in the smallest unit the gateway's API takes: Stripe's own
  /// decimals (15000 XAF -> 15000, 12.50 USD -> 1250), PayStack's kobo or
  /// cents, Razorpay's paise, Midtrans' whole rupiah.
  int get units => FinanceGateways.units(gateway, minor, currency)!;

  /// The amount in major units as text, for the gateways that take it so
  /// (PayPal, Flutterwave, Orange Money, PayFast): "15000", "12.50".
  String get amount => FinanceGateways.major(minor, currency);

  /// The amount in major units as a number (Mercado Pago, Xendit): 15000, 12.5.
  num get amountNum => FinanceGateways.majorNum(minor, currency);

  /// `PaymentGateway` names (wallet_screen.dart) -> [FinanceGateways] keys.
  /// The wallet and cash on delivery are not gateways: they take any currency.
  static const Map<String, String> _keys = {
    'stripe': FinanceGateways.stripe,
    'paypal': FinanceGateways.paypal,
    'payStack': FinanceGateways.payStack,
    'mercadoPago': FinanceGateways.mercadoPago,
    'flutterWave': FinanceGateways.flutterwave,
    'payFast': FinanceGateways.payFast,
    'razorpay': FinanceGateways.razorpay,
    'midTrans': FinanceGateways.midTrans,
    'orangeMoney': FinanceGateways.orangeMoney,
    'xendit': FinanceGateways.xendit,
    'myCoolPay': FinanceGateways.myCoolPay,
    'myPvit': FinanceGateways.myPvit,
    'sebpayCm': FinanceGateways.sebpayCm,
    'sebpayGn': FinanceGateways.sebpayGn,
    'pispi': FinanceGateways.pispi,
  };


  /// The [FinanceGateways] key of the payment method [method] (a
  /// `PaymentGateway` name); null for the wallet and cash on delivery.
  static String? keyOf(String method) => _keys[method];

  /// [currency] as an ISO code ("xaf " -> "XAF"); null when unknown.
  static String? codeOf(String? currency) {
    final String code = (currency ?? '').trim().toUpperCase();
    return code.isEmpty ? null : code;
  }

  /// [amount] in major units ("15000.0", "12.5", 12.5) as minor units of
  /// [currency], rounded to its smallest unit as the app shows it; null when
  /// it is not a positive number.
  static int? minorOf(Object? amount, String currency) {
    final double? value = amount is num ? amount.toDouble() : double.tryParse('${amount ?? ''}'.trim());
    if (value == null || !value.isFinite || value <= 0) return null;
    int unit = 1;
    for (int i = 0; i < FinanceMoney.exponent(currency); i++) {
      unit *= 10;
    }
    final int minor = (value * unit).round();
    return minor > 0 ? minor : null;
  }

  /// Whether [method]'s integration can charge [currency] at all, whatever
  /// the amount (the checkout lists it). The wallet and cash on delivery can.
  static bool canCharge(String method, String? currency) {
    final String? key = keyOf(method);
    if (key == null) return true;
    final String? code = codeOf(currency);
    return code != null && (FinanceGateways.of(key)?.currencies.contains(code) ?? false);
  }

  /// What [method] charges for [amount] (major units) of [currency]; null
  /// when it cannot charge it exactly ([refusal] says why).
  static GatewayCharge? of(String method, Object? amount, String? currency) {
    final String? key = keyOf(method);
    final String? code = codeOf(currency);
    if (key == null || code == null) return null;
    final int? minor = minorOf(amount, code);
    if (minor == null || !FinanceGateways.chargeable(key, minor, code)) return null;
    return GatewayCharge._(key, code, minor);
  }

  /// Why [of] gave no charge, as the message the customer reads.
  static String refusal(String method, Object? amount, String? currency) {
    final String label = FinanceGateways.label(keyOf(method) ?? method);
    final String? code = codeOf(currency);
    if (code == null || keyOf(method) == null) return 'This payment method cannot be used right now. Choose another one.'.tr;
    if (!canCharge(method, code)) {
      return '@method cannot take payments in @currency. Choose another payment method.'.trParams({'method': label, 'currency': code});
    }
    return '@method cannot charge this amount. Choose another payment method.'.trParams({'method': label});
  }

  /// [of], called where a checkout starts, before its loader: null after
  /// telling the customer why (the gateway is then not opened, and nothing
  /// is charged).
  static GatewayCharge? start(String method, Object? amount, String? currency) {
    final GatewayCharge? charge = of(method, amount, currency);
    if (charge == null) ShowToastDialog.showToast(refusal(method, amount, currency));
    return charge;
  }

  /// Why a checkout in [currency] shows [method] greyed out ("Not available
  /// for payments in XAF", the words of Spideli Finance's pay sheet); null
  /// when it can charge it, or when the currency is unknown ([start] still
  /// refuses then).
  static String? unavailableReason(String method, String? currency) {
    final String? code = codeOf(currency);
    if (code == null || canCharge(method, code)) return null;
    return 'Not available for payments in @currency'.trParams({'currency': code});
  }

  /// Whether [method] can charge the currency of [regionId] (its own, else the
  /// global one): the checkouts only pick such a method by default. True when
  /// the currency is unknown.
  static bool canChargeIn(String method, String? regionId) {
    final String? currency = RegionService.currencyForRecord(regionId)?.code;
    return codeOf(currency) == null || canCharge(method, currency);
  }

  /// [RegionService.isGatewayUsable], and the method can charge the currency
  /// of [regionId]: used to drop a remembered choice after the methods reload.
  static bool isUsable(String method, String? regionId) => RegionService.isGatewayUsable(method, regionId) && canChargeIn(method, regionId);
}
