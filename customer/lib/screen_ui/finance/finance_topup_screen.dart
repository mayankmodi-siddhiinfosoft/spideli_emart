import 'dart:async';

import 'package:customer/utils/maintenance_mode.dart';
import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/screen_ui/finance/finance_ui.dart';
import 'package:customer/screen_ui/finance/transfer_screens.dart' show paymentListPadding;
import 'package:customer/service/finance_topup_service.dart';
import 'package:customer/service/finance_website_checkouts.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/finance_payment_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/finance_topup_rules.dart';
import 'package:firebase_auth/firebase_auth.dart' as auth;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:customer/utils/web_file_picker.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

// Spideli Finance F14: "Add money" with MyCoolPay, MyPVIT, Sebpay or PI-SPI
// runs on the website (APP-SPEC-F14-FINANCE-TOPUP-GATEWAYS). The app
// creates the request, opens the website's page in this in-app browser
// (the gateway's return comes back to the same page session), and follows
// the request's status. The website credits the wallet, never the app.

/// Runs a website top-up of [amount] (minor units of [currency]) with
/// [gateway]: creates the request, opens the page, then shows the result.
/// Returns the final status (null when the customer left before it).
/// Throws only when the request could not be made (nothing was charged):
/// the pay sheet then says why and offers to try again.
Future<TopupStatus?> financeWebsiteTopup({required String gateway, required int amount, required String currency}) async {
  ShowToastDialog.showLoader("Please wait...".tr);
  final WebsiteCheckout topup;
  try {
    topup = await FinanceTopupService.open(gateway: gateway, amount: amount, currency: currency);
  } finally {
    ShowToastDialog.closeLoader();
  }
  try {
    // One paid since the customer left it (F27) shows its result at once.
    final Map<String, dynamic>? last = topup.over
        ? topup.data
        : await Get.to<Map<String, dynamic>?>(
            () => FinanceTopupScreen(topupId: topup.id, title: FinanceGateways.label(gateway)),
          );
    FinanceTopupService.settle(gateway: gateway, amount: amount, currency: currency, last: last);
    final TopupStatus? status = TopupStatus.of(last?['status']);
    await _result(status, amount: amount, currency: currency, failureReason: last?['failureReason']?.toString(), reference: last?['ledgerReference']?.toString());
    return status;
  } catch (e) {
    // The request exists and the website follows it: never "try again"
    // (that would be a second top-up). Its row on the Wallet tab says where it is.
    debugPrint('finance top-up: after the page: ${e.runtimeType}');
    return null;
  }
}

/// The signed-in user's Firebase ID token (tests give their own).
@visibleForTesting
Future<String?> Function() websiteIdToken = () async => await auth.FirebaseAuth.instance.currentUser?.getIdToken();

/// The headers that tell the website who is paying (FinanceTopups.
/// bearerHeaders): F5's event checkouts and #114's subscriptions send them
/// on the page's first load, F14's top-ups none. Null when no token could be
/// read (signed out, offline).
Future<Map<String, String>?> websiteAuthHeaders() async {
  try {
    return FinanceTopups.bearerHeaders(await websiteIdToken().timeout(const Duration(seconds: 10)));
  } catch (e) {
    debugPrint('website page: no ID token: ${e.runtimeType}');
    return null;
  }
}

/// Opens [browser] (a website request's page: #114's subscriptions, F5's
/// event checkouts) and returns the request's last data (tests give their
/// own: there is no platform WebView in a widget test).
Future<Map<String, dynamic>?> Function(FinanceTopupScreen browser) openWebsitePage = (browser) async => await Get.to<Map<String, dynamic>?>(() => browser);

