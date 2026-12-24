/// Client point #113 (.qa/specs/APP-SPEC-113-ADVERT-PAYMENT.md, 23 Dec 2026):
/// a store pays for its advert in the app, at the admin's price per day for
/// the store's zone and region.
///
/// - The price (spec 3.2): days = max(1, ceil((end - start) / 24 h)), the
///   price of one day `advertisement_prices/{zoneId}.prices[regionId]`, the
///   total days x price in the region's currency. No price: cannot be paid
///   online ("Price not set for your zone, contact the admin").
/// - The payment (the client's decision of 23 Dec 2026,
///   .qa/specs/APP-PAYMENT-API-PROPOSAL.md): the app will pay through the
///   website's server API (`POST /methods`, then `POST /start` with the store
///   user's Firebase ID token), which takes the payment (the store wallet at
///   once, or a gateway's link) and writes the `advertisement_checkouts`
///   request and the advert's `paymentStatus: true` + `payment`. The app
///   never writes any of them and never debits a wallet itself. Until the
///   API exists, [AdvertPay.available] is false: Pay shows the price and
///   "coming soon", and nothing is written.
/// - The statuses the store sees (spec 3.5) and the payment methods it is
///   offered (spec 4 item 4).
///
/// Pure Dart, no Firestore reads: unit tested in test/advert_payment_test.dart.
library;

import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:vendor/models/advertisement_model.dart';

/// How an advert shows to the store (spec 3.5).
enum AdvertShown { pending, canceled, expired, paused, running, approved, other }

abstract final class AdvertRules {
  static const String pending = 'pending';

  /// An approved advert the store edited, waiting again: Pending to the store.
  static const String updated = 'updated';
  static const String approved = 'approved';
  static const String canceled = 'canceled';

  /// The priority of an advert the admin has not ranked (spec 3.5): a new
  /// advert is written with it, the store never sets another.
  static const String noPriority = 'N/A';

  /// The advert's status as the store and admin lists show it (spec 3.5):
  /// `canceled` Canceled; `pending` and `updated` Pending; then `approved`:
  /// Expired once its end passed, Paused while `isPaused`, Running once it
  /// started and is paid, else Approved. Anything else: [AdvertShown.other].
  static AdvertShown shown({String? status, bool? isPaused, bool? paid, DateTime? start, DateTime? end, required DateTime now}) {
    if (status == canceled) return AdvertShown.canceled;
    if (status == pending || status == updated) return AdvertShown.pending;
    if (status != approved) return AdvertShown.other;
    if (end != null && end.isBefore(now)) return AdvertShown.expired;
    if (isPaused == true) return AdvertShown.paused;
    if (paid == true && start != null && !start.isAfter(now)) return AdvertShown.running;
    return AdvertShown.approved;
  }

  /// The label of [s] (a translation key).
  static String label(AdvertShown s) => switch (s) {
        AdvertShown.pending => 'Pending',
        AdvertShown.canceled => 'Cancelled',
        AdvertShown.expired => 'Expired',
        AdvertShown.paused => 'Paused',
        AdvertShown.running => 'Running',
        AdvertShown.approved => 'Approved',
        AdvertShown.other => '',
      };

  /// The word the status chip's colour is read from (DsTone.fromStatus).
  static String tone(AdvertShown s) => switch (s) {
        AdvertShown.pending => 'pending',
        AdvertShown.canceled => 'cancelled',
        AdvertShown.expired => 'expired',
        AdvertShown.paused => 'paused',
        AdvertShown.running => 'running',
        AdvertShown.approved => 'approved',
        AdvertShown.other => '',
      };

  /// The priority as the store reads it (spec 3.5, never edited): "1", "2",
  /// "3", else N/A.
  static String priority(String? p) {
    final String v = (p ?? '').trim();
    return const {'1', '2', '3'}.contains(v) ? v : noPriority;
  }

  /// Whether the store may pay for the advert now (spec 4 item 1, the store
  /// panel's rule): approved, not paid, and not ended. A waiting advert
  /// (pending, updated) never has a Pay button.
  static bool canPay({String? status, bool? paid, DateTime? end, required DateTime now}) =>
      status == approved && paid != true && end != null && end.isAfter(now);

