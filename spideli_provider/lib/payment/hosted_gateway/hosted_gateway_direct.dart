import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spideliprovider/model/payment_model/hosted_gateway_settings.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateway_service.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateways.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/region_service.dart';
import 'package:spideliprovider/utils/transaction_guard.dart';

/// The hosted gateways called from the app, like the app's other gateways:
/// the keys come from their `settings/*` document (written by the admin
/// panel), the app opens the gateway's checkout page and reads the
/// payment's status from the gateway until it is settled.
///
/// - MyCoolPay (https://documenter.getpostman.com/view/17178321/UV5ZCx8f):
///   POST https://my-coolpay.com/api/{publicKey}/paylink, GET .../checkStatus/{ref}.
/// - MyPVIT v2 (https://docs.mypvit.pro): POST /v2/{secretCode}/renew-secret
///   (X-Secret, an hour), POST /{linkCode}/link, GET /{statusCode}/status.
/// - Sebpay (#92, the official SDK): POST {base}/checkout/sessions,
///   GET {base}/checkout/sessions/{id}, headers X-Public-Key and X-Secret-Key;
///   live https://newapi.sebpay.africa, sandbox https://api.sandbox.sebpay.bj.
///
/// - PI-SPI (#92, the BCEAO's API Business, sandbox only from the apps): an
///   OAuth2 token (client credentials), POST {apiUrl}/demandes-paiements to
///   the customer's alias, GET {apiUrl}/demandes-paiements/{txId}.
///
/// A payment is paid only when the provider says so for that payment and at
/// least its amount, in its currency; anything else is not paid.
class DirectHostedPaymentBackend implements HostedPaymentBackend, HostedPayinBackend, HostedPaymentMemory {
  DirectHostedPaymentBackend({http.Client? client, Future<HostedGatewaySettings> Function(HostedGateway gateway, String? regionId)? settingsOf, String Function()? newId})
      : _client = client ?? http.Client(),
        _settingsOf = settingsOf ?? settingsFromFirestore,
        _newId = newId ?? _randomId;

  final http.Client _client;
  final Future<HostedGatewaySettings> Function(HostedGateway gateway, String? regionId) _settingsOf;
  final String Function() _newId;

  /// The gateway's `settings/*` document as it is now, with the country rule
  /// of the plan checkout ([RegionService.hostedGatewaySettings]): switched
  /// off outside its country, for an unknown region, or when the document is
  /// missing.
  static Future<HostedGatewaySettings> settingsFromFirestore(HostedGateway gateway, String? regionId) async {
    await RegionService.ensureLoaded();
    final Map<String, HostedGatewaySettings> all = await FireStoreUtils.getHostedGatewaySettings();
    return RegionService.hostedGatewaySettings(gateway, all[gateway.method], regionId);
  }

  /// The payments this app opened, by payment id: kept on the device until
  /// their result has reached the checkout, so that a purchase whose result is
  /// not known is asked about, never paid a second time (spec F27).
  final Map<String, _Opened> _opened = {};

  static const String storeKey = 'hostedPayments';

  /// A payment older than this is left to support.
  static const Duration keepFor = Duration(hours: 24);

  /// How long an opened page, or a request on the customer's phone, can still
  /// be paid: a retry goes on with it instead of opening another one.
  static const Duration pageLife = Duration(minutes: 30);
  static const Duration payinLife = Duration(minutes: 10);

  /// MyPVIT's secret key, per account, until it runs out.
  static final Map<String, ({String secret, DateTime until})> _pvitSecrets = {};

  /// PI-SPI's access token, per client, until it runs out.
  static final Map<String, ({String token, DateTime until})> _pispiTokens = {};

  static const Duration _timeout = Duration(seconds: 20);
  static const String _liveSebpay = 'https://newapi.sebpay.africa/api/v1';
  static const String _sandboxSebpay = 'https://api.sandbox.sebpay.bj/api/v1';

  /// 20 letters and digits: MyPVIT's reference limit, unique enough for the others.
  static String _randomId() {
    const String chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    final math.Random r = math.Random.secure();
    return List.generate(20, (_) => chars[r.nextInt(chars.length)]).join();
  }

  Future<HostedGatewaySettings> _settingsFor(HostedGateway g, String? regionId) => _settingsOf(g, regionId).timeout(_timeout);

  // ------------------------------------------------------------ the open payments

  Future<void>? _loading;

  /// What an earlier run of the app left. Their settings (the keys) are read
  /// again, never kept with them.
  Future<void> _load() => _loading ??= () async {
        try {
          final stored = jsonDecode((await SharedPreferences.getInstance()).getString(storeKey) ?? '[]');
          if (stored is! List) return;
          for (final v in stored) {
            final _Opened? p = _Opened.fromJson(v);
            if (p != null && !_old(p)) _opened.putIfAbsent(p.id, () => p);
          }
        } catch (e) {
          log('hosted payments not loaded: ${e.runtimeType}');
        }
      }();

  static bool _old(_Opened p) => TransactionGuard.now().difference(p.at) > keepFor;

  Future<void> _save() async {
    _opened.removeWhere((_, p) => _old(p));
    try {
      final String text = jsonEncode([for (final p in _opened.values) p.toJson()]);
      await (await SharedPreferences.getInstance()).setString(storeKey, text);
    } catch (e) {
      log('hosted payments not saved: ${e.runtimeType}');
    }
  }

  Future<void> _remember(_Opened p) {
    _opened[p.id] = p;
    return _save();
  }

  Future<void> _forget(String id) async {
    if (_opened.remove(id) != null) await _save();
  }

  /// One wanted payment of the user: what a retry of it has in common.
  static String _intentOf(Map<String, dynamic> request, HostedGateway g, int amount, String currency, [String who = '']) {
    final Object? purpose = request['purpose'];
    return [
      TransactionGuard.uid(),
      g.method,
      request['regionId'] ?? '',
      amount,
      currency,
      if (purpose is Map) ...[purpose['kind'] ?? '', purpose['refId'] ?? ''],
      who,
    ].join('|');
  }