/// The answer once the browser closed (spec section 2, the status table).
Future<void> _result(TopupStatus? status, {required int amount, required String currency, String? failureReason, String? reference}) async {
  int? balance;
  if (status == TopupStatus.completed) {
    // Never long: the credit is already in the wallet, the sheet says so anyway.
    ShowToastDialog.showLoader("Please wait...".tr);
    try {
      balance = await FinanceTopupService.balance(currency).timeout(const Duration(seconds: 5));
    } catch (_) {
      balance = null;
    } finally {
      ShowToastDialog.closeLoader();
    }
  }
  final bool ok = status == TopupStatus.completed || status == TopupStatus.paidNotCredited;
  final bool bad = status == TopupStatus.failed || status == TopupStatus.created;
  await finSheet<void>(
    title: FinanceTopups.title(status).tr,
    child: Builder(
      builder: (context) {
        final c = DsColors.of(context);
        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            DsIconWell(
              icon: ok ? Icons.check_circle_rounded : (bad ? Icons.error_outline_rounded : Icons.hourglass_top_rounded),
              tone: ok ? DsTone.success : (bad ? DsTone.danger : DsTone.info),
              size: 44,
            ),
            const DsGap(DsSpace.md),
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(FinanceMoney.format(amount, currency), style: FinText.amount.copyWith(color: c.textPrimary)),
              ),
            ),
          ]),
          const DsGap(DsSpace.lg),
          Text(FinanceTopups.message(status).tr, style: DsTypography.body.copyWith(color: c.textPrimary)),
          if (status == TopupStatus.failed && (failureReason ?? '').trim().isNotEmpty) ...[
            const DsGap(DsSpace.sm),
            Text('${"Reason".tr}: ${failureReason!.trim()}', style: DsTypography.caption.copyWith(color: c.textSecondary)),
          ],
          if (balance != null) ...[
            const DsGap(DsSpace.md),
            FinRow("Available balance".tr, FinanceMoney.format(balance, currency), strong: true),
          ],
          // The ledger posting's reference, as Finance > Ledger shows it.
          if (status == TopupStatus.completed && (reference ?? '').trim().isNotEmpty) FinRow("Reference".tr, ltrRef(reference!.trim())),
          const DsGap(DsSpace.lg),
          DsButton.primary(label: "Done".tr, expand: true, onPressed: () => Get.back()),
        ]);
      },
    ),
  );
}

/// The website's page of one top-up, with its status live. Pops with the
/// request's last data once its status is final, or with what it last read
/// when the customer leaves first (the payment may still complete: the
/// website credits it).
///
/// Client point 114 opens it on another website request with the same
/// statuses (a provider subscription's checkout): [page], [status],
/// [readNow] and [leaveMessage] name that request; left out, it is the
/// top-up's, as before. F5 opens it on an event checkout, whose statuses
/// add `refunded_sold_out` ([isFinal]). Both send [headers] (the customer's
/// ID token, websiteAuthHeaders); F14's top-ups send none.
class FinanceTopupScreen extends StatefulWidget {
  final String topupId;
  final String title;

  /// Off in widget tests (no platform WebView there).
  final bool showWebView;

  /// The request's status (tests give their own).
  final Stream<Map<String, dynamic>?>? status;

  /// The request as the server has it now, read when the customer leaves
  /// (tests give their own).
  final Future<Map<String, dynamic>?> Function()? readNow;

  /// The website's page to open, and whose error answers offer Retry
  /// (FinanceTopups.pageError); the top-up's page when null.
  final Uri? page;

  /// What "Leave the payment?" says; the top-up's words when null.
  final String? leaveMessage;

  /// HTTP headers of this screen's own loads of [page] (the first one, and
  /// Retry's), e.g. `Authorization: Bearer <ID token>`; none when null.
  final Map<String, String>? headers;

  /// Whether the request's data means nothing more will happen (the screen
  /// then closes with it); a top-up's final statuses when null.
  final bool Function(Map<String, dynamic>? data)? isFinal;

  /// The app bar's own words, for a page that is not one payment method's
  /// (the carpool booking: the website offers the methods); "Pay with
  /// [title]" when null.
  final String? barTitle;

