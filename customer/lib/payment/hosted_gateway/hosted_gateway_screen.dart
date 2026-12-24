import 'dart:async';

import 'package:customer/payment/hosted_gateway/hosted_gateway_service.dart';
import 'package:customer/payment/payment_page.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// A hosted gateway's checkout page (MyCoolPay, MyPVIT, Sebpay), like the
/// Orange Money screen: the page in a WebView, the server asked every few
/// seconds, and a confirmation before leaving. It closes with the state the
/// server gives; the page coming back to the return URL proves nothing by
/// itself, only payStatus does.
class HostedGatewayScreen extends StatefulWidget {
  final HostedPaymentStart start;
  final String title;

  /// How often the server is asked while the page is open, and after the
  /// customer came back from it.
  final Duration pollEvery;
  final Duration confirmEvery;

  /// How long to wait for the server's word once the customer came back.
  final Duration confirmFor;

  /// Off in widget tests (no platform WebView there).
  final bool showWebView;

  const HostedGatewayScreen({
    super.key,
    required this.start,
    required this.title,
    this.pollEvery = const Duration(seconds: 4),
    this.confirmEvery = const Duration(seconds: 2),
    this.confirmFor = const Duration(seconds: 90),
    this.showWebView = true,
  });

  @override
  State<HostedGatewayScreen> createState() => HostedGatewayScreenState();
}

class HostedGatewayScreenState extends State<HostedGatewayScreen> with PaymentPage<HostedGatewayScreen> {
  Timer? _timer;
  bool _returned = false;
  bool _asking = false;
  bool _leaving = false;

  /// Runs out [HostedGatewayScreen.confirmFor] after the customer came back.
  Timer? _confirmDeadline;

  @override
  void initState() {
    super.initState();
    openPage();
    _schedule(widget.pollEvery);
  }

  @override
  bool get webView => widget.showWebView;

  @override
  Future<void> loadPage(WebViewController web) => web.loadRequest(Uri.parse(widget.start.checkoutUrl));

  /// What the page may open. The provider's return page means the customer
  /// is done: the app stops there and asks the server. A link to another app
  /// (a mobile money app, a phone call) opens outside the WebView.
  @override
  NavigationDecision onNavigation(String url) {
    final String back = widget.start.returnUrl;
    if (back.isNotEmpty && url.startsWith(back)) {
      cameBack();
      return NavigationDecision.prevent;
    }
    final Uri? uri = Uri.tryParse(url);
    if (uri != null && uri.scheme != 'http' && uri.scheme != 'https' && uri.scheme != 'about' && uri.scheme != 'data') {
      launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false);
      return NavigationDecision.prevent;
    }
    return NavigationDecision.navigate;
  }

  /// The customer is back from the provider's page: confirm with the server, faster.
  void cameBack() {
    if (_returned || closed) return;
    setState(() => _returned = true);
    _schedule(widget.confirmEvery);
    _confirmDeadline = Timer(widget.confirmFor, () async {
      // One last word, then: not confirmed (the reference is kept for support).
      await ask(limit: PaymentPage.askLimit);
      _finish(HostedPaymentState.pending);
    });
    ask();
  }

  void _schedule(Duration every) {
    _timer?.cancel();
    _timer = Timer.periodic(every, (_) => ask());
  }

  /// Asks the server once; closes the screen when the payment is settled.
  /// Null when the server did not answer.
  Future<HostedPaymentState?> ask({bool abandon = false, Duration limit = TransactionGuard.gatewayLimit}) async {
    if (closed || (_asking && !abandon)) return null;
    _asking = true;
    try {
      final HostedPaymentState s = await HostedGatewayService.backend.status(widget.start.paymentId, abandon: abandon).timeout(limit);
      if (s.isSettled) _finish(s);
      return s;
    } catch (_) {
      // The server did not answer this time: ask again on the next tick.
      return null;
    } finally {
      _asking = false;
    }
  }

  void _finish(HostedPaymentState s) {
    _timer?.cancel();
    _confirmDeadline?.cancel();
    closePage<HostedPaymentState>(s);
  }

  /// Leaving: one last word from the server (the payment may have gone
  /// through meanwhile). Without it, or once the provider's page was finished,
  /// the payment is not known to be unpaid: pending. Else it is cancelled.
  Future<void> leave() async {
    if (_leaving || closed || !mounted) return;
    _timer?.cancel();
    setState(() => _leaving = true);
    final HostedPaymentState? s = await ask(abandon: true, limit: PaymentPage.askLimit);
    _finish(s == null || _returned ? HostedPaymentState.pending : HostedPaymentState.cancelled);
  }

  Future<void> _confirmLeave() async {
    if (closed || _leaving) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Cancel Payment'.tr),
        content: Text('Are you sure you want to cancel this payment?'.tr),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text('No'.tr, style: const TextStyle(color: Colors.green))),
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              leave();
            },
            child: Text('Yes'.tr, style: const TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  /// The theme's brightness, for the status bar once this black screen closes.
  Brightness _brightness = Brightness.light;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _brightness = Theme.of(context).brightness;
  }

  @override
  void dispose() {
    // Its light icons would stay over a screen that sets none of its own
    // (the cab booking and intercity maps): back to the theme's.
    SystemChrome.setSystemUIOverlayStyle(_brightness == Brightness.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark);
    _timer?.cancel();
    _confirmDeadline?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
          title: Text('Pay with @gateway'.trParams({'gateway': widget.title}), style: const TextStyle(color: Colors.white)),
        ),
        body: Stack(
          children: [
            if (!_returned) pageView(context),
            if (_returned)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: 16),
                      Text('Confirming your payment…'.tr, textAlign: TextAlign.center),
                    ],
                  ),
                ),
              ),
            if (_leaving) const Positioned.fill(child: ColoredBox(color: Color(0x33000000), child: Center(child: CircularProgressIndicator()))),
          ],
        ),
      ),
    );
  }
}