  Future<_Opened?> _earlier(String intent) async {
    await _load();
    return _opened.values.where((p) => p.intent == intent && !_old(p)).lastOrNull;
  }

  @override
  void ended(String paymentId, HostedPaymentState state) {
    final _Opened? p = _opened[paymentId];
    if (p == null || state == HostedPaymentState.pending) return;
    if (state != HostedPaymentState.cancelled) {
      _opened.remove(paymentId);
    } else if (p.payin) {
      // The request may still be on the customer's phone.
      return;
    } else {
      p.left = true;
    }
    _save();
  }

  /// The checks every payment passes before a gateway is called.
  Future<({HostedGateway g, HostedGatewaySettings s, int amount, String currency, Map<String, dynamic> customer, String reason, String lang})> _prepare(Map<String, dynamic> request) async {
    final HostedGateway? g = HostedGateways.of(request['gateway']?.toString());
    if (g == null) throw const HostedPaymentException('bad_gateway');
    final String? regionId = request['regionId']?.toString();
    final HostedGatewaySettings s = await _settingsFor(g, regionId);
    // RegionService.hostedGatewaySettings switched it off outside its country.
    if (s.enable != true) throw HostedPaymentException(regionId == null || regionId.isEmpty ? 'region_unknown' : 'gateway_not_in_region');
    final num? raw = request['amount'] is num ? request['amount'] as num : num.tryParse('${request['amount']}');
    if (raw == null || raw <= 0 || raw != raw.roundToDouble()) throw const HostedPaymentException('bad_amount');
    final String currency = '${request['currency'] ?? ''}'.toUpperCase();
    if (currency != currencyOf(g, s)) throw const HostedPaymentException('bad_currency');
    final Map<String, dynamic> customer = request['customer'] is Map ? Map<String, dynamic>.from(request['customer'] as Map) : {};
    final String reason = '${request['reason'] ?? 'Spideli ${(request['purpose'] as Map?)?['kind'] ?? ''}'}'.trim();
    return (g: g, s: s, amount: raw.round(), currency: currency, customer: customer, reason: reason, lang: request['lang'] == 'en' ? 'en' : 'fr');
  }

  /// The currency [g] charges: MyCoolPay's settings name it (#92: `currency`,
  /// XAF; EUR only on its payment page), the others their country's.
  static String currencyOf(HostedGateway g, HostedGatewaySettings s) {
    if (g.method != HostedGateways.myCoolPay) return g.currency;
    final String own = s.text('currency').toUpperCase();
    return own == 'XAF' || own == 'EUR' ? own : g.currency;
  }

  @override
  Future<HostedPaymentStart> start(Map<String, dynamic> request) async {
    final r = await _prepare(request);
    // PI-SPI has no page: the customer's alias (startPayin).
    if (r.g.method == HostedGateways.pispi) throw const HostedPaymentException('bad_gateway');
    final String returnUrl = returnUrlOf(r.s, r.g);
    final String intent = _intentOf(request, r.g, r.amount, r.currency);

    // The same purchase, opened before and its result not known.
    String? id;
    final _Opened? earlier = await _earlier(intent);
    if (earlier != null && earlier.url.isEmpty) {
      // Its answer was lost, no page was shown: sent again under the same id.
      id = earlier.id;
    } else if (earlier != null) {
      HostedPaymentState? s;
      try {
        s = await status(earlier.id);
      } on HostedPaymentException {
        // Not known: never paid again before it is, while its page can still be
        // paid. One the customer left unpaid had its answer.
        if (!earlier.left && TransactionGuard.now().difference(earlier.at) < pageLife) rethrow;
      }
      if (s == HostedPaymentState.paid) return HostedPaymentStart(paymentId: earlier.id, checkoutUrl: earlier.url, returnUrl: returnUrl, paid: true);
      if (s == HostedPaymentState.pending && !earlier.left && TransactionGuard.now().difference(earlier.at) < pageLife) {
        return HostedPaymentStart(paymentId: earlier.id, checkoutUrl: earlier.url, returnUrl: returnUrl);
      }
      await _forget(earlier.id);
    }

    bool again = id != null;
    while (true) {
      final String ref = id ?? _newId();
      final _Opened p = _Opened(r.g, r.s, '', r.amount, r.currency, ref, intent: intent, regionId: request['regionId']?.toString());
      // Known before it is sent: a lost answer is followed under the same id.
      await _remember(p);
      try {
        final ({String ref, String url}) opened = switch (r.g.method) {
          HostedGateways.myCoolPay => await _myCoolPayStart(r.s, ref, r.amount, r.currency, r.reason, r.lang, r.customer),
          HostedGateways.myPvit => await _pvitStart(r.s, ref, r.amount),
          _ => await _sebpayStart(r.s, r.g, ref, r.amount, r.currency, returnUrl, r.customer),
        };
        p.ref = opened.ref;
        p.url = opened.url;
        await _save();
        return HostedPaymentStart(paymentId: ref, checkoutUrl: opened.url, returnUrl: returnUrl);
      } on HostedPaymentException catch (e) {
        if (e.reason == 'gateway_unreachable') rethrow;
        await _forget(ref);
        // The id of a lost answer, refused (used already): its page was never
        // shown, so a new one takes its place.
        if (!again || e.reason != 'gateway_refused') rethrow;
        again = false;
        id = null;
      }
    }
  }

  @override
  Future<bool> payinMode(String method, String? regionId) async {
    // PI-SPI is always a request to the customer's alias (#92).
    if (method == HostedGateways.pispi) return true;
    if (method != HostedGateways.myCoolPay) return false;
    final HostedGateway? g = HostedGateways.of(method);
    if (g == null) return false;
    return (await _settingsFor(g, regionId)).text('paymentMode').toLowerCase() == 'payin';
  }