  /// Spideli Commodities (design D1): the words of a page that is not a
  /// payment (posting, "I'm interested", editing, withdrawing), each already
  /// translated: the leave question's title ("Leave the payment?" when
  /// null), the error panel's line ("Could not open the payment page."),
  /// and what a "not found" or a server error answer adds (the payment
  /// page's words when null).
  final String? leaveTitle;
  final String? failedText;
  final String? notFoundText;
  final String? serverErrorText;

  const FinanceTopupScreen({
    super.key,
    required this.topupId,
    required this.title,
    this.showWebView = true,
    this.status,
    this.readNow,
    this.page,
    this.leaveMessage,
    this.headers,
    this.isFinal,
    this.barTitle,
    this.leaveTitle,
    this.failedText,
    this.notFoundText,
    this.serverErrorText,
  });

  @override
  State<FinanceTopupScreen> createState() => FinanceTopupScreenState();
}

class FinanceTopupScreenState extends State<FinanceTopupScreen> {
  WebViewController? _web;
  StreamSubscription<Map<String, dynamic>?>? _sub;
  Map<String, dynamic>? _last;
  bool _loading = true;
  bool _done = false;

  /// The page could not be loaded (offline, the site down), or the
  /// website's page answered "not found" or a server error ([_offline]
  /// false: not uploaded yet, the request unknown).
  bool _pageFailed = false;
  bool _offline = false;

  /// Client point 64: the HTTP error the website's page answered (404,
  /// 5xx), else 0 (no answer at all, or the time limit).
  int _failedStatus = 0;

  /// Client point 64: this screen's load of the page (the first one, or
  /// Retry's) took too long: it ran past [loadLimit], or failed with a
  /// timeout error (FinanceTopups.timedOutLoad). A slow website may still be
  /// at work on it, unlike a load that got no answer at all.
  bool _timedOut = false;

  /// The page the browser last started loading: iOS reports an HTTP error
  /// without its address.
  Uri? _started;

  /// The page was shown once (it loaded without an error answer): later
  /// error answers belong to the page itself (its forms, its polls, its
  /// own messages), never to this screen.
  bool _shown = false;

  /// This load answered an error (until the next load starts).
  bool _loadFailed = false;

  /// Retry is reloading: the panel stays, with a spinner, until the page
  /// answers (it never flashes the error page again).
  bool _retrying = false;

  /// The customer chose to leave: the request is read once more.
  bool _leaving = false;

  /// Client point 64 (review): the request is at the gateway (`paying`): a
  /// payment was started, on this visit or an earlier one (a request left
  /// unfinished is opened again for 15 minutes, WebsiteCheckouts.goesOn).
  bool get _atGateway => TopupStatus.of(_last?['status']) == TopupStatus.paying;

  /// Client point 64: the website's page answered "not found" before it
  /// was ever shown (not deployed yet, or the request unknown): nothing
  /// could be paid on it. Never for a request at the gateway.
  bool get _notFound => _pageFailed && !_shown && _failedStatus == 404 && !_atGateway;

  /// Client point 64: it answered a server error before it was ever shown.
  bool get _serverError => _pageFailed && !_shown && _failedStatus >= 500;

  /// Client point 64: nothing can have been paid on this screen, so leaving
  /// asks nothing: the page was never shown, and it answered "not found" or
  /// gave no answer at all (offline). A server error or the time limit (the
  /// website may be at work), a page shown once, a Retry still loading and
  /// a request at the gateway keep "Leave the payment?".
  bool get _neverOpened => _pageFailed && !_shown && !_retrying && !_atGateway && (_notFound || (_offline && !_timedOut));

  /// The theme's brightness, for the status bar once this screen closes.
  Brightness _brightness = Brightness.light;

  /// The website's page this browser opens.
  Uri get _page => widget.page ?? FinanceTopups.page(widget.topupId);

