import 'dart:async';

import 'package:spideliprovider/utils/maintenance_mode.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateway_checkout.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateway_direct.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateway_service.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateways.dart';
import 'package:spideliprovider/payment/payment_page.dart';
import 'package:spideliprovider/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

/// MyCoolPay's direct mobile money (#92, `paymentMode: "payin"`): the
/// payer gives their Orange Money or MTN number, types the SMS code when
/// MyCoolPay asks for one, then approves on their phone with the USSD code.
/// PI-SPI (#92): the customer gives their PI-SPI alias, then accepts the
/// payment request in their bank or wallet app.
/// The payment counts only once the provider's status says so (every
/// [HostedPayinScreen.pollEvery] for [HostedPayinScreen.pollFor], then on
/// request). Pops with the payment's state and id ([HostedPayinResult]).
typedef HostedPayinResult = ({HostedPaymentState state, String? paymentId});

class HostedPayinScreen extends StatefulWidget {
  /// The request of [HostedPayinBackend.startPayin], without the phone.
  final Map<String, dynamic> request;
  final String title;
  final HostedPayinBackend backend;
  final String? phone;
  final Duration pollEvery;
  final Duration pollFor;

  const HostedPayinScreen({
    super.key,
    required this.request,
    required this.title,
    required this.backend,
    this.phone,
    this.pollEvery = const Duration(seconds: 5),
    this.pollFor = const Duration(minutes: 2),
  });

  @override
  State<HostedPayinScreen> createState() => HostedPayinScreenState();
}

enum _Step { phone, code, approve }

class HostedPayinScreenState extends State<HostedPayinScreen> {
  /// PI-SPI: the field takes the customer's alias, not a phone number.
  bool get _pispi => widget.request['gateway'] == HostedGateways.pispi;
  late final _phone = TextEditingController(text: _pispi ? '' : DirectHostedPaymentBackend.cameroonPhone(widget.phone) ?? '');
  final _code = TextEditingController();
  _Step _step = _Step.phone;
  HostedPayinStart? _payment;

  /// The request being sent, while it is: leaving waits for it, since the
  /// provider may open the payment all the same (PI-SPI's cannot be
  /// withdrawn).
  Future<HostedPayinStart>? _opening;

  /// The customer chose to leave: [_leave] decides, not [_start].
  bool _leaving = false;
  bool _busy = false;
  bool _polling = false;
  String? _error;
  Timer? _timer;
  Timer? _deadline;
  bool _asking = false;
  bool _done = false;

  /// The theme's brightness, for the status bar once this black screen closes.
  Brightness _brightness = Brightness.light;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _brightness = Theme.of(context).brightness;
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
    // Its light icons would stay over a screen that sets none of its own
    // (the cab booking and intercity maps): back to the theme's.
    SystemChrome.setSystemUIOverlayStyle(_brightness == Brightness.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark);
    _timer?.cancel();
    _deadline?.cancel();
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  String _refusal(Object e) {
    final String reason = e is HostedPaymentException ? e.reason : 'gateway_unreachable';
    final HostedGateway? g = HostedGateways.of(widget.request['gateway']?.toString());
    return switch (reason) {
      'bad_phone' => 'Enter a Cameroon Orange Money or MTN number (9 digits, starting with 6).'.tr,
      'bad_alias' => 'Enter your PI-SPI payment address: the 36 characters shown in your bank or wallet app.'.tr,
      'alias_not_found' => 'This PI-SPI payment address was not found. Check it in your bank or wallet app.'.tr,
      'bad_code' => 'Enter the code you received by SMS.'.tr,
      // Every other refusal says what the payment page's checkout says.
      _ => g != null ? HostedGatewayCheckout.refusalMessage(reason, g) : 'The payment service did not answer. Please try again in a moment.'.tr,
    };
  }