  /// The status a store's edit gives the advert: a waiting advert stays
  /// `pending`; any other (approved, canceled, updated) goes to `updated`,
  /// for the admin to check again.
  static String statusAfterEdit(String? status) => status == pending ? pending : updated;

  /// Days of an advert from [start] to [end] (spec 3.2): the duration
  /// rounded up to whole days, at least one (a start during the day counts
  /// as a day; the apps end an advert at 23:59:59).
  static int days(DateTime start, DateTime end) {
    final int ms = end.difference(start).inMilliseconds;
    return math.max(1, (ms / Duration.millisecondsPerDay).ceil());
  }

  /// The price of one day in [regionId] from the zone's prices document
  /// [doc] (`advertisement_prices/{zoneId}`, spec 3.1): `prices[regionId]`
  /// when it is a positive number; null otherwise (no price: cannot be paid
  /// online).
  static num? pricePerDay(Map<String, dynamic>? doc, String? regionId) {
    if (doc == null || regionId == null || regionId.isEmpty) return null;
    final Object? prices = doc['prices'];
    if (prices is! Map) return null;
    final Object? v = prices[regionId];
    final num? n = v is num ? v : num.tryParse('${v ?? ''}'.trim());
    if (n == null || n.isNaN || n.isInfinite || n <= 0) return null;
    return n;
  }

  /// [days] x [pricePerDay], with the currency's [decimals] (0 for XAF).
  static num total(int days, num pricePerDay, {int decimals = 0}) {
    final num t = days * pricePerDay;
    if (decimals <= 0) return t.round();
    return double.parse(t.toStringAsFixed(decimals));
  }

  /// The price of an advert of the store in [zoneId] and [regionId]
  /// (spec 3.2), null without a price for them.
  static AdvertQuote? quote({
    required DateTime start,
    required DateTime end,
    required Map<String, dynamic>? prices,
    required String? zoneId,
    required String? regionId,
    required String currency,
    int decimals = 0,
  }) {
    final num? perDay = pricePerDay(prices, regionId);
    if (perDay == null || zoneId == null || zoneId.isEmpty) return null;
    final int d = days(start, end);
    return AdvertQuote(zoneId: zoneId, regionId: regionId!, days: d, pricePerDay: perDay, total: total(d, perDay, decimals: decimals), currency: currency);
  }
}

/// What an advert costs (spec 3.2), and what the checkout request carries
/// for the server to check again.
class AdvertQuote {
  final String zoneId;
  final String regionId;
  final int days;
  final num pricePerDay;
  final num total;

  /// The region's currency code (XAF), '' when the region has none.
  final String currency;

  const AdvertQuote({required this.zoneId, required this.regionId, required this.days, required this.pricePerDay, required this.total, required this.currency});
}

/// What the server wrote once the advert was paid online (spec 3.3:
/// `advertisements/{id}.payment`).
class AdvertPaid {
  final num? amount;
  final String currency;
  final int? days;
  final num? pricePerDay;
  final String method;
  final String methodLabel;
  final String reference;
  final DateTime? paidAt;

  const AdvertPaid({this.amount, this.currency = '', this.days, this.pricePerDay, this.method = '', this.methodLabel = '', this.reference = '', this.paidAt});

  /// The advert's `payment` map, null when it has none (an advert the admin
  /// ticked paid by hand, an offline payment, has none).
  static AdvertPaid? of(Object? payment) {
    if (payment is! Map) return null;
    String text(String k) => (payment[k] ?? '').toString().trim();
    final Object? amount = payment['amount'];
    final Object? perDay = payment['pricePerDay'];
    final Object? days = payment['days'];
    final Object? at = payment['paidAt'];
    return AdvertPaid(
      amount: amount is num ? amount : num.tryParse(text('amount')),
      currency: text('currency'),
      days: days is num ? days.toInt() : int.tryParse(text('days')),
      pricePerDay: perDay is num ? perDay : num.tryParse(text('pricePerDay')),
      method: text('method'),
      methodLabel: text('methodLabel').isNotEmpty ? text('methodLabel') : AdvertPayMethods.label(text('method')),
      reference: text('reference'),
      paidAt: at is Timestamp ? at.toDate() : (at is DateTime ? at : null),
    );
  }
}

/// One payment method of the Pay sheet (spec 4 item 4).
class AdvertPayOption {
  /// The request's `method` (AdvertPayMethods).
  final String method;