  @override
  void initState() {
    super.initState();
    MaintenanceMode.hold();
    if (widget.showWebView) {
      final web = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(const Color(0x00000000))
        ..setNavigationDelegate(NavigationDelegate(
          onNavigationRequest: (request) => navigationRequest(request.url, isMainFrame: request.isMainFrame),
          onPageStarted: pageStarted,
          onPageFinished: pageFinished,
          onWebResourceError: (error) {
            // Only the page, never one of its images or scripts.
            if (error.isForMainFrame != false) loadError(code: error.errorCode);
          },
          onHttpError: (error) => httpError(error.response?.statusCode ?? 0, error.request?.uri),
        ));
      // The pages' own alert / confirm / prompt (silently dropped on iOS otherwise).
      unawaited(web.setOnJavaScriptAlertDialog((r) => _alert(r.message)));
      unawaited(web.setOnJavaScriptConfirmDialog((r) => _confirm(r.message)));
      unawaited(web.setOnJavaScriptTextInputDialog((r) => _prompt(r.message, r.defaultText)));
      unawaited(_load(web));
      // Android's WebView opens no file chooser by itself: a page's file input
      // (the website's rent proof, APP-SPEC-RE5 3.3) opens the phone's files.
      final Object platform = web.platform;
      if (platform is AndroidWebViewController) unawaited(platform.setOnShowFileSelector(pickWebFiles));
      _web = web;
    } else {
      _loading = false;
    }
    _sub = (widget.status ?? FinanceTopupService.watch(widget.topupId)).listen((t) {
      if (!mounted || _done) return;
      setState(() => _last = t ?? _last);
      if (_isFinal(t)) _finish(t);
    }, onError: (Object _) {
      // Not readable this time: the page still shows where the payment is.
    });
  }

  bool _isFinal(Map<String, dynamic>? data) => widget.isFinal?.call(data) ?? TopupStatus.of(data?['status'])?.isFinal == true;

  /// A page that neither loads nor fails in this time shows the panel with
  /// Retry (F27); one that loads after it still shows.
  static const Duration loadLimit = Duration(seconds: 60);

  Timer? _limit;

  /// The load took too long.
  @visibleForTesting
  void loadTimedOut() {
    if (!mounted || _done || (!_loading && !_retrying)) return;
    setState(() {
      _loading = false;
      _pageFailed = true;
      _offline = true;
      _retrying = false;
      _failedStatus = 0;
      _timedOut = true;
    });
  }

  /// This screen's own load of the website's page, with [headers] when set.
  Future<void> _load(WebViewController web) {
    _limit?.cancel();
    _limit = Timer(loadLimit, loadTimedOut);
    final Map<String, String>? headers = widget.headers;
    return headers == null || headers.isEmpty ? web.loadRequest(_page) : web.loadRequest(_page, headers: headers);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _brightness = Theme.of(context).brightness;
  }

  /// The browser started loading [url] (the main page; called by the WebView).
  /// It never clears [_loadFailed]: Android reports a page's HTTP error
  /// BEFORE it reports the page started (seen on the phone, 18 Nov 2026:
  /// http 404, started, finished), so only a new load this screen asks for
  /// (the first one, Retry) starts clean.
  void pageStarted(String url) {
    _started = Uri.tryParse(url);
  }

  /// A main-frame navigation the page (or a redirect) asks for: the page
  /// it goes to becomes the one loading, which iOS's HTTP errors stand for
  /// (review: a redirect to the gateway is never the website's page).
  NavigationDecision navigationRequest(String url, {required bool isMainFrame}) {
    final NavigationDecision decision = onNavigation(url);
    if (decision == NavigationDecision.navigate && isMainFrame) _started = Uri.tryParse(url);
    return decision;
  }

