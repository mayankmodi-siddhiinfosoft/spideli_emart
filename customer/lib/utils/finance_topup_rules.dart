/// Spideli Finance F14 (APP-SPEC-F14-FINANCE-TOPUP-GATEWAYS, 17 Nov 2026):
/// "Add money" with the #92 gateways (MyCoolPay, MyPVIT, Sebpay Cameroun /
/// Guinée, PI-SPI) runs on the website, which holds their secret keys. The
/// app creates `finance_topups/{id}`, opens the website's page for it in an
/// in-app browser, and follows the request's status. It never credits the
/// wallet for these gateways: the website does, once the gateway confirmed
/// the payment. Unit tested in test/finance_topup_test.dart.
library;

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/utils/finance_payment_rules.dart';
import 'package:customer/utils/finance_rules.dart';

/// The status of a top-up, as the website writes it (spec section 2, step 5).
enum TopupStatus {
  /// Created by the app, not opened yet.
  created('created'),

  /// At the gateway.
  paying('paying'),

  /// The wallet is credited.
  completed('completed'),

  /// Not paid (`failureReason`); the customer was not charged.
  failed('failed'),

  /// Paid, but the wallet could not be credited: the admin credits it by hand.
  paidNotCredited('paid_not_credited');

  const TopupStatus(this.key);

  final String key;

  static TopupStatus? of(Object? key) => values.where((s) => s.key == key).firstOrNull;

  /// Nothing more will happen on the website: the browser can close.
  bool get isFinal => this == completed || this == failed || this == paidNotCredited;
}

abstract final class FinanceTopups {
  static const String collection = 'finance_topups';

  /// The gateways whose top-ups run on the website (FinanceGateways keys,
  /// the request's `gateway`).
  static const Set<String> gateways = {
    FinanceGateways.myCoolPay,
    FinanceGateways.myPvit,
    FinanceGateways.sebpayCm,
    FinanceGateways.sebpayGn,
    FinanceGateways.pispi,
  };

  static bool isWebsite(String? gateway) => gateways.contains(gateway);

  /// Whether the gateway of the settings document [settings] (`settings/
  /// mycoolpay_settings`…, as stored, read whole) may take a top-up in
  /// [regionId] (spec section 1): switched on (`isEnabled` or `enable`) and
  /// `regionIds` empty or naming the region (empty: every region, as the
  /// website reads it; the app's in-app #92 checkouts read it as the
  /// gateway's own country). The deposit methods and the currency are the
  /// pay sheet's checks. The app's own limits on calling these gateways
  /// itself (PI-SPI sandbox only, #92) do not apply: the website runs them.
  static bool offeredIn(Map<String, dynamic>? settings, String? regionId) {
    if (settings == null || regionId == null || regionId.isEmpty) return false;
    bool on(Object? v) => v == true || v == 'true' || v == 1;
    if (!on(settings['isEnabled']) && !on(settings['enable'])) return false;
    final Object? ids = settings['regionIds'];
    final List<String> list = ids is List ? ids.map((e) => '$e').where((e) => e.isNotEmpty).toList() : const [];
    return list.isEmpty || list.contains(regionId);
  }

  /// Whether the sheet of a module offering [methods] (`deposit.methods`)
  /// may list the website gateway [g]: one of its families is offered
  /// (spec section 1; the rules refuse the request otherwise). The other
  /// gateways keep the pay sheet's own listing (client point 98).
  static bool familyOffered(FinanceGateway g, List<String> methods) => g.families.any(methods.contains);

  /// Whether [g] takes the region's currency ([regionCurrency]) at all
  /// (spec section 1: MyCoolPay, MyPVIT and Sebpay Cameroun XAF, Sebpay
  /// Guinée GNF, PI-SPI XOF). One that does not can never be used there:
  /// it is not listed (phone test, 17 Nov 2026: Sebpay Guinée showed in
  /// Cameroon, greyed, beside Sebpay Cameroun under the same name).
  static bool takesRegionCurrency(FinanceGateway g, String? regionCurrency) => regionCurrency != null && g.currencies.contains(regionCurrency);

  /// Whether the Add money sheet lists the website gateway [g] at all: one
  /// of its families is offered ([methods]) and it takes the region's
  /// currency. Then it is greyed only for a top-up in another currency
  /// ([currencyOk]), which the customer can change.
  static bool listed(FinanceGateway g, List<String> methods, String? regionCurrency) =>
      familyOffered(g, methods) && takesRegionCurrency(g, regionCurrency);

  /// Whether a top-up in [currency] can go to the website: only in the
  /// region's own currency ([regionCurrency]), which the website takes.
  static bool currencyOk(String currency, String? regionCurrency) => regionCurrency != null && currency == regionCurrency;

  /// The website's page of the top-up [id].
  static const String pageBase = 'https://spideli.com/finance/topup/';
  static Uri page(String id) => Uri.parse('$pageBase${Uri.encodeComponent(id)}');