  /// Its name (a brand, not translated; the wallet's is a translation key).
  final String label;

  /// Whether it can pay now; a greyed one says why ([reason]).
  final bool usable;

  /// Why it cannot pay (a translation key), null when it can.
  final String? reason;

  const AdvertPayOption({required this.method, required this.label, required this.usable, this.reason});
}

/// The methods of the store panel's advert checkout (spec 4 item 4, live 26
/// Nov 2026): every one switched on and available in the store's region
/// (`settings/{doc}.regionIds`, empty = every region), the wallet first.
abstract final class AdvertPayMethods {
  /// The store's own wallet (`vendors/{storeId}.wallet_amount`), which the
  /// website's server debits.
  static const String wallet = 'wallet';

  // The #92 gateways the website runs, by the keys the website's checkouts
  // use (the Finance keys, as event and subscription checkouts).
  static const String myCoolPay = 'mycoolpay';
  static const String myPvit = 'mypvit';
  static const String sebpayCm = 'sebpay_cm';
  static const String sebpayGn = 'sebpay_gn';
  static const String pispi = 'pispi';

  /// Confirmed on the server by the store panel (FlutterWave by its
  /// `tx_ref`, Razorpay by order + signature + captured payment).
  static const String flutterwave = 'flutterwave';
  static const String razorpay = 'razorpay';

  /// Every method a request may name, in the order the sheet lists them.
  static const List<String> payable = [wallet, myCoolPay, myPvit, sebpayCm, sebpayGn, pispi, flutterwave, razorpay];

  /// Listed greyed when switched on: the store panel cannot take an advert
  /// payment with them yet.
  static const List<String> notYet = ['stripe', 'paypal', 'paystack', 'mercadopago', 'xendit', 'midtrans', 'payfast', 'orangepay'];

  /// `settings/{doc}` of each method.
  static const Map<String, String> settingsDocs = {
    wallet: 'walletSettings',
    myCoolPay: 'mycoolpay_settings',
    myPvit: 'mypvit_settings',
    sebpayCm: 'sebpay_cm_settings',
    sebpayGn: 'sebpay_gn_settings',
    pispi: 'pispi_settings',
    flutterwave: 'flutterWave',
    razorpay: 'razorpaySettings',
    'stripe': 'stripeSettings',
    'paypal': 'paypalSettings',
    'paystack': 'payStack',
    'mercadopago': 'MercadoPago',
    'xendit': 'xendit_settings',
    'midtrans': 'midtrans_settings',
    'payfast': 'payFastSettings',
    'orangepay': 'orange_money_settings',
  };

  /// The one currency each #92 gateway takes: listed only when it is the
  /// region's (Sebpay Guinée never shows in Cameroon).
  static const Map<String, String> gatewayCurrency = {myCoolPay: 'XAF', myPvit: 'XAF', sebpayCm: 'XAF', sebpayGn: 'GNF', pispi: 'XOF'};

  static const Map<String, String> _labels = {
    myCoolPay: 'MyCoolPay',
    myPvit: 'MyPVIT',
    sebpayCm: 'Sebpay',
    sebpayGn: 'Sebpay',
    pispi: 'PI-SPI',
    flutterwave: 'FlutterWave',
    razorpay: 'Razorpay',
    'stripe': 'Stripe',
    'paypal': 'PayPal',
    'paystack': 'Paystack',
    'mercadopago': 'MercadoPago',
    'xendit': 'Xendit',
    'midtrans': 'MidTrans',
    'payfast': 'PayFast',
    'orangepay': 'Orange Money',
  };

  /// The wallet's name (a translation key).
  static const String walletLabel = 'Store wallet';

  /// The name of [method]: a brand as it is written, the wallet's key.
  static String label(String method) => method == wallet ? walletLabel : (_labels[method] ?? method);

  static bool isPayable(String? method) => payable.contains(method);

  /// Why a method cannot pay (translation keys).
  static const String lowBalance = 'Not enough money in the store wallet';
  static const String notSetUp = 'Not set up yet';
  static const String notAvailable = 'Not available for advertisement payments yet';

  /// Switched on: `isEnabled`, `isEnable` or `enable` (each gateway's
  /// document names it its own way).
  static bool on(Map<String, dynamic>? s) {
    if (s == null) return false;
    bool yes(Object? v) => v == true || v == 'true' || v == 1;
    return yes(s['isEnabled']) || yes(s['isEnable']) || yes(s['enable']);
  }