  /// A load finished. Without an error answer the page is shown: the panel
  /// goes, and later errors are the page's own. Only the page the browser
  /// went to counts: Android also reports a cancelled redirect step as
  /// finished (review).
  void pageFinished(String url) {
    if (!mounted) return;
    _limit?.cancel();
    final bool current = _started == null || FinanceTopups.sameAddress(Uri.tryParse(url), _started);
    setState(() {
      _loading = false;
      if (!_loadFailed && current) {
        _pageFailed = false;
        _retrying = false;
        _shown = true;
      }
    });
  }

  /// The page could not be loaded at all (offline, the site unreachable).
  /// A load that was only replaced or stopped ([code]: iOS, see
  /// FinanceTopups.cancelledLoad) is none: the page shows on.
  void loadError({int code = 0}) {
    if (!mounted || FinanceTopups.cancelledLoad(code)) return;
    _loadFailed = true;
    setState(() {
      _loading = false;
      _pageFailed = true;
      _offline = true;
      _retrying = false;
      _failedStatus = 0;
      _timedOut = _timedOut || FinanceTopups.timedOutLoad(code);
    });
  }

  /// An HTTP error answer [status] from [uri] (null on iOS): the panel with
  /// Retry when it means the website's page could not be opened
  /// (FinanceTopups.pageError); the page shows any other answer itself.
  void httpError(int status, Uri? uri) {
    // Retry's reload is this screen's own load of the website's page: its
    // answer counts as the first one did, even after the page was shown.
    if (!mounted || !FinanceTopups.pageError(status: status, uri: uri, started: _started, shown: _shown && !_retrying, id: widget.topupId, pageUri: widget.page)) return;
    _loadFailed = true;
    setState(() {
      _loading = false;
      _pageFailed = true;
      _offline = false;
      _retrying = false;
      _failedStatus = status;
    });
  }

  void _retry() {
    _loadFailed = false;
    _timedOut = false;
    setState(() => _retrying = true);
    final WebViewController? web = _web;
    if (web != null) unawaited(_load(web));
  }

  /// A link to another app (a mobile money app, a phone call) opens outside
  /// the browser; every web page stays inside it.
  NavigationDecision onNavigation(String url) {
    final Uri? uri = Uri.tryParse(url);
    if (uri != null && !const {'http', 'https', 'about', 'data', 'blob', 'javascript'}.contains(uri.scheme)) {
      unawaited(_openOutside(url, uri));
      return NavigationDecision.prevent;
    }
    return NavigationDecision.navigate;
  }

  /// Opens [uri] in its app. An Android `intent:` link opens the app it
  /// names, else its web fallback here, else the app's store page.
  Future<void> _openOutside(String url, Uri uri) async {
    Future<bool> open(Uri u) => launchUrl(u, mode: LaunchMode.externalApplication).catchError((Object _) => false);
    final intent = FinanceTopups.intentLink(url);
    if (intent == null) {
      if (!await open(uri) && mounted) ShowToastDialog.showToast("No app on this phone can open this link.".tr);
      return;
    }
    if (intent.app != null && await open(intent.app!)) return;
    if (intent.fallback != null) {
      unawaited(_web?.loadRequest(intent.fallback!));
      return;
    }
    if (intent.package != null && await open(Uri.parse('market://details?id=${Uri.encodeComponent(intent.package!)}'))) return;
    if (mounted) ShowToastDialog.showToast("No app on this phone can open this link.".tr);
  }

  /// A page's alert, as the page would show it (tests open one).
  @visibleForTesting
  Future<void> pageAlert(String message) => _alert(message);

  // The pages' dialogs wait for nothing once the customer leaves: Leave
  // closes the screen, never one of them (review).
  bool get _closing => _leaving || _done;