  Future<void> _start() async {
    if (_busy) return;
    final String? alias = _pispi ? DirectHostedPaymentBackend.pispiAlias(_phone.text) : null;
    if (_pispi && alias == null) return setState(() => _error = _refusal(const HostedPaymentException('bad_alias')));
    final String? phone = _pispi ? null : DirectHostedPaymentBackend.cameroonPhone(_phone.text);
    if (!_pispi && phone == null) return setState(() => _error = _refusal(const HostedPaymentException('bad_phone')));
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!await NetworkMonitor.check()) {
        if (mounted) setState(() => _error = TransactionGuard.offlineMessage.tr);
        return;
      }
      // Left meanwhile: nothing was sent.
      if (!mounted || _done || _leaving) return;
      final Map<String, dynamic> customer = Map<String, dynamic>.from((widget.request['customer'] as Map?) ?? const {});
      final Future<HostedPayinStart> opening = widget.backend.startPayin({...widget.request, 'customer': {...customer, 'alias': ?alias, 'phone': ?phone}});
      _opening = opening;
      final p = await opening;
      _payment = p;
      // Left meanwhile: the provider opened it, so it is checked once more.
      if (!mounted || _done) return _abandonLate();
      if (_leaving) return;
      if (p.needsCode) {
        setState(() => _step = _Step.code);
      } else {
        _approve();
      }
    } catch (e) {
      if (mounted && !_done && !_leaving) setState(() => _error = _refusal(e));
    } finally {
      _opening = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  /// A payment opened after the payer left: asked once (a payment
  /// approved meanwhile is then known), never shown.
  void _abandonLate() {
    final p = _payment;
    if (p != null) unawaited(HostedGatewayService.backend.status(p.paymentId, abandon: true).then<void>((_) {}, onError: (_) {}));
  }

  Future<void> _sendCode() async {
    final p = _payment;
    if (_busy || p == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      _payment = await widget.backend.authorizePayin(p.paymentId, _code.text);
      if (!mounted || _done) return _abandonLate();
      if (_leaving) return;
      _approve();
    } catch (e) {
      if (mounted && !_done) setState(() => _error = _refusal(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Waits for the approval on the phone: asks MyCoolPay every [pollEvery]
  /// for [pollFor], then on request.
  void _approve() {
    setState(() {
      _step = _Step.approve;
      _polling = true;
    });
    _timer?.cancel();
    _deadline?.cancel();
    _timer = Timer.periodic(widget.pollEvery, (_) => _ask());
    _deadline = Timer(widget.pollFor, () {
      _timer?.cancel();
      if (mounted) setState(() => _polling = false);
    });
  }

  /// The payment's state now, null when the provider did not answer.
  Future<HostedPaymentState?> _ask({bool abandon = false}) async {
    final p = _payment;
    if (p == null || _done || (_asking && !abandon)) return null;
    _asking = true;
    try {
      final HostedPaymentState s = await HostedGatewayService.backend.status(p.paymentId, abandon: abandon).timeout(abandon ? PaymentPage.askLimit : TransactionGuard.gatewayLimit);
      if (s.isSettled) _finish(s);
      return s;
    } catch (_) {
      // Not answered this time: asked again on the next tick.
      return null;
    } finally {
      _asking = false;
    }
  }

  void _finish(HostedPaymentState s) {
    if (_done) return;
    _done = true;
    _timer?.cancel();
    _deadline?.cancel();
    if (!mounted) return;
    // The payment may settle while "Cancel payment?" is open: that question
    // goes too, and this screen closes with the result.
    final NavigatorState navigator = Navigator.of(context);
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) navigator.popUntil((r) => r == route);
    navigator.pop<HostedPayinResult>((state: s, paymentId: _payment?.paymentId));
  }

  /// Leaving: a payment already approved still counts. One the provider
  /// could not be asked about is not known to be unpaid: pending, so the
  /// customer gets its reference. So is a PI-SPI request still open: it
  /// cannot be withdrawn and can still be accepted in the bank app until its
  /// deadline (#92). Else it is cancelled.
  Future<void> _leave() async {
    if (_leaving || _done) return;
    setState(() => _leaving = true);
    _timer?.cancel();
    // Still being sent: its answer decides (refused: cancelled; opened: asked).
    final Future<HostedPayinStart>? opening = _opening;
    if (_payment == null && opening != null) {
      try {
        _payment = await opening;
      } catch (_) {
        // Refused or lost before it was opened: see below.
      }
    }
    if (_done) return;
    if (_payment == null) return _finish(HostedPaymentState.cancelled);
    final HostedPaymentState? s = await _ask(abandon: true);
    if (_done) return;
    _finish(s == null || (_pispi && s == HostedPaymentState.pending) ? HostedPaymentState.pending : HostedPaymentState.cancelled);
  }

  Future<void> _confirmLeave() async {
    if (_done || _leaving) return;
    // A request on its way may open the payment: it is not left unasked.
    if (_step == _Step.phone && !_busy) return _finish(HostedPaymentState.cancelled);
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
              _leave();
            },
            child: Text('Yes'.tr, style: const TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  Future<void> _dial(String ussd) async {
    final Uri uri = Uri(scheme: 'tel', path: ussd.replaceAll('#', '%23'));
    if (!await launchUrl(uri)) await Clipboard.setData(ClipboardData(text: ussd));
  }

  Widget _content(BuildContext context) {
    final theme = Theme.of(context);
    switch (_step) {
      case _Step.phone:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _pispi
                  ? 'Pay from your bank or wallet app with PI-SPI: enter your PI-SPI payment address, then accept the request in your app.'.tr
                  : 'Pay with Orange Money or MTN Mobile Money: you approve the payment on your phone.'.tr,
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            if (_pispi)
              TextField(
                controller: _phone,
                keyboardType: TextInputType.visiblePassword,
                autocorrect: false,
                enableSuggestions: false,
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9a-fA-F-]')), LengthLimitingTextInputFormatter(36)],
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(
                  labelText: 'PI-SPI payment address'.tr,
                  hintText: 'xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx',
                  helperText: 'Find it in your bank or wallet app, or in your PI-SPI QR code.'.tr,
                  border: const OutlineInputBorder(),
                ),
              )
            else
              TextField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\d+ ]'))],
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(labelText: 'Mobile money number'.tr, hintText: '6XXXXXXXX', prefixText: '+237 ', border: const OutlineInputBorder()),
              ),
            const SizedBox(height: 16),
            FilledButton(onPressed: _busy ? null : _start, child: Text('Continue'.tr)),
          ],
        );
      case _Step.code:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Enter the code you received by SMS.'.tr, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 16),
            TextField(
              controller: _code,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(labelText: 'SMS code'.tr, border: const OutlineInputBorder()),
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: _busy ? null : _sendCode, child: Text('Confirm'.tr)),
          ],
        );
      case _Step.approve:
        final String? ussd = _payment?.ussd;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _pispi
                  ? 'Accept the payment request in your bank or wallet app. You have 2 minutes.'.tr
                  : (ussd == null || ussd.isEmpty)
                  ? 'Approve the payment on your phone.'.tr
                  // The code reads left to right in every language (\u2066 ... \u2069).
                  : 'Dial @code on your phone to approve the payment.'.trParams({'code': '\u2066$ussd\u2069'}),
              style: theme.textTheme.bodyLarge,
              textAlign: TextAlign.center,
            ),
            if (ussd != null && ussd.isNotEmpty) ...[
              const SizedBox(height: 12),
              Center(child: SelectableText(ussd, textDirection: TextDirection.ltr, style: theme.textTheme.headlineSmall)),
              const SizedBox(height: 12),
              OutlinedButton.icon(onPressed: () => _dial(ussd), icon: const Icon(Icons.dialpad), label: Text('Dial the code'.tr)),
            ],
            const SizedBox(height: 24),
            if (_polling) ...[
              const Center(child: CircularProgressIndicator()),
              const SizedBox(height: 12),
              Text('Waiting for confirmation…'.tr, textAlign: TextAlign.center),
            ] else ...[
              Text('No confirmation yet. Approve on your phone, then check again.'.tr, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(onPressed: _approve, child: Text('Check again'.tr)),
            ],
          ],
        );
    }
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
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              _content(context),
              if (_leaving) const Padding(padding: EdgeInsets.only(top: 16), child: Center(child: CircularProgressIndicator())),
              if (_error != null) ...[
                const SizedBox(height: 16),
                Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