  @override
  Future<HostedPayinStart> startPayin(Map<String, dynamic> request) async {
    final r = await _prepare(request);
    if (r.g.method == HostedGateways.pispi) return _pispiStart(request, r.s, r.amount, r.reason, r.customer);
    if (r.g.method != HostedGateways.myCoolPay) throw const HostedPaymentException('bad_gateway');
    // Direct mobile money takes XAF only (#92).
    if (r.currency != 'XAF') throw const HostedPaymentException('bad_currency');
    final String? phone = cameroonPhone(r.customer['phone']?.toString());
    if (phone == null) throw const HostedPaymentException('bad_phone');
    final String intent = _intentOf(request, r.g, r.amount, r.currency, phone);
    final _Opened? earlier = await _earlier(intent);
    if (earlier != null) {
      final HostedPayinStart? going = await _goOn(earlier);
      if (going != null) return going;
    }
    // One whose answer was lost is asked again under its own id.
    final String id = earlier != null && earlier.lost && _opened.containsKey(earlier.id) ? earlier.id : _newId();
    final Map<String, dynamic> body = {
      'transaction_amount': r.amount,
      'transaction_currency': r.currency,
      'transaction_reason': r.reason.length > 255 ? r.reason.substring(0, 255) : r.reason,
      'app_transaction_ref': id,
      'customer_phone_number': phone,
      'customer_lang': r.lang,
      if ((r.customer['name'] ?? '').toString().isNotEmpty) 'customer_name': r.customer['name'].toString(),
      if ((r.customer['email'] ?? '').toString().isNotEmpty) 'customer_email': r.customer['email'].toString(),
    };
    final Uri url = Uri.parse('${_mcpBase(r.s)}/payin');
    // Known before it is sent: a request whose answer was lost may be on the
    // customer's phone, so it is followed like any other.
    final _Opened p = _Opened(r.g, r.s, id, r.amount, r.currency, id, intent: intent, regionId: request['regionId']?.toString(), payin: true);
    p.lost = true;
    await _remember(p);
    final json = await _sendQuiet(() => _client.post(url, headers: _json, body: jsonEncode(body)));
    if (json.notSent) {
      await _forget(id);
      throw const HostedPaymentException('gateway_unreachable');
    }
    final String ref = '${json.body?['transaction_ref'] ?? ''}';
    final String action = '${json.body?['action'] ?? ''}'.toUpperCase();
    if (json.unclear) return HostedPayinStart(paymentId: id, action: p.action);
    if (!json.ok || json.body?['status'] != 'success' || ref.isEmpty || (action != 'PENDING' && action != 'REQUIRE_OTP')) {
      await _forget(id);
      throw HostedPaymentException('gateway_refused', _message(json.body));
    }
    p
      ..lost = false
      ..ref = ref
      ..action = action
      ..ussd = json.body?['ussd']?.toString();
    await _save();
    return HostedPayinStart(paymentId: id, action: action, ussd: p.ussd);
  }

  /// An earlier request of the same purchase that can still be paid (or was):
  /// the customer goes on with it, no second one is sent. Null when it is over.
  Future<HostedPayinStart?> _goOn(_Opened p) async {
    HostedPaymentState? s;
    try {
      s = await status(p.id);
    } on HostedPaymentException {
      // Not known.
    }
    final bool fresh = TransactionGuard.now().difference(p.at) < payinLife;
    final DateTime? until = p.until;
    final bool over = until != null && TransactionGuard.now().isAfter(until.add(const Duration(seconds: 30)));
    final bool open = switch (s) {
      HostedPaymentState.paid => true,
      HostedPaymentState.pending => fresh && !over,
      // MyCoolPay may not know our id of a request it never answered.
      null => !p.lost || fresh,
      _ => false,
    };
    if (open) return HostedPayinStart(paymentId: p.id, action: p.action, ussd: p.ussd);
    if (s != null) await _forget(p.id);
    return null;
  }

  @override
  Future<HostedPayinStart> authorizePayin(String paymentId, String code) async {
    final _Opened p = await _known(paymentId);
    final String c = code.trim();
    if (c.isEmpty) throw const HostedPaymentException('bad_code');
    final json = await _send(() => _client.post(Uri.parse('${_mcpBase(p.settings)}/payin/authorize'), headers: _json, body: jsonEncode({'transaction_ref': p.ref, 'code': c})));
    final String action = '${json.body?['action'] ?? ''}'.toUpperCase();
    if (!json.ok || json.body?['status'] != 'success' || action != 'PENDING') throw HostedPaymentException('gateway_refused', _message(json.body));
    p
      ..action = action
      ..ussd = json.body?['ussd']?.toString();
    await _save();
    return HostedPayinStart(paymentId: paymentId, action: action, ussd: p.ussd);
  }

  /// An open payment, with its gateway's settings.
  Future<_Opened> _known(String paymentId) async {
    await _load();
    final _Opened? p = _opened[paymentId];
    if (p == null) throw const HostedPaymentException('payment_not_found');
    if (p.isLoaded) return p;
    try {
      p.settings = await _settingsFor(p.gateway, p.regionId);
    } catch (e) {
      throw HostedPaymentException('gateway_unreachable', '${e.runtimeType}');
    }
    return p;
  }

  @override
  Future<HostedPaymentState> status(String paymentId, {bool abandon = false}) async {
    final _Opened p = await _known(paymentId);
    if (p.settled != null) return p.settled!;
    final ({HostedPaymentState state, num? amount, String? currency}) r = switch (p.gateway.method) {
      HostedGateways.myCoolPay => await _myCoolPayStatus(p),
      HostedGateways.myPvit => await _pvitStatus(p),
      HostedGateways.pispi => await _pispiStatus(p),
      _ => await _sebpayStatus(p),
    };
    HostedPaymentState state = r.state;
    if (state == HostedPaymentState.paid) {
      // Paid for less, or in another currency, is not paid.
      if (r.amount == null || r.amount! + 1e-9 < p.amount) state = HostedPaymentState.mismatch;
      if (r.currency != null && r.currency!.toUpperCase() != p.currency) state = HostedPaymentState.mismatch;
    }
    if (state == HostedPaymentState.paid || state == HostedPaymentState.mismatch) {
      p.settled = state;
      await _save();
    }
    return state;
  }

