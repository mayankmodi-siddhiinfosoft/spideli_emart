// Spec F27 §5, a gateway's page opened inside the app. The same file in the
// customer, driver, store and provider apps (only this app's import differs).
import 'dart:async';

import 'package:spideliprovider/utils/maintenance_mode.dart';
import 'package:spideliprovider/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// What a gateway says about a payment.
enum PaymentAnswer {
  paid,

  /// It will not be paid any more (failed, cancelled, expired).
  notPaid,

  /// Nothing was paid yet, the payment can still be made.
  open,

  /// No answer, or the payment is under way.
  unknown,
}

/// A payment page: its web view, the panel when the page cannot be loaded
/// ("Try again" loads the same address), and how it ends.
///
/// It pops with true (paid), false (not paid) or null: not known, it may have
/// gone through. Null is never "failed": its caller says
/// [TransactionGuard.unconfirmedMessage].
mixin PaymentPage<T extends StatefulWidget> on State<T> {
  /// A page that has not loaded after this gets the panel.
  static const Duration loadLimit = Duration(seconds: 60);

  /// How long a page asks for the payment's state, and one question of it.
  static const Duration pollLimit = Duration(minutes: 10);
  static const Duration askLimit = Duration(seconds: 20);

  /// How long the state is asked for once the customer is back from the gateway.
  static const Duration confirmLimit = Duration(seconds: 90);

  /// Off in widget tests (no platform web view there).
  @visibleForTesting
  static bool webViews = true;

  WebViewController? _web;

  /// The main page's address: the one loading, or the one shown.
  Uri? _address;

  /// The address that failed: the page that "finishes" there is its error page.
  Uri? _failedAt;

  /// A server error answered for an address not started yet (Android tells
  /// the error before the start).
  Uri? _errorAt;

  bool _loading = true;
  bool _retrying = false;
  bool _pageFailed = false;

  /// A main page is on its way.
  bool _navigating = false;

  /// The customer may have reached the gateway: a page was shown, or left.
  bool _reached = false;
  bool _leaving = false;
  bool _confirming = false;
  bool _closed = false;
  bool _asking = false;
  Timer? _loadTimer;
  Timer? _pollTimer;
  Timer? _pollEnd;

  bool get webView => webViews;

  bool get pageFailed => _pageFailed;

  /// The page ended, or is ending.
  bool get closed => _closed;

  @visibleForTesting
  Uri? get address => _address;

  // ------------------------------------------------------- given by the page

  /// The page's first load.
  Future<void> loadPage(WebViewController web);

  /// What the page may open; where the gateway's answer is read.
  NavigationDecision onNavigation(String url) => NavigationDecision.navigate;

  /// Whether [address] can only be loaded again by [loadPage] (a page posted to).
  bool reloadsFromStart(Uri address) => false;

  /// The payment's state at the gateway, for a page that can ask for it.
  Future<PaymentAnswer>? askGateway() => null;

  /// What the `status` of a return address says (Mercado Pago, Flutterwave);
  /// [silent] when it has none.
  static bool? returnStatus(Uri? uri, {required bool silent}) => switch (uri?.queryParameters['status']?.toLowerCase()) {
        null => silent,
        'successful' || 'success' || 'completed' || 'approved' => true,
        // Not known yet: it can still be paid.
        'pending' || 'in_process' || 'processing' || 'authorized' => null,
        _ => false,
      };

  // ------------------------------------------------------------------ the page

  void openPage({bool clearCache = false}) {
    if (!webView) {
      _loading = false;
      return;
    }
    final web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0x00000000))
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (r) => navigationRequest(r.url, isMainFrame: r.isMainFrame),
        onPageStarted: pageStarted,
        onPageFinished: pageFinished,
        onWebResourceError: (e) {
          // Only the page, never one of its images or scripts.
          if (e.isForMainFrame != false) loadError(url: e.url, code: e.errorCode, type: e.errorType);
        },
        onHttpError: (e) => httpError(e.response?.statusCode ?? 0, e.request?.uri),
      ));
    if (clearCache) web.clearCache();
    _web = web;
    _load(null);
  }

  /// Loads [address], or the page's start.
  void _load(Uri? address) {
    _failedAt = null;
    _errorAt = null;
    _navigating = true;
    _loadTimer?.cancel();
    _loadTimer = Timer(loadLimit, () {
      if (!mounted || _closed || !(_loading || _retrying)) return;
      // It may still load: it then shows ([pageFinished]).
      setState(() {
        _loading = false;
        _retrying = false;
        _pageFailed = true;
      });
    });
    final web = _web;
    if (web == null) return;
    Future<void>.sync(() => address == null ? loadPage(web) : web.loadRequest(address)).catchError((Object e) {
      debugPrint('payment page: ${e.runtimeType}');
      _fail(address);
    });
  }

  static bool _isWeb(Uri? u) => u != null && (u.scheme == 'http' || u.scheme == 'https');

  static bool _same(Uri? a, Uri? b) {
    if (a == null || b == null) return false;
    Uri plain(Uri u) => u.replace(path: u.path.isEmpty ? '/' : u.path).removeFragment();
    return plain(a) == plain(b);
  }

  void _goingTo(String url) {
    final Uri? uri = Uri.tryParse(url);
    if (!_isWeb(uri)) return;
    _navigating = true;
    if (_address != null && !_same(uri, _address)) _reached = true;
    if (_failedAt != null && !_same(uri, _failedAt)) _failedAt = null;
    _address = uri;
  }

  /// A navigation the page (or a redirect) asks for.
  NavigationDecision navigationRequest(String url, {required bool isMainFrame}) {
    if (_closed) return NavigationDecision.prevent;
    final NavigationDecision decision = onNavigation(url);
    if (decision == NavigationDecision.navigate && isMainFrame) _goingTo(url);
    return decision;
  }

  void pageStarted(String url) {
    _goingTo(url);
    if (_errorAt != null && _same(Uri.tryParse(url), _errorAt)) _fail(_errorAt);
  }

  void pageFinished(String url) {
    if (!mounted || _closed) return;
    _navigating = false;
    setState(() {
      _loading = false;
      if (_failedAt != null) return;
      _loadTimer?.cancel();
      _pageFailed = false;
      _retrying = false;
      _reached = true;
    });
  }

  /// The page could not be loaded. A load only replaced or stopped (iOS
  /// -999 and 102), or a link to another app, is no such error.
  void loadError({String? url, int code = 0, WebResourceErrorType? type}) {
    if (code == -999 || code == 102 || code == -1002 || type == WebResourceErrorType.unsupportedScheme) return;
    final Uri? at = Uri.tryParse(url ?? '');
    if (at != null && at.hasScheme && !_isWeb(at)) return;
    _fail(at);
  }

  /// The answer [status] of [uri] (null on iOS): a server error of the main
  /// page gets the panel; the page itself shows any other answer.
  void httpError(int status, Uri? uri) {
    if (status < 500) return;
    if (uri == null ? _navigating : _same(uri, _address)) {
      _fail(uri);
    } else {
      _errorAt = uri;
    }
  }

  void _fail(Uri? at) {
    if (!mounted || _closed) return;
    _errorAt = null;
    _navigating = false;
    if (_isWeb(at)) _address = at;
    _failedAt = _address ?? Uri();
    _loadTimer?.cancel();
    setState(() {
      _loading = false;
      _retrying = false;
      _pageFailed = true;
    });
  }

  /// Loads the address that failed again, never an earlier one.
  void retryPage() {
    final Uri? at = _address;
    setState(() {
      _pageFailed = false;
      _retrying = true;
    });
    _load(at == null || reloadsFromStart(at) ? null : at);
  }

  // ----------------------------------------------------------- the payment

  /// Asks the gateway every [every] until it says paid or not.
  void pollPayment(Duration every, {Duration limit = pollLimit}) {
    _pollTimer?.cancel();
    _pollEnd?.cancel();
    _pollTimer = Timer.periodic(every, (_) => checkPayment());
    _pollEnd = Timer(limit, () async {
      final PaymentAnswer answer = await _ask();
      closePage<bool>(_settled(answer));
    });
  }

  static bool? _settled(PaymentAnswer a) => switch (a) {
        PaymentAnswer.paid => true,
        PaymentAnswer.notPaid => false,
        _ => null,
      };

  Future<PaymentAnswer> _ask() async {
    final Future<PaymentAnswer>? asked = askGateway();
    if (asked == null) return PaymentAnswer.unknown;
    try {
      return await asked.timeout(askLimit);
    } catch (e) {
      // No answer this time.
      debugPrint('payment state: ${e.runtimeType}');
      return PaymentAnswer.unknown;
    }
  }

  /// Asks once: closes the page when the answer is paid or not.
  Future<void> checkPayment() async {
    if (_asking || _closed || !mounted) return;
    _asking = true;
    final PaymentAnswer answer = await _ask();
    _asking = false;
    final bool? result = _settled(answer) ?? (_confirming && answer == PaymentAnswer.open ? false : null);
    if (result != null) closePage<bool>(result);
  }

  /// The gateway says the customer is done: its answer decides, asked until
  /// it comes or [confirmLimit] passes.
  void confirmPayment() {
    if (_confirming || _closed || !mounted) return;
    setState(() => _confirming = true);
    pollPayment(const Duration(seconds: 3), limit: confirmLimit);
    unawaited(checkPayment());
  }

  /// Leaving: the gateway is asked once. Not known is not "not paid".
  Future<void> leavePage() async {
    if (_leaving || _closed || !mounted) return;
    _pollTimer?.cancel();
    _pollEnd?.cancel();
    final bool lost = _pageFailed || _retrying || NetworkMonitor.offline.value;
    final Future<PaymentAnswer>? asked = askGateway();
    if (asked == null) return closePage<bool>(_reached && lost ? null : false);
    setState(() => _leaving = true);
    PaymentAnswer answer;
    try {
      answer = await asked.timeout(askLimit);
    } catch (_) {
      answer = PaymentAnswer.unknown;
    }
    closePage<bool>(answer == PaymentAnswer.open ? false : _settled(answer));
  }

  /// Closes the page with [result], once. A question that is open over it
  /// goes too.
  void closePage<R>(R? result) {
    if (_closed) return;
    _closed = true;
    _loadTimer?.cancel();
    _pollTimer?.cancel();
    _pollEnd?.cancel();
    if (!mounted) return;
    final NavigatorState navigator = Navigator.of(context);
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) navigator.popUntil((r) => r == route);
    navigator.pop<R>(result);
  }

  /// "Cancel Payment": [leave] leaves, [stay] stays.
  Future<void> confirmLeave({required String question, String leave = 'Cancel', String stay = 'Continue'}) async {
    if (_closed || _leaving) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Cancel Payment'.tr),
        content: SingleChildScrollView(child: Text(question.tr)),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              leavePage();
            },
            child: Text(leave.tr, style: const TextStyle(color: Colors.red)),
          ),
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(stay.tr, style: const TextStyle(color: Colors.green))),
        ],
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    // The maintenance screen waits until the payment page is closed (F28).
    MaintenanceMode.hold();
  }

  @override
  void dispose() {
    MaintenanceMode.release();
    _loadTimer?.cancel();
    _pollTimer?.cancel();
    _pollEnd?.cancel();
    super.dispose();
  }

  Widget _wait(Color color, {String? text}) => Positioned.fill(
        child: ColoredBox(
          color: color,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                if (text != null) ...[const SizedBox(height: 16), Text(text.tr, textAlign: TextAlign.center)],
              ],
            ),
          ),
        ),
      );

  /// The page's body.
  Widget pageView(BuildContext context) {
    final Color background = Theme.of(context).scaffoldBackgroundColor;
    return Stack(
      children: [
        if (_web != null) WebViewWidget(controller: _web!),
        if (_loading) const Center(child: CircularProgressIndicator()),
        if (_pageFailed) Positioned.fill(child: ConnectionLostPanel(onRetry: retryPage)),
        if (_retrying) _wait(background),
        if (_confirming) _wait(background, text: 'Confirming your payment…'),
        if (_leaving) _wait(const Color(0x33000000)),
      ],
    );
  }
}
