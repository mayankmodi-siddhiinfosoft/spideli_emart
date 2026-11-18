import 'dart:async';

import 'package:driver/payment/hosted_gateway/hosted_gateway_service.dart';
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
  /// driver came back from it.
  final Duration pollEvery;
  final Duration confirmEvery;

  /// How long to wait for the server's word once the driver came back.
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

class HostedGatewayScreenState extends State<HostedGatewayScreen> {
  WebViewController? _web;
  Timer? _timer;
  bool _loading = true;
  bool _returned = false;
  bool _asking = false;
  bool _done = false;

  /// Runs out [HostedGatewayScreen.confirmFor] after the driver came back.
  Timer? _confirmDeadline;

  @override
  void initState() {
    super.initState();
    if (widget.showWebView) {
      _web = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(const Color(0x00000000))
        ..setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: (request) => onNavigation(request.url),
            onPageFinished: (_) {
              if (mounted) setState(() => _loading = false);
            },
          ),
        )
        ..loadRequest(Uri.parse(widget.start.checkoutUrl));
    } else {
      _loading = false;
    }
    _schedule(widget.pollEvery);
  }

  /// What the page may open. The provider's return page means the driver
  /// is done: the app stops there and asks the server. A link to another app
  /// (a mobile money app, a phone call) opens outside the WebView.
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

  /// The driver is back from the provider's page: confirm with the server, faster.
  void cameBack() {
    if (_returned || _done) return;
    setState(() => _returned = true);
    _schedule(widget.confirmEvery);
    _confirmDeadline = Timer(widget.confirmFor, () async {
      // One last word, then: not confirmed (the reference is kept for support).
      await ask();
      _finish(HostedPaymentState.pending);
    });
    ask();
  }

  void _schedule(Duration every) {
    _timer?.cancel();
    _timer = Timer.periodic(every, (_) => ask());
  }

  /// Asks the server once; closes the screen when the payment is settled.
  Future<void> ask({bool abandon = false}) async {
    if (_done || (_asking && !abandon)) return;
    _asking = true;
    try {
      final HostedPaymentState s = await HostedGatewayService.backend.status(widget.start.paymentId, abandon: abandon);
      if (s.isSettled) {
        _finish(s);
        return;
      }
    } catch (_) {
      // The server did not answer this time: ask again on the next tick.
    } finally {
      _asking = false;
    }
  }

  void _finish(HostedPaymentState s) {
    if (_done) return;
    _done = true;
    _timer?.cancel();
    _confirmDeadline?.cancel();
    if (!mounted) return;
    // The server may settle the payment while "Cancel payment?" is open: that
    // question goes too, and the screen closes with the server's word (a
    // plain Get.back would close only the question and leave the driver on a
    // page that no longer asks the server).
    final NavigatorState navigator = Navigator.of(context);
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) navigator.popUntil((r) => r == route);
    navigator.pop(s);
  }

  /// Leaving: one last word from the server (the payment may have gone
  /// through meanwhile), else the payment counts as cancelled.
  Future<void> leave() async {
    _timer?.cancel();
    await ask(abandon: true);
    _finish(HostedPaymentState.cancelled);
  }

  /// The Orange Money screen's question: "Cancel" leaves, "Continue" stays.
  Future<void> _confirmLeave() async {
    if (_done) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Cancel Payment'.tr),
        content: Text('cancelPayment?'.tr),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              leave();
            },
            child: Text('Cancel'.tr, style: const TextStyle(color: Colors.red)),
          ),
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text('Continue'.tr, style: const TextStyle(color: Colors.green))),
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
          leading: IconButton(icon: const Icon(Icons.arrow_back, color: Colors.white), onPressed: _confirmLeave),
          title: Text('Pay with @gateway'.trParams({'gateway': widget.title}), style: const TextStyle(color: Colors.white)),
        ),
        body: Stack(
          children: [
            if (_web != null && !_returned) WebViewWidget(controller: _web!),
            if (_loading && !_returned) const Center(child: CircularProgressIndicator()),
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
          ],
        ),
      ),
    );
  }
}