  /// MyCoolPay's return pages on the website (#92): its success, cancel
  /// and failure links all start with it.
  static const String myCoolPayReturn = 'https://spideli.com/mycoolpay/return/';

  /// The page the gateway sends the payer back to: the settings' own
  /// `returnUrl`, else Spideli's (the same one set in the providers' dashboards).
  /// For MyCoolPay, the folder of its success / cancel / failure links (#92):
  /// the checkout screen stops at any of them.
  static String returnUrlOf(HostedGatewaySettings s, [HostedGateway? g]) {
    final String own = s.text('returnUrl');
    if (own.isNotEmpty) return own;
    // Sebpay (#92): the website's return page of the country's account.
    if (g?.method == HostedGateways.sebpayCm) return sebpayCmReturn;
    if (g?.method == HostedGateways.sebpayGn) return sebpayGnReturn;
    final String? fallback = switch (g?.method) {
      HostedGateways.myCoolPay => myCoolPayReturn,
      HostedGateways.myPvit => myPvitReturn,
      _ => null,
    };
    if (fallback != null) {
      final String success = s.text('successUrl');
      final int at = success.indexOf('/return/');
      return at > 0 ? success.substring(0, at + '/return/'.length) : fallback;
    }
    return 'https://spideli.com/admin/payment/hosted-return';
  }

  /// MyPVIT's return pages on the website (#92): its success and failure
  /// links (registered in PVit's Urls menu) start with it.
  static const String myPvitReturn = 'https://spideli.com/mypvit/return/';

  /// The website's confirmed status of a MyPVIT payment by our reference
  /// (#92 section 4b): `{reference, status, amount, verified}`, from the
  /// record its server keeps after PVit's callback and status check.
  static const String myPvitStatus = 'https://spideli.com/mypvit/status/';

  /// Sebpay's return pages on the website (#92), one per country's account.
  static const String sebpayCmReturn = 'https://spideli.com/sebpay/cm/return';
  static const String sebpayGnReturn = 'https://spideli.com/sebpay/gn/return';

  // ------------------------------------------------------------- MyCoolPay

  String _mcpBase(HostedGatewaySettings s) {
    final String key = s.text('publicKey');
    if (key.isEmpty) throw const HostedPaymentException('gateway_not_configured');
    return 'https://my-coolpay.com/api/${Uri.encodeComponent(key)}';
  }

  /// A Cameroon mobile number as My-CoolPay takes it (9 digits, 6...).
  static String? cameroonPhone(String? phone) {
    final RegExpMatch? m = RegExp(r'^(?:(?:\+|00)?237)?(6[5789]\d{7})$').firstMatch((phone ?? '').replaceAll(RegExp(r'[^\d+]'), ''));
    return m?.group(1);
  }

  Future<({String ref, String url})> _myCoolPayStart(HostedGatewaySettings s, String id, int amount, String currency, String reason, String lang, Map<String, dynamic> customer) async {
    final String? phone = cameroonPhone(customer['phone']?.toString());
    final Map<String, dynamic> body = {
      'transaction_amount': amount,
      'transaction_currency': currency,
      'transaction_reason': reason.length > 255 ? reason.substring(0, 255) : reason,
      'app_transaction_ref': id,
      'customer_lang': lang,
      if ((customer['name'] ?? '').toString().isNotEmpty) 'customer_name': customer['name'].toString(),
      if ((customer['email'] ?? '').toString().isNotEmpty) 'customer_email': customer['email'].toString(),
      'customer_phone_number': ?phone,
    };
    final json = await _send(() => _client.post(Uri.parse('${_mcpBase(s)}/paylink?pid=$id'), headers: _json, body: jsonEncode(body)));
    final String ref = '${json.body?['transaction_ref'] ?? ''}';
    final String url = '${json.body?['payment_url'] ?? ''}';
    if (!json.ok || json.body?['status'] != 'success' || ref.isEmpty || url.isEmpty) throw HostedPaymentException('gateway_refused', _message(json.body));
    return (ref: ref, url: url);
  }

  Future<({HostedPaymentState state, num? amount, String? currency})> _myCoolPayStatus(_Opened p) async {
    final json = await _send(() => _client.get(Uri.parse('${_mcpBase(p.settings)}/checkStatus/${Uri.encodeComponent(p.ref)}'), headers: {'Accept': 'application/json'}));
    if (!json.ok || json.body == null) throw HostedPaymentException('gateway_unreachable', _message(json.body));
    final String word = '${json.body!['transaction_status'] ?? 'PENDING'}'.toUpperCase();
    HostedPaymentState state = switch (word) {
      'SUCCESS' => HostedPaymentState.paid,
      'FAILED' => HostedPaymentState.failed,
      'CANCELED' || 'CANCELLED' => HostedPaymentState.cancelled,
      _ => HostedPaymentState.pending,
    };
    // Paid, but for another payment than this one: not this payment (#92).
    final String appRef = '${json.body!['app_transaction_ref'] ?? ''}';
    if (state == HostedPaymentState.paid && appRef.isNotEmpty && appRef != p.id) state = HostedPaymentState.mismatch;
    return (state: state, amount: _num(json.body!['transaction_amount']), currency: json.body!['transaction_currency']?.toString());
  }

  // ----------------------------------------------------------------- MyPVIT