  /// Offered in [regionId]: `regionIds` empty, or naming it.
  static bool inRegion(Map<String, dynamic>? s, String? regionId) {
    final Object? ids = s?['regionIds'];
    final List<String> list = ids is List ? ids.map((e) => '$e').where((e) => e.isNotEmpty).toList() : const [];
    return list.isEmpty || (regionId != null && list.contains(regionId));
  }

  static bool _has(Map<String, dynamic>? s, String key) => (s?[key] ?? '').toString().trim().isNotEmpty;

  /// The methods of the Pay sheet, in order, from the settings documents
  /// [settings] (by method, as stored; a missing one is off), for an advert
  /// of [total] in [currency] in [regionId], with the store wallet holding
  /// [walletBalance].
  static List<AdvertPayOption> options({
    required Map<String, Map<String, dynamic>?> settings,
    required String? regionId,
    required String currency,
    required num? walletBalance,
    required num total,
  }) {
    bool listed(String m) => on(settings[m]) && inRegion(settings[m], regionId);
    final String code = currency.trim().toUpperCase();
    return [
      if (listed(wallet))
        (walletBalance ?? 0) >= total
            ? const AdvertPayOption(method: wallet, label: walletLabel, usable: true)
            : const AdvertPayOption(method: wallet, label: walletLabel, usable: false, reason: lowBalance),
      for (final String m in const [myCoolPay, myPvit, sebpayCm, sebpayGn, pispi])
        if (listed(m) && gatewayCurrency[m] == code) AdvertPayOption(method: m, label: label(m), usable: true),
      if (listed(flutterwave))
        _has(settings[flutterwave], 'publicKey') && _has(settings[flutterwave], 'secretKey')
            ? AdvertPayOption(method: flutterwave, label: label(flutterwave), usable: true)
            : AdvertPayOption(method: flutterwave, label: label(flutterwave), usable: false, reason: notSetUp),
      if (listed(razorpay))
        _has(settings[razorpay], 'razorpayKey') && _has(settings[razorpay], 'razorpaySecret')
            ? AdvertPayOption(method: razorpay, label: label(razorpay), usable: true)
            : AdvertPayOption(method: razorpay, label: label(razorpay), usable: false, reason: notSetUp),
      for (final String m in notYet)
        if (listed(m)) AdvertPayOption(method: m, label: label(m), usable: false, reason: notAvailable),
    ];
  }

  /// The method chosen first: the first usable one, else none.
  static String? firstUsable(List<AdvertPayOption> options) => options.where((o) => o.usable).firstOrNull?.method;
}

/// The status of an `advertisement_checkouts` request, as the website's
/// server writes it (spec 3.4).
enum AdvertCheckoutStatus {
  /// Written by the server, not paid yet.
  created('created'),

  /// At the gateway.
  paying('paying'),

  /// The advert is paid (`paymentStatus: true` + `payment`).
  completed('completed'),

  /// Not paid (`failureReason`); the store was not charged.
  failed('failed'),

  /// Paid at a gateway, the advert not marked paid: the admin finishes it.
  paidNotCredited('paid_not_credited');

  const AdvertCheckoutStatus(this.key);

  final String key;

  static AdvertCheckoutStatus? of(Object? key) => values.where((s) => s.key == key).firstOrNull;

  bool get isFinal => this == completed || this == failed || this == paidNotCredited;
}

/// How a payment ended, as the store is told once it is over or left.
enum AdvertPayOutcome { paid, failed, receivedNotMarked, notStarted, unknown }

/// Paying for an advert in the app (23 Dec 2026, the client: through the
/// website's server API, .qa/specs/APP-PAYMENT-API-PROPOSAL.md, never by
/// opening a spideli.com page or writing a request). One switch: while
/// [available] is false, Pay shows the advert's price and [comingSoon], and
/// nothing is written. Wiring the API: set [methods] and [start], then
/// [available].
abstract final class AdvertPay {
  /// Whether the store can pay for an advert in the app.
  static bool available = false;

  /// The Pay sheet's methods for [ad], as the server offers them (`POST
  /// /methods {kind: "advert", advertisementId, lang}`), in its order; null
  /// lists the app's own (AdvertPayMethods.options, from the settings
  /// documents). The API is not wired yet: null.
  static Future<List<AdvertPayOption>?> Function({required AdvertisementModel ad}) methods = appMethods;