  /// The HTTP headers of the website page's first load that tell the
  /// website who is paying (F5 events and #114, decision of 1 Dec 2026):
  /// `Authorization: Bearer <the signed-in user's Firebase ID token>`. Null
  /// without a token: the page opens as before (F14's top-ups send none).
  static Map<String, String>? bearerHeaders(String? idToken) {
    final String token = (idToken ?? '').trim();
    return token.isEmpty ? null : {'Authorization': 'Bearer $token'};
  }

  /// Whether [uri] is the website's own page of the top-up [id] (with or
  /// without `www.`, whatever its query), not the gateway's page it leads
  /// to: an error answer there (not uploaded, request unknown) shows the
  /// app's "Could not open the payment page." with Retry. [pageUri]: the
  /// website's page the same browser opened instead (client point 114, a
  /// provider subscription's checkout); the top-up's own page when null.
  static bool isPage(Uri? uri, String id, {Uri? pageUri}) {
    if (uri == null || uri.scheme != 'https') return false;
    final Uri p = pageUri ?? page(id);
    final String host = uri.host.toLowerCase();
    return (host == p.host || host == 'www.${p.host}') && uri.path.replaceFirst(RegExp(r'/+$'), '') == p.path;
  }

  /// Whether an HTTP error answer [status] means the website's page could
  /// not be opened, so the browser shows "Could not open the payment page."
  /// with Retry instead of a bare error page (phone test, 17 Nov 2026).
  /// - Only before the page was first shown ([shown]): later answers belong
  ///   to the page itself (its forms, its status polls, its messages).
  /// - Only "not found" (404: not uploaded yet, or the request unknown) and
  ///   server errors (5xx). A 403, 410 or 422 is the website's own refusal
  ///   page, with its reason, which the customer must read.
  /// - Only the website's page: [uri] is the answer's address. Android gives
  ///   it; iOS gives none, so [started] (the page the browser started
  ///   loading) stands in. A frame inside the page failing on iOS during
  ///   that first load looks the same: a rare false Retry, never a payment.
  /// [pageUri]: as for [isPage].
  static bool pageError({required int status, Uri? uri, Uri? started, required bool shown, required String id, Uri? pageUri}) {
    if (shown) return false;
    if (status != 404 && (status < 500 || status > 599)) return false;
    return isPage(uri ?? started, id, pageUri: pageUri);
  }

  /// Whether [a] and [b] are the same page: scheme, host (any case), path
  /// (with or without a trailing slash) and query, never the fragment.
  static bool sameAddress(Uri? a, Uri? b) {
    if (a == null || b == null) return false;
    String path(Uri u) => u.path.replaceFirst(RegExp(r'/+$'), '');
    return a.scheme == b.scheme && a.host.toLowerCase() == b.host.toLowerCase() && path(a) == path(b) && a.query == b.query;
  }

  /// Whether a main-frame load error [code] only means a load was replaced
  /// or stopped, not a page that could not be loaded: iOS reports
  /// NSURLErrorCancelled (-999) when a tap or a redirect starts another
  /// load, and WebKit's "frame load interrupted" (102) when the app keeps an
  /// app link out of the browser. Android reports neither (review).
  static bool cancelledLoad(int code) => code == -999 || code == 102;

  /// Whether a main-frame load error [code] means the page took too long,
  /// as the in-app browser's 60 s limit does (client point 64): iOS's
  /// NSURLErrorTimedOut (-1001; a request's own limit is also 60 s) and
  /// Android's ERROR_TIMEOUT (-8). The website may have been at work on it,
  /// unlike a page that got no answer at all (offline, unreachable).
  static bool timedOutLoad(int code) => code == -1001 || code == -8;

  /// The website's reason of a failed top-up [t] (`failureReason`), trimmed;
  /// null for any other status or without one. The Wallet tab shows it on
  /// the row (spec section 2: "the reason; the customer was not charged").
  static String? failureReason(Map<String, dynamic> t) {
    if (TopupStatus.of(t['status']) != TopupStatus.failed) return null;
    final String r = (t['failureReason'] ?? '').toString().trim();
    return r.isEmpty ? null : r;
  }

  /// An id the rules accept: 8-64 of [A-Za-z0-9-] (the website takes '_'
  /// too, but a receipt id always has one: `{method}_{reference}`).
  static bool validId(String id) => RegExp(r'^[A-Za-z0-9-]{8,64}$').hasMatch(id);

  /// The request the app creates (spec section 2, step 1): nothing else.
  static Map<String, dynamic> request({
    required String uid,
    required String regionId,
    required String gateway,
    required int amount,
    required String currency,
  }) {
    assert(isWebsite(gateway), 'only the website gateways');
    assert(amount > 0, 'a positive amount');
    return {
      'userId': uid,
      'regionId': regionId,
      'gateway': gateway,
      'amount': amount,
      'currency': currency,
      'status': TopupStatus.created.key,
      'createdAt': FieldValue.serverTimestamp(),
    };
  }