  String _pvitCode(HostedGatewaySettings s, String key) {
    final String v = s.text(key);
    if (v.isEmpty) throw const HostedPaymentException('gateway_not_configured');
    return Uri.encodeComponent(v);
  }

  String _pvitBase(HostedGatewaySettings s) {
    final String own = s.text('baseUrl');
    return (own.isNotEmpty ? own : 'https://api.mypvit.pro').replaceAll(RegExp(r'/+$'), '');
  }

  /// A secret key for the account, renewed when it runs out (or when [stale] was refused).
  Future<String> _pvitSecret(HostedGatewaySettings s, {String? stale}) async {
    final String account = s.text('accountCode');
    final String password = s.text('password');
    if (account.isEmpty || password.isEmpty) throw const HostedPaymentException('gateway_not_configured');
    final cached = _pvitSecrets[account];
    if (cached != null && cached.secret != stale && cached.until.isAfter(DateTime.now().add(const Duration(minutes: 1)))) return cached.secret;
    final Uri url = Uri.parse('${_pvitBase(s)}/v2/${_pvitCode(s, 'secretCode')}/renew-secret');
    final Map<String, String> form = {'operationAccountCode': account, 'password': password};
    var json = await _send(() => _client.post(url, headers: {'Content-Type': 'application/x-www-form-urlencoded', 'Accept': 'application/json'}, body: form));
    if (!json.ok || '${json.body?['secret'] ?? ''}'.isEmpty) {
      // The OpenAPI spec puts the same two fields in the query string.
      json = await _send(() => _client.post(url.replace(queryParameters: form), headers: {'Accept': 'application/json'}));
    }
    final String secret = '${json.body?['secret'] ?? ''}';
    if (!json.ok || secret.isEmpty) throw HostedPaymentException('gateway_not_configured', _message(json.body));
    final int seconds = (_num(json.body?['expires_in']) ?? 3600).toInt();
    _pvitSecrets[account] = (secret: secret, until: DateTime.now().add(Duration(seconds: math.max(120, seconds - 60))));
    return secret;
  }

  /// [send] with the secret; renewed once when PVit refuses it.
  Future<_Json> _withPvitSecret(HostedGatewaySettings s, Future<http.Response> Function(String secret) send) async {
    final String first = await _pvitSecret(s);
    final _Json r = await _send(() => send(first));
    if (r.status != 401 && r.status != 403) return r;
    return _send(() async => send(await _pvitSecret(s, stale: first)));
  }

