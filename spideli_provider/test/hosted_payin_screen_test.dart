// MyCoolPay direct mobile money (#92): the screen's flow and the settings it is offered by.
import 'dart:async';

import 'package:spideliprovider/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:spideliprovider/model/payment_model/hosted_gateway_settings.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateway_payin_screen.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateway_service.dart';

class _Fake implements HostedPaymentBackend, HostedPayinBackend {
  HostedPaymentState state = HostedPaymentState.pending;
  bool fail = false;
  final List<String> calls = [];

  /// When set, the request is still on its way until it completes.
  Completer<HostedPayinStart>? hold;

  @override
  Future<bool> payinMode(String method, String? regionId) async => true;

  @override
  Future<HostedPayinStart> startPayin(Map<String, dynamic> request) async {
    final Map c = request['customer'] as Map;
    calls.add(c.containsKey('alias') ? 'payin alias ${c['alias']}' : 'payin ${c['phone']}');
    if (hold != null) return hold!.future;
    return const HostedPayinStart(paymentId: 'P1', action: 'PENDING', ussd: '#150*50#');
  }

  @override
  Future<HostedPayinStart> authorizePayin(String paymentId, String code) async => const HostedPayinStart(paymentId: 'P1', action: 'PENDING');

  @override
  Future<HostedPaymentStart> start(Map<String, dynamic> request) => throw UnimplementedError();

  @override
  Future<HostedPaymentState> status(String paymentId, {bool abandon = false}) async {
    calls.add('status${abandon ? ' abandon' : ''}');
    if (fail) throw const HostedPaymentException('gateway_unreachable');
    return state;
  }
}