  /// The translation key of what [status] means for the customer (spec
  /// section 2, the table), with the website's `failureReason` shown apart.
  /// `created`: the website never started the gateway. `paying`, or no
  /// status read at all: it may still complete, so the customer is told how.
  static String message(TopupStatus? status) => switch (status) {
        TopupStatus.completed => 'The money is in your Spideli Finance wallet.',
        TopupStatus.failed => 'The payment did not go through. You were not charged.',
        TopupStatus.paidNotCredited => 'We received your payment; our team will add it to your wallet.',
        TopupStatus.created => 'The payment was not started.',
        _ => 'If you paid, the money reaches your wallet once the payment is confirmed.',
      };

  /// The title of the result (and the status chip of its row).
  static String title(TopupStatus? status) => switch (status) {
        TopupStatus.completed => 'Money added',
        TopupStatus.failed || TopupStatus.created => 'Payment not completed',
        TopupStatus.paidNotCredited => 'Payment received',
        TopupStatus.paying => 'Payment in progress',
        null => 'Payment not confirmed',
      };

  /// The chip of a top-up's row: its [title], shortened where that does
  /// not fit a chip ("Payment not completed" was cut on the phone test).
  static String chipLabel(TopupStatus? status) => switch (status) {
        TopupStatus.failed || TopupStatus.created => 'Not completed',
        _ => title(status),
      };

  /// The amount of a top-up's row: with a + while the money is coming or
  /// came, plain once the payment failed (nothing came in).
  static String amountText(TopupStatus? status, int amount, String currency) =>
      status == TopupStatus.failed || status == TopupStatus.created ? FinanceMoney.format(amount, currency) : FinanceMoney.signed(amount, currency);

  /// The FinStatus key that colours a top-up's chip: in progress, waiting
  /// for the team (it needs their attention), or failed.
  static String chip(TopupStatus? status) => switch (status) {
        TopupStatus.paying => 'processing',
        TopupStatus.paidNotCredited => 'pending',
        TopupStatus.failed => 'failed',
        TopupStatus.completed => 'completed',
        _ => 'draft',
      };

  /// How long an unfinished top-up stays on the Wallet tab: at the gateway
  /// (the website gives a request 30 minutes; the gateway may take longer),
  /// and a failure (for the customer who left before it came).
  static const Duration payingShownFor = Duration(hours: 2);
  static const Duration failedShownFor = Duration(hours: 24);

  /// Whether the Wallet tab lists [t] at [now] ([createdAt]: its time):
  /// paid and waiting for the team (always, until the team completes it),
  /// at the gateway (for [payingShownFor]) or failed (for [failedShownFor]).
  static bool shown(Map<String, dynamic> t, DateTime now, DateTime? createdAt) {
    final s = TopupStatus.of(t['status']);
    if (s == TopupStatus.paidNotCredited) return true;
    if (createdAt == null) return false;
    if (s == TopupStatus.paying) return now.difference(createdAt) <= payingShownFor;
    if (s == TopupStatus.failed) return now.difference(createdAt) <= failedShownFor;
    return false;
  }

  /// The statuses the Wallet tab reads.
  static List<String> get listedStatuses => [TopupStatus.paying.key, TopupStatus.paidNotCredited.key, TopupStatus.failed.key];

  /// An Android `intent:` link (`intent://pay?x=1#Intent;scheme=om;package=
  /// com.orange;S.browser_fallback_url=https%3A...;end`), as a gateway page
  /// may offer to open a mobile money app: the app's own link, its package,
  /// and the web page to load when no app opens it (null when not given or
  /// not a web page). Null for any other link.
  static ({Uri? app, String? package, Uri? fallback})? intentLink(String url) {
    if (!url.startsWith('intent:')) return null;
    final int hash = url.indexOf('#Intent;');
    final String body = url.substring('intent:'.length, hash < 0 ? url.length : hash);
    final Map<String, String> extras = {};
    if (hash >= 0) {
      for (final String part in url.substring(hash + '#Intent;'.length).split(';')) {
        final int i = part.indexOf('=');
        if (i > 0) extras[part.substring(0, i)] = part.substring(i + 1);
      }
    }
    final String scheme = extras['scheme'] ?? '';
    final Uri? app = scheme.isEmpty || !RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*$').hasMatch(scheme) ? null : Uri.tryParse('$scheme:${body.startsWith('//') ? body : '//$body'}');
    final String? raw = extras['S.browser_fallback_url'];
    Uri? fallback;
    if (raw != null) {
      try {
        fallback = Uri.tryParse(Uri.decodeComponent(raw));
      } catch (_) {
        fallback = null;
      }
    }
    if (fallback != null && fallback.scheme != 'https' && fallback.scheme != 'http') fallback = null;
    final String? package = (extras['package'] ?? '').isEmpty ? null : extras['package'];
    return (app: app, package: package, fallback: fallback);
  }
}