  Future<({String ref, String url})> _pvitStart(HostedGatewaySettings s, String id, int amount) async {
    final Map<String, dynamic> body = {
      'amount': amount,
      'reference': id,
      'service': s.text('service').isNotEmpty ? s.text('service') : 'WEB',
      'transaction_type': 'PAYMENT',
      'owner_charge': s.text('ownerCharge') == 'CUSTOMER' ? 'CUSTOMER' : 'MERCHANT',
      // Who pays the operator's fees (#92: `operatorOwnerCharge`).
      'operator_owner_charge': s.text('operatorOwnerCharge') == 'CUSTOMER' ? 'CUSTOMER' : 'MERCHANT',
      'merchant_operation_account_code': s.text('accountCode'),
      'success_redirection_url_code': s.text('successRedirectCode'),
      'failed_redirection_url_code': s.text('failedRedirectCode'),
      if (s.text('callbackCode').isNotEmpty) 'callback_url_code': s.text('callbackCode'),
      'product': 'Spideli',
    };
    final Uri url = Uri.parse('${_pvitBase(s)}/${_pvitCode(s, 'linkCode')}/link');
    final json = await _withPvitSecret(s, (secret) => _client.post(url, headers: {..._json, 'X-Secret': secret, 'X-Callback-MediaType': 'application/json'}, body: jsonEncode(body)));
    final String page = '${json.body?['url'] ?? ''}';
    final String ref = '${json.body?['reference_id'] ?? json.body?['transactionId'] ?? RegExp(r'/([A-Za-z0-9_-]{4,})/?(?:[?#].*)?$').firstMatch(page)?.group(1) ?? ''}';
    if (!json.ok || page.isEmpty || ref.isEmpty) throw HostedPaymentException('gateway_refused', _message(json.body));
    return (ref: ref, url: page);
  }

  /// MyPVIT's status (#92 section 4b): the website's, verified by its server
  /// (PVit's callback then its status API), by our reference. Paid only when
  /// verified; a failure it confirmed is failed; anything else is still open.
  /// Only when the website cannot be reached does the app ask PVit itself.
  Future<({HostedPaymentState state, num? amount, String? currency})> _pvitStatus(_Opened p) async {
    final _Json site = await _sendQuiet(() => _client.get(Uri.parse('$myPvitStatus${Uri.encodeComponent(p.id)}'), headers: const {'Accept': 'application/json'}));
    if (site.ok && site.body != null && '${site.body!['reference'] ?? p.id}' == p.id) {
      final String word = '${site.body!['status'] ?? ''}'.toUpperCase();
      final bool verified = site.body!['verified'] == true;
      final HostedPaymentState state = !verified
          ? HostedPaymentState.pending
          : switch (word) {
              'SUCCESS' || 'PAID' || 'APPROVED' => HostedPaymentState.paid,
              'FAILED' || 'CANCELLED' || 'CANCELED' || 'REJECTED' => HostedPaymentState.failed,
              _ => HostedPaymentState.pending,
            };
      return (state: state, amount: _num(site.body!['amount']), currency: 'XAF');
    }
    return _pvitStatusDirect(p);
  }

  /// PVit's own status API, with the secret: when the website is unreachable.
  Future<({HostedPaymentState state, num? amount, String? currency})> _pvitStatusDirect(_Opened p) async {
    final HostedGatewaySettings s = p.settings;
    final Uri url = Uri.parse('${_pvitBase(s)}/${_pvitCode(s, 'statusCode')}/status')
        .replace(queryParameters: {'transactionId': p.ref, 'accountOperationCode': s.text('accountCode'), 'transactionOperation': 'PAYMENT'});
    final json = await _withPvitSecret(s, (secret) => _client.get(url, headers: {'X-Secret': secret, 'Accept': 'application/json'}));
    // Not found yet: the customer has not paid.
    if (json.status == 404) return (state: HostedPaymentState.pending, amount: null, currency: null);
    if (!json.ok || json.body == null) throw HostedPaymentException('gateway_unreachable', _message(json.body));
    final String word = '${json.body!['status'] ?? 'PENDING'}'.toUpperCase();
    HostedPaymentState state = switch (word) {
      'SUCCESS' => HostedPaymentState.paid,
      // PVit reports a cancellation as FAILED; AMBIGUOUS stays open.
      'FAILED' => HostedPaymentState.failed,
      _ => HostedPaymentState.pending,
    };
    // Paid, but for another reference than this payment's: not this payment (#92).
    final String reference = '${json.body!['merchantReferenceId'] ?? json.body!['merchant_reference_id'] ?? json.body!['reference'] ?? ''}';
    if (state == HostedPaymentState.paid && reference.isNotEmpty && reference != p.id) state = HostedPaymentState.mismatch;
    return (state: state, amount: _num(json.body!['amount']), currency: 'XAF');
  }

  // ----------------------------------------------------------------- Sebpay

  ({String base, Map<String, String> headers}) _sebpay(HostedGatewaySettings s) {
    final String pk = s.text('publicKey');
    final String sk = s.text('secretKey');
    if (pk.isEmpty || sk.isEmpty) throw const HostedPaymentException('gateway_not_configured');
    final String own = s.text('baseUrl');
    // The keys say which host they are for (#92: pk_test_ sandbox, pk_live_
    // live; the admin refuses a key that does not match its switch).
    final bool sandbox = pk.startsWith('pk_test_') || (!pk.startsWith('pk_live_') && s.isSandbox == true);
    final String base = (own.isNotEmpty ? own : (sandbox ? _sandboxSebpay : _liveSebpay)).replaceAll(RegExp(r'/+$'), '');
    return (base: base, headers: {..._json, 'X-Public-Key': pk, 'X-Secret-Key': sk});
  }

  /// An international number without the + (a local number gets the country's code).
  static String? internationalPhone(String? phone, String callingCode) {
    final String raw = (phone ?? '').trim();
    String digits = raw.replaceAll(RegExp(r'[^\d]'), '');
    final bool international = raw.startsWith('+') || digits.startsWith('00');
    digits = digits.replaceFirst(RegExp(r'^00'), '');
    if (!international && !digits.startsWith(callingCode) && digits.length >= 8 && digits.length <= 9) digits = '$callingCode$digits';
    return digits.length >= 10 && digits.length <= 15 ? digits : null;
  }

  Future<({String ref, String url})> _sebpayStart(HostedGatewaySettings s, HostedGateway g, String id, int amount, String currency, String returnUrl, Map<String, dynamic> customer) async {
    final api = _sebpay(s);
    final String? phone = internationalPhone(customer['phone']?.toString(), g.country == 'GN' ? '224' : '237');
    final Map<String, dynamic> body = {
      'amount': amount,
      'currency': currency,
      // Sebpay adds ?checkout_session_id=; the website's page reads it.
      'redirect_url': returnUrl,
      'external_reference': id,
      if (s.text('callbackUrl').isNotEmpty) 'callback_url': s.text('callbackUrl'),
      'metadata': {'paymentId': id},
      if ((customer['name'] ?? '').toString().isNotEmpty) 'customer_name': customer['name'].toString(),
      if ((customer['email'] ?? '').toString().isNotEmpty) 'customer_email': customer['email'].toString(),
      'customer_phone': ?phone,
    };
    final json = await _send(() => _client.post(Uri.parse('${api.base}/checkout/sessions'), headers: api.headers, body: jsonEncode(body)));
    final Map? data = json.body?['data'] is Map ? json.body!['data'] as Map : null;
    final String ref = '${data?['id'] ?? ''}';
    final String url = '${data?['checkout_url'] ?? ''}';
    if (!json.ok || json.body?['success'] != true || ref.isEmpty || url.isEmpty) throw HostedPaymentException('gateway_refused', _message(json.body));
    return (ref: ref, url: url);
  }

  Future<({HostedPaymentState state, num? amount, String? currency})> _sebpayStatus(_Opened p) async {
    final api = _sebpay(p.settings);
    final json = await _send(() => _client.get(Uri.parse('${api.base}/checkout/sessions/${Uri.encodeComponent(p.ref)}'), headers: api.headers));
    final Map? data = json.body?['data'] is Map ? json.body!['data'] as Map : null;
    if (!json.ok || json.body?['success'] != true || data == null) throw HostedPaymentException('gateway_unreachable', _message(json.body));
    final String session = '${data['status'] ?? ''}'.toLowerCase();
    final String transaction = '${data['transaction_status'] ?? ''}'.toLowerCase();
    final HostedPaymentState state = transaction == 'approved'
        ? HostedPaymentState.paid
        : switch (session) {
            'expired' => HostedPaymentState.expired,
            'canceled' || 'cancelled' => HostedPaymentState.cancelled,
            // Completed and rejected is not paid; open (a rejected try does not close it) is still open.
            'completed' => transaction == 'rejected' ? HostedPaymentState.failed : HostedPaymentState.pending,
            _ => HostedPaymentState.pending,
          };
    return (state: state, amount: _num(data['amount']), currency: data['currency']?.toString());
  }

  // ----------------------------------------------------------------- PI-SPI

  /// A PI-SPI alias (SHID): the customer's 36-character payment address.
  static String? pispiAlias(String? alias) {
    final String a = (alias ?? '').trim().toLowerCase();
    return RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$').hasMatch(a) ? a : null;
  }

  /// How long the customer has to accept (#92: under 3 minutes; the website
  /// gives 150 seconds).
  static const Duration pispiDeadline = Duration(seconds: 150);

  /// The API Business URL and its headers with a fresh token: the BCEAO
  /// sandbox only (the client's choice of 17 Nov 2026: production needs the
  /// mTLS certificate, which only a server may hold).
  Future<({String base, Map<String, String> headers})> _pispi(HostedGatewaySettings s, {bool renew = false}) async {
    if (s.isSandbox != true) throw const HostedPaymentException('gateway_not_configured');
    final String api = s.text('apiUrl').replaceAll(RegExp(r'/+$'), '');
    final String tokenUrl = s.text('tokenUrl');
    final String id = s.text('clientId');
    final String secret = s.text('clientSecret');
    final String apiKey = s.text('apiKey');
    if (api.isEmpty || tokenUrl.isEmpty || id.isEmpty || secret.isEmpty || apiKey.isEmpty || s.text('payeAlias').isEmpty) {
      throw const HostedPaymentException('gateway_not_configured');
    }
    if (renew) _pispiTokens.remove(id);
    final cached = _pispiTokens[id];
    String token;
    if (cached != null && cached.until.isAfter(DateTime.now())) {
      token = cached.token;
    } else {
      final json = await _send(() => _client.post(
            Uri.parse(tokenUrl),
            headers: const {'Content-Type': 'application/x-www-form-urlencoded', 'Accept': 'application/json'},
            body: {'grant_type': 'client_credentials', 'client_id': id, 'client_secret': secret, 'scope': 'piz/demande_paiement.write piz/demande_paiement.read'},
          ));
      token = '${json.body?['access_token'] ?? ''}';
      if (!json.ok || token.isEmpty) throw HostedPaymentException('gateway_refused', _message(json.body));
      final num life = _num(json.body?['expires_in']) ?? 3600;
      // Renewed a minute early: never sent as it runs out.
      _pispiTokens[id] = (token: token, until: DateTime.now().add(Duration(seconds: math.max(0, life.toInt() - 60))));
    }
    return (base: api, headers: {..._json, 'Authorization': 'Bearer $token', 'x-api-key': apiKey});
  }

  /// A payment request (#92, e-commerce category 521) to the customer's
  /// alias: `ENVOYE` waits for them to accept in their bank app; `REJETE` at
  /// once is a wrong alias (BE23) or a request id used twice (DU03).
  Future<HostedPayinStart> _pispiStart(Map<String, dynamic> request, HostedGatewaySettings s, int amount, String reason, Map<String, dynamic> customer) async {
    final String? alias = pispiAlias(customer['alias']?.toString());
    if (alias == null) throw const HostedPaymentException('bad_alias');
    final HostedGateway g = HostedGateways.of(HostedGateways.pispi)!;
    Future<_Json> send(Map<String, dynamic> body, {bool renew = false}) async {
      final api = await _pispi(s, renew: renew);
      return _sendQuiet(() => _client.post(Uri.parse('${api.base}/demandes-paiements'), headers: api.headers, body: jsonEncode(body)));
    }

    await _pispi(s);
    final String intent = _intentOf(request, g, amount, g.currency, alias);
    final _Opened? earlier = await _earlier(intent);
    if (earlier != null) {
      final HostedPayinStart? going = await _goOn(earlier);
      if (going != null) return going;
    }
    final String id = _newId();
    final DateTime deadline = DateTime.now().toUtc().add(pispiDeadline);
    final Map<String, dynamic> body = {
      'txId': id,
      'confirmation': false,
      'categorie': '521',
      'payeurAlias': alias,
      'payeAlias': s.text('payeAlias'),
      'montant': amount,
      'dateLimitePaiement': deadline.toIso8601String(),
      'motif': reason.length > 140 ? reason.substring(0, 140) : reason,
      if (s.text('logoUrl').isNotEmpty) 'logoUrl': s.text('logoUrl'),
    };
    // Known before it is sent: a request that reached PI-SPI but whose answer
    // was lost (timeout, dropped connection, unreadable reply) can still be
    // accepted in the bank app, so it is followed like any other, never sent
    // again under another id.
    await _remember(_Opened(g, s, id, amount, g.currency, id, intent: intent, regionId: request['regionId']?.toString(), payin: true, until: deadline));
    _Json json = await send(body);
    // A token refused before its time: the request was not taken, so it is
    // sent once more, under the same id, with a new token.
    if (json.status == 401) json = await send(body, renew: true);
    final String statut = '${json.body?['statut'] ?? ''}'.toUpperCase();
    final String why = '${json.body?['statutRaison'] ?? json.body?['codeRaison'] ?? json.body?['raison'] ?? ''}'.toUpperCase();
    // ENVOYE, or no clear answer (unreachable, a server error, a reply that
    // is not a refusal): followed by its status.
    if (statut == 'ENVOYE' || (json.status == 0 && !json.notSent) || json.status >= 500 || (json.ok && statut != 'REJETE')) {
      return HostedPayinStart(paymentId: id, action: 'PENDING');
    }
    // A clear refusal: nothing to follow.
    await _forget(id);
    if (json.notSent) throw const HostedPaymentException('gateway_unreachable');
    if (statut == 'REJETE' && why == 'BE23') throw const HostedPaymentException('alias_not_found');
    throw HostedPaymentException('gateway_refused', why.isNotEmpty ? why : _message(json.body));
  }

  /// Only `IRREVOCABLE` is paid (#92), for at least the amount; `REJETE` is
  /// refused or expired; `ENVOYE` still waits for the customer.
  Future<({HostedPaymentState state, num? amount, String? currency})> _pispiStatus(_Opened p) async {
    Future<_Json> read({bool renew = false}) async {
      final api = await _pispi(p.settings, renew: renew);
      return _send(() => _client.get(Uri.parse('${api.base}/demandes-paiements/${Uri.encodeComponent(p.ref)}'), headers: api.headers));
    }

    _Json json = await read();
    // A token refused before its time: renewed once.
    if (json.status == 401) json = await read(renew: true);
    if (json.status == 404) {
      // Never created (the request was lost on its way) once its deadline is
      // well past; before, it may still be on its way.
      final DateTime? until = p.until;
      final bool over = until != null && DateTime.now().toUtc().isAfter(until.add(const Duration(seconds: 30)));
      return (state: over ? HostedPaymentState.failed : HostedPaymentState.pending, amount: null, currency: null);
    }
    if (!json.ok || json.body == null) throw HostedPaymentException('gateway_unreachable', _message(json.body));
    final String statut = '${json.body!['statut'] ?? ''}'.toUpperCase();
    final HostedPaymentState state = switch (statut) {
      'IRREVOCABLE' => HostedPaymentState.paid,
      'REJETE' => HostedPaymentState.failed,
      _ => HostedPaymentState.pending,
    };
    return (state: state, amount: _num(json.body!['montant']), currency: 'XOF');
  }

  // ---------------------------------------------------------------- helpers

  static const Map<String, String> _json = {'Content-Type': 'application/json', 'Accept': 'application/json'};

  Future<_Json> _send(Future<http.Response> Function() call) async {
    try {
      final http.Response res = await call().timeout(_timeout);
      Map<String, dynamic>? body;
      try {
        final Object? v = jsonDecode(res.body);
        if (v is Map) body = Map<String, dynamic>.from(v);
      } catch (_) {}
      return _Json(res.statusCode, body);
    } on HostedPaymentException {
      rethrow;
    } catch (e) {
      throw HostedPaymentException('gateway_unreachable', _neverLeft(e) ? _notSent : '${e.runtimeType}');
    }
  }

  static const String _notSent = 'not_sent';

  /// No connection was made: the request never left the phone.
  static bool _neverLeft(Object e) =>
      e is SocketException && const ['Failed host lookup', 'Connection failed', 'Connection refused'].any(e.message.startsWith);

  /// [_send] that never throws: unreachable reads as status 0.
  Future<_Json> _sendQuiet(Future<http.Response> Function() call) async {
    try {
      return await _send(call);
    } on HostedPaymentException catch (e) {
      return _Json(0, null, notSent: e.detail == _notSent);
    }
  }

  static num? _num(Object? v) => v is num ? v : num.tryParse('${v ?? ''}');

  static String? _message(Map<String, dynamic>? body) => (body?['message'] ?? body?['error'])?.toString();
}

class _Opened {
  final HostedGateway gateway;

  /// The gateway's settings (the keys): never kept on the device.
  HostedGatewaySettings? _settings;
  String ref;
  final int amount;
  final String currency;

  /// The app's own reference (`app_transaction_ref`).
  final String id;

  /// The wanted payment it is an attempt of.
  final String intent;
  final String? regionId;

  /// Direct mobile money or PI-SPI: a request on the customer's phone, no page.
  final bool payin;

  /// When a PI-SPI request stops being payable.
  final DateTime? until;
  final DateTime at;

  /// The checkout page; empty until the gateway answered.
  String url = '';
  String action = 'PENDING';
  String? ussd;

  /// The answer to the request never came.
  bool lost = false;

  /// The customer left its page unpaid.
  bool left = false;
  HostedPaymentState? settled;

  _Opened(this.gateway, this._settings, this.ref, this.amount, this.currency, this.id, {required this.intent, this.regionId, this.payin = false, this.until, DateTime? at})
      : at = at ?? TransactionGuard.now();

  bool get isLoaded => _settings != null;

  HostedGatewaySettings get settings => _settings!;

  set settings(HostedGatewaySettings s) => _settings = s;

  Map<String, dynamic> toJson() => {
        'gateway': gateway.method,
        'id': id,
        'ref': ref,
        'amount': amount,
        'currency': currency,
        'intent': intent,
        'regionId': ?regionId,
        'at': at.millisecondsSinceEpoch,
        'until': ?until?.millisecondsSinceEpoch,
        if (payin) 'payin': true,
        if (url.isNotEmpty) 'url': url,
        'action': action,
        'ussd': ?ussd,
        if (lost) 'lost': true,
        if (left) 'left': true,
        'settled': ?settled?.name,
      };

  static _Opened? fromJson(Object? v) {
    if (v is! Map) return null;
    final HostedGateway? g = HostedGateways.of(v['gateway']?.toString());
    final Object? at = v['at'];
    final Object? until = v['until'];
    final Object? amount = v['amount'];
    if (g == null || v['id'] is! String || at is! int || amount is! int) return null;
    return _Opened(
      g,
      null,
      '${v['ref'] ?? ''}',
      amount,
      '${v['currency'] ?? ''}',
      v['id'] as String,
      intent: '${v['intent'] ?? ''}',
      regionId: v['regionId']?.toString(),
      payin: v['payin'] == true,
      until: until is int ? DateTime.fromMillisecondsSinceEpoch(until, isUtc: true) : null,
      at: DateTime.fromMillisecondsSinceEpoch(at),
    )
      ..url = '${v['url'] ?? ''}'
      ..action = '${v['action'] ?? 'PENDING'}'
      ..ussd = v['ussd']?.toString()
      ..lost = v['lost'] == true
      ..left = v['left'] == true
      ..settled = v['settled'] == null ? null : HostedPaymentState.of(v['settled']);
  }
}

class _Json {
  final int status;
  final Map<String, dynamic>? body;

  /// The request never left the phone.
  final bool notSent;

  _Json(this.status, this.body, {this.notSent = false});

  bool get ok => status >= 200 && status < 300;

  /// No answer that says whether the request was taken.
  bool get unclear => !notSent && (status == 0 || body == null || (status >= 500 && body?['status'] != 'error')) && !(status >= 400 && status < 500);
}