void main() {
  late HostedPaymentBackend saved;
  setUp(() => saved = HostedGatewayService.backend);
  tearDown(() => HostedGatewayService.backend = saved);

  test('settings: Sebpay keeps its callbackUrl; MyCoolPay never keeps its server secrets; EUR is not offered', () {
    final sebpay = HostedGatewaySettings.fromJson({'enable': true, 'publicKey': 'pk', 'secretKey': 'sk', 'callbackUrl': 'https://example.com/sebpay-hook'});
    expect(sebpay.text('callbackUrl'), 'https://example.com/sebpay-hook');
    final mcp = HostedGatewaySettings.fromJson({'gateway': 'mycoolpay', 'isEnabled': true, 'callbackToken': 't', 'callbackUrl': 'https://spideli.com/mycoolpay/callback/t', 'privateKey': 'k'});
    expect(mcp.fields.keys.any(HostedGatewaySettings.serverOnly.contains), isFalse);
    final mypvit = HostedGatewaySettings.fromJson({'gateway': 'mypvit', 'enable': true, 'callbackUrl': 'https://spideli.com/mypvit/callback'});
    expect(mypvit.text('callbackUrl'), '');
    expect(HostedGatewaySettings.fromJson({'gateway': 'mycoolpay', 'isEnabled': true, 'currency': 'EUR'}).enable, isFalse);
    expect(HostedGatewaySettings.fromJson({'gateway': 'mycoolpay', 'isEnabled': true, 'currency': 'XAF'}).enable, isTrue);
    // Switched off by the currency, it stays off when the copy is read again.
    final eur = HostedGatewaySettings.fromJson({'gateway': 'mycoolpay', 'isEnabled': true, 'currency': 'EUR'});
    expect(HostedGatewaySettings.fromJson(eur.toJson()).enable, isFalse);
  });

  testWidgets('paid while "Cancel payment?" is open: the screen still closes with paid', (tester) async {
    final fake = _Fake();
    HostedGatewayService.backend = fake;
    HostedPayinResult? result;
    await tester.pumpWidget(GetMaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              result = await Navigator.of(context).push<HostedPayinResult>(MaterialPageRoute(
                builder: (_) => HostedPayinScreen(
                  request: const {'gateway': 'myCoolPay', 'amount': 5000, 'currency': 'XAF', 'customer': {}},
                  title: 'MyCoolPay',
                  backend: fake,
                  pollEvery: const Duration(seconds: 1),
                ),
              ));
            },
            child: const Text('pay'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('pay'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '677 11 22 33');
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    expect(fake.calls.first, 'payin 677112233');
    expect(find.text('#150*50#'), findsOneWidget);
    // Back: the question opens; the payment settles meanwhile.
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(AlertDialog), findsOneWidget);
    fake.state = HostedPaymentState.paid;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(HostedPayinScreen), findsNothing);
    expect((result?.state, result?.paymentId), (HostedPaymentState.paid, 'P1'));
    await tester.pump();
    expect(SystemChrome.latestStyle, SystemUiOverlayStyle.dark, reason: "the theme's status bar again, under a screen with no bar of its own (review)");
  });

  testWidgets('F27: offline, nothing is sent and the screen says so', (tester) async {
    final fake = _Fake();
    HostedGatewayService.backend = fake;
    NetworkMonitor.probe = () async => false;
    addTearDown(() {
      NetworkMonitor.probe = () async => true;
      NetworkMonitor.offline.value = false;
    });
    await tester.pumpWidget(GetMaterialApp(
      home: HostedPayinScreen(
        request: const {'gateway': 'myCoolPay', 'amount': 5000, 'currency': 'XAF', 'customer': {}},
        title: 'MyCoolPay',
        backend: fake,
        phone: '+237 677 11 22 33',
      ),
    ));
    await tester.pump();
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    expect(fake.calls, isEmpty);
    expect(find.text(TransactionGuard.offlineMessage), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNotNull, reason: 'the button stays usable');
  });

  testWidgets('PI-SPI (#92): the customer\'s alias, checked before anything is sent, then accept in the bank app', (tester) async {
    final fake = _Fake();
    HostedGatewayService.backend = fake;
    await tester.pumpWidget(GetMaterialApp(
      home: HostedPayinScreen(
        request: const {'gateway': 'pispi', 'amount': 5000, 'currency': 'XOF', 'customer': {}},
        title: 'PI-SPI',
        backend: fake,
        phone: '+237 677 11 22 33',
        pollEvery: const Duration(seconds: 3),
      ),
    ));
    await tester.pump();
    expect(find.text('PI-SPI payment address'), findsOneWidget);
    expect(tester.widget<AppBar>(find.byType(AppBar)).systemOverlayStyle, SystemUiOverlayStyle.light, reason: 'light status bar icons on the black bar');
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty, reason: 'never the phone number');
    await tester.enterText(find.byType(TextField), '3f2b8c1e-9a4d');
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    expect(fake.calls, isEmpty, reason: 'a part alias is never sent');
    expect(find.textContaining('36 characters'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '3F2B8C1E-9A4D-4E6F-8B2A-1C5D7E9F0A3B');
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    expect(fake.calls.first, 'payin alias 3f2b8c1e-9a4d-4e6f-8b2a-1c5d7e9f0a3b');
    expect(find.textContaining('bank or wallet app'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(fake.calls.last, 'status', reason: 'asked every 3 seconds');
    fake.state = HostedPaymentState.paid;
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(HostedPayinScreen), findsNothing);
  });

  Future<HostedPayinResult?> runPispiAndLeave(WidgetTester tester, _Fake fake) async {
    HostedPayinResult? result;
    await tester.pumpWidget(GetMaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              result = await Navigator.of(context).push<HostedPayinResult>(MaterialPageRoute(
                builder: (_) => HostedPayinScreen(
                  request: const {'gateway': 'pispi', 'amount': 5000, 'currency': 'XOF', 'customer': {}},
                  title: 'PI-SPI',
                  backend: fake,
                  pollEvery: const Duration(seconds: 3),
                ),
              ));
            },
            child: const Text('pay'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('pay'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '3f2b8c1e-9a4d-4e6f-8b2a-1c5d7e9f0a3b');
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Yes'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    return result;
  }

  testWidgets('PI-SPI: leaving while the request is open is pending (it can still be accepted), with its reference', (tester) async {
    final fake = _Fake();
    HostedGatewayService.backend = fake;
    final r = await runPispiAndLeave(tester, fake);
    expect(fake.calls.last, 'status abandon');
    expect((r?.state, r?.paymentId), (HostedPaymentState.pending, 'P1'));
  });

  testWidgets('leaving when the last status read fails is pending, never cancelled', (tester) async {
    final fake = _Fake()..fail = true;
    HostedGatewayService.backend = fake;
    final r = await runPispiAndLeave(tester, fake);
    expect(r?.state, HostedPaymentState.pending);
  });

  for (final opened in [true, false]) {
    testWidgets('PI-SPI: leaving while the request is still being sent waits for it: ${opened ? 'opened, so pending with its reference' : 'refused, so cancelled'}', (tester) async {
      final fake = _Fake()..hold = Completer<HostedPayinStart>();
      HostedGatewayService.backend = fake;
      HostedPayinResult? result;
      bool closed = false;
      await tester.pumpWidget(GetMaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await Navigator.of(context).push<HostedPayinResult>(MaterialPageRoute(
                  builder: (_) => HostedPayinScreen(
                    request: const {'gateway': 'pispi', 'amount': 5000, 'currency': 'XOF', 'customer': {}},
                    title: 'PI-SPI',
                    backend: fake,
                    pollEvery: const Duration(seconds: 3),
                  ),
                ));
                closed = true;
              },
              child: const Text('pay'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('pay'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '3f2b8c1e-9a4d-4e6f-8b2a-1c5d7e9f0a3b');
      await tester.tap(find.byType(FilledButton));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Cancel Payment'), findsOneWidget, reason: 'asked: a request is on its way');
      await tester.tap(find.text('Yes'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(closed, isFalse, reason: 'not decided before the request\'s answer');
      if (opened) {
        fake.hold!.complete(const HostedPayinStart(paymentId: 'P1', action: 'PENDING'));
      } else {
        fake.hold!.completeError(const HostedPaymentException('gateway_refused'));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(closed, isTrue);
      if (opened) {
        expect(fake.calls.last, 'status abandon');
        expect((result?.state, result?.paymentId), (HostedPaymentState.pending, 'P1'));
      } else {
        expect(fake.calls.where((c) => c.startsWith('status')), isEmpty);
        expect(result?.state, HostedPaymentState.cancelled);
      }
      expect(find.text('Cancel Payment'), findsNothing);
    });
  }
}