  /// [methods] until the API is wired: the app's own list.
  static Future<List<AdvertPayOption>?> appMethods({required AdvertisementModel ad}) async => null;

  /// Pays [ad] by [method] (an AdvertPayMethods key) through the server API
  /// (`POST /start {requestId, kind: "advert", advertisementId, method,
  /// lang}`; for a gateway, its payment link, then `GET /{checkoutId}`), with
  /// its own progress, and returns `{advert, checkout}` once the payment is
  /// over or the store left it: the advert's data and the request's (at
  /// least its `status`, and its `failureReason` when the server gives one),
  /// either null when not known yet (AdvertCheckouts.outcome reads them).
  /// Throws only when the payment could not be started: nothing was charged.
  /// The API is not wired yet: this throws [UnsupportedError].
  static Future<Map<String, dynamic>?> Function({required AdvertisementModel ad, required String method}) start = notWired;

  /// [start] until the API is wired.
  static Future<Map<String, dynamic>?> notWired({required AdvertisementModel ad, required String method}) async =>
      throw UnsupportedError('advert_pay_not_available');

  /// The line the "coming soon" sheet shows (a translation key).
  static const String comingSoon = 'Paying for adverts in the app is coming soon. Nothing has been charged.';
}

abstract final class AdvertCheckouts {
  static const String collection = 'advertisement_checkouts';

  /// A request's id: `adc_` and a Firestore auto id (the server's).
  static const String idPrefix = 'adc_';

  /// The headers that tell the server's API who is paying (proposal 2):
  /// `Authorization: Bearer <the store user's Firebase ID token>`. Null
  /// without a token.
  static Map<String, String>? bearerHeaders(String? idToken) {
    final String token = (idToken ?? '').trim();
    return token.isEmpty ? null : {'Authorization': 'Bearer $token'};
  }

  /// The advert data [advert] says it is paid online (spec 3.3).
  static bool advertPaid(Map<String, dynamic>? advert) => advert?['paymentStatus'] == true && advert?['payment'] is Map;

  /// Nothing more will happen: the advert is paid, or the request's status
  /// is final.
  static bool isFinal(Map<String, dynamic>? advert, Map<String, dynamic>? checkout) =>
      advertPaid(advert) || AdvertCheckoutStatus.of(checkout?['status'])?.isFinal == true;

  /// What the store is told once the payment is over or left.
  static AdvertPayOutcome outcome(Map<String, dynamic>? advert, Map<String, dynamic>? checkout) {
    if (advertPaid(advert) || advert?['paymentStatus'] == true) return AdvertPayOutcome.paid;
    return switch (AdvertCheckoutStatus.of(checkout?['status'])) {
      AdvertCheckoutStatus.completed => AdvertPayOutcome.paid,
      AdvertCheckoutStatus.failed => AdvertPayOutcome.failed,
      AdvertCheckoutStatus.paidNotCredited => AdvertPayOutcome.receivedNotMarked,
      AdvertCheckoutStatus.created => AdvertPayOutcome.notStarted,
      _ => AdvertPayOutcome.unknown,
    };
  }

  /// The result's title (translation keys).
  static String title(AdvertPayOutcome o) => switch (o) {
        AdvertPayOutcome.paid => 'Advertisement paid',
        AdvertPayOutcome.failed || AdvertPayOutcome.notStarted => 'Payment not completed',
        AdvertPayOutcome.receivedNotMarked => 'Payment received',
        AdvertPayOutcome.unknown => 'Payment not confirmed',
      };

  /// What it means for the store (translation keys; a failure's
  /// `failureReason` is shown apart).
  static String message(AdvertPayOutcome o) => switch (o) {
        AdvertPayOutcome.paid => 'Your advertisement is paid. It shows to customers on its dates.',
        AdvertPayOutcome.failed => 'The payment did not go through. You were not charged.',
        AdvertPayOutcome.receivedNotMarked => 'We received your payment; our team will mark your advertisement paid.',
        AdvertPayOutcome.notStarted => 'The payment was not started. You were not charged.',
        AdvertPayOutcome.unknown => 'If you paid, your advertisement shows as paid once the payment is confirmed.',
      };
}