  Future<void> _alert(String message) async {
    if (!mounted || _closing) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(content: Text(message), actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text('OK'.tr))]),
    );
  }

  Future<bool> _confirm(String message) async {
    if (!mounted || _closing) return false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(content: Text(message), actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text('Cancel'.tr)),
        TextButton(onPressed: () => Navigator.of(context).pop(true), child: Text('OK'.tr)),
      ]),
    );
    return ok ?? false;
  }

  Future<String> _prompt(String message, String? initial) async {
    if (!mounted || _closing) return '';
    final field = TextEditingController(text: initial ?? '');
    final String? text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [Text(message), TextField(controller: field, autofocus: true)]),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text('Cancel'.tr)),
          TextButton(onPressed: () => Navigator.of(context).pop(field.text), child: Text('OK'.tr)),
        ],
      ),
    );
    field.dispose();
    return text ?? '';
  }

  void _finish(Map<String, dynamic>? data) {
    if (_done) return;
    _done = true;
    _sub?.cancel();
    if (!mounted) return;
    // "Leave the payment?" (or a page's dialog) may be open: it goes too.
    final NavigatorState navigator = Navigator.of(context);
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) navigator.popUntil((r) => r == route);
    navigator.pop<Map<String, dynamic>?>(data);
  }

  Future<void> _confirmLeave() async {
    if (_done || _leaving) return;
    // Client point 64: a page that never opened (not found, or no answer at
    // all) took nothing: the customer leaves without the question, and is
    // told the request's own last word as below.
    final leave = _neverOpened || await finConfirm(
      title: widget.leaveTitle ?? "Leave the payment?".tr,
      message: widget.leaveMessage ?? "If you already paid, the money reaches your wallet once the payment is confirmed, even if you leave.".tr,
      confirmLabel: "Leave".tr,
      cancelLabel: "Stay".tr,
    );
    if (!leave || !mounted || _done) return;
    // The website may have just started (or ended) the payment: its own last
    // word decides what the customer is told, not the last one this screen
    // heard (review: "not started" while a payment prompt was open). The
    // status keeps being followed meanwhile: a final one closes as usual.
    setState(() => _leaving = true);
    Map<String, dynamic>? now;
    try {
      now = await (widget.readNow ?? () => FinanceTopupService.read(widget.topupId))().timeout(const Duration(seconds: 3));
    } catch (_) {
      now = null;
    }
    if (!mounted || _done) return;
    // As a final status closes it: anything the page opened meanwhile goes
    // first, then the screen (review: Leave closed a page's dialog instead).
    _finish(now ?? _last);
  }

  @override
  void dispose() {
    MaintenanceMode.release();
    _sub?.cancel();
    _limit?.cancel();
    // Its light icons would stay over a screen that sets none of its own
    // (review): back to the theme's.
    SystemChrome.setSystemUIOverlayStyle(_brightness == Brightness.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool paying = TopupStatus.of(_last?['status']) == TopupStatus.paying;
    final c = DsColors.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          // Light status bar icons on the black bar (the theme's are dark: they vanished).
          systemOverlayStyle: SystemUiOverlayStyle.light,
          leading: IconButton(icon: Icon(Icons.arrow_back, color: Colors.white, semanticLabel: 'Back'.tr), onPressed: _confirmLeave),
          title: Text(widget.barTitle ?? 'Pay with @gateway'.trParams({'gateway': widget.title}), style: const TextStyle(color: Colors.white)),
        ),
        body: Column(children: [
          if (paying)
            Container(
              width: double.infinity,
              color: c.surface,
              padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg, vertical: DsSpace.sm),
              child: Row(children: [
                const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                const DsGap(DsSpace.sm),
                Expanded(child: Text("Payment in progress".tr, style: DsTypography.caption.copyWith(color: c.textPrimary))),
              ]),
            ),
          Expanded(
            child: Stack(children: [
              if (_web != null) WebViewWidget(controller: _web!),
              if (_loading) const Center(child: CircularProgressIndicator()),
              if (_pageFailed)
                Positioned.fill(
                  child: ColoredBox(
                    color: c.background,
                    child: Center(
                      // Client point 64 (review): it scrolls, so Retry stays within
                      // reach under the added line with large text or in landscape.
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(DsSpace.xl),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Icon(_offline ? Icons.wifi_off_rounded : Icons.error_outline_rounded, size: 40, color: c.textSecondary),
                          const DsGap(DsSpace.md),
                          Text(widget.failedText ?? "Could not open the payment page.".tr, textAlign: TextAlign.center, style: DsTypography.body.copyWith(color: c.textPrimary)),
                          // Client point 64: what the website's page answered.
                          if (_notFound) ...[
                            const DsGap(DsSpace.sm),
                            Text(widget.notFoundText ?? "This payment page is not available right now. You were not charged.".tr, textAlign: TextAlign.center, style: DsTypography.bodySm.copyWith(color: c.textSecondary)),
                          ] else if (_serverError) ...[
                            const DsGap(DsSpace.sm),
                            Text(widget.serverErrorText ?? "The payment service did not answer. Please try again in a moment.".tr, textAlign: TextAlign.center, style: DsTypography.bodySm.copyWith(color: c.textSecondary)),
                          ],
                          const DsGap(DsSpace.lg),
                          if (_retrying)
                            const SizedBox(width: 32, height: 32, child: CircularProgressIndicator(strokeWidth: 3))
                          else
                            DsButton.primary(label: "Retry".tr, icon: Icons.refresh_rounded, onPressed: _retry),
                        ]),
                      ),
                    ),
                  ),
                ),
              if (_leaving) const Positioned.fill(child: ColoredBox(color: Color(0x33000000), child: Center(child: CircularProgressIndicator()))),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// The customer's recent website top-ups, under the Wallet tab: at the
/// gateway, paid and waiting for the team, or failed (FinanceTopups.shown);
/// nothing when there are none.
class FinanceTopupsInProgress extends StatelessWidget {
  /// The customer's top-ups (tests give their own): FinanceTopupService.recent.
  final Stream<List<Map<String, dynamic>>>? topups;

  const FinanceTopupsInProgress({super.key, this.topups});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: topups ?? FinanceTopupService.recent(),
      builder: (context, snap) {
        final DateTime now = DateTime.now();
        final list = (snap.data ?? const []).where((t) => FinanceTopups.shown(t, now, FinanceUi.toDate(t['createdAt']))).toList();
        if (list.isEmpty) return const SizedBox.shrink();
        return FinSection(
          title: "Recent top-ups".tr,
          divided: true,
          padding: paymentListPadding,
          children: [
            for (final t in list) _row(t),
          ],
        );
      },
    );
  }

  /// One top-up: what its status means, or for a failed one the website's
  /// reason (spec section 2: "the reason; the customer was not charged",
  /// for the customer who left before it came; review of the phone test).
  /// A tap shows all of it, as when the browser closed.
  Widget _row(Map<String, dynamic> t) {
    final TopupStatus? s = TopupStatus.of(t['status']);
    final String? reason = FinanceTopups.failureReason(t);
    final int amount = FinanceSummary.intOf(t['amount']);
    final String currency = t['currency']?.toString() ?? '';
    return FinListTile(
      icon: Icons.add_card_rounded,
      iconTone: DsTone.brand,
      title: FinanceGateways.label(t['gateway']?.toString() ?? ''),
      subtitle: [FinanceUi.date(t['createdAt']), reason == null ? FinanceTopups.message(s).tr : '${"Reason".tr}: $reason'].where((x) => x.isNotEmpty).join(' · '),
      amount: FinanceTopups.amountText(s, amount, currency),
      // Hidden with the other amounts when the customer hides them.
      private: true,
      status: FinanceTopups.chip(s),
      statusLabel: FinanceTopups.chipLabel(s).tr,
      onTap: () => _result(s, amount: amount, currency: currency, failureReason: reason),
    );
  }
}
