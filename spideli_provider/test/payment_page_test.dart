// Spec F27 §5: a gateway's page opened inside the app.
import 'dart:async';

import 'package:spideliprovider/payment/payment_page.dart';
import 'package:spideliprovider/payment/paystack/paystack_url_genrater.dart';
import 'package:spideliprovider/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:webview_flutter/webview_flutter.dart';

class _Page extends StatefulWidget {
  final Future<PaymentAnswer> Function()? gateway;

  const _Page({this.gateway});

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> with PaymentPage<_Page> {
  @override
  void initState() {
    super.initState();
    openPage();
  }

  @override
  Future<void> loadPage(WebViewController web) async {}

  @override
  Future<PaymentAnswer>? askGateway() => widget.gateway?.call();

  @override
  NavigationDecision onNavigation(String url) {
    if (url.endsWith('/success')) {
      closePage<bool>(true);
      return NavigationDecision.prevent;
    }
    return NavigationDecision.navigate;
  }

  @override
  Widget build(BuildContext context) => Scaffold(body: pageView(context));
}

void main() {
  setUp(() => PaymentPage.webViews = false);
  tearDown(() {
    PaymentPage.webViews = true;
    NetworkMonitor.offline.value = false;
  });

  Object? result = 'open';

  Future<_PageState> open(WidgetTester tester, {Future<PaymentAnswer> Function()? gateway}) async {
    result = 'open';
    await tester.pumpWidget(GetMaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => result = await Navigator.of(context).push<dynamic>(MaterialPageRoute<dynamic>(builder: (_) => _Page(gateway: gateway))),
            child: const Text('pay'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('pay'));
    await tester.pumpAndSettle();
    return tester.state<_PageState>(find.byType(_Page));
  }

  final panel = find.byType(ConnectionLostPanel);

  testWidgets('a load error shows the panel; "Try again" loads the address that failed, not the start', (tester) async {
    final page = await open(tester);
    page.pageStarted('https://pay.example/start');
    page.pageFinished('https://pay.example/start');
    page.navigationRequest('https://bank.example/3ds', isMainFrame: true);
    page.loadError(url: 'https://bank.example/3ds', code: -2);
    page.pageFinished('https://bank.example/3ds');
    await tester.pump();
    expect(panel, findsOneWidget, reason: 'the error page that "finishes" does not hide it');
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    expect(panel, findsNothing);
    expect(page.address, Uri.parse('https://bank.example/3ds'));
    page.pageStarted('https://bank.example/3ds');
    page.pageFinished('https://bank.example/3ds');
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('a reload without an answer ends in the panel after 60 seconds, and a late page still shows', (tester) async {
    final page = await open(tester);
    page.loadError(url: 'https://pay.example/start', code: -2);
    await tester.pump();
    page.retryPage();
    await tester.pump(const Duration(seconds: 59));
    expect(panel, findsNothing);
    await tester.pump(const Duration(seconds: 2));
    expect(panel, findsOneWidget);
    page.pageFinished('https://pay.example/start');
    await tester.pump();
    expect(panel, findsNothing);
  });

  testWidgets('a server error of the page is a failed load, in both orders; of one of its parts, or below 500, it is not', (tester) async {
    final page = await open(tester);
    // Android: the error before the start, with its address.
    page.httpError(503, Uri.parse('https://pay.example/start'));
    page.pageStarted('https://pay.example/start');
    page.pageFinished('https://pay.example/start');
    await tester.pump();
    expect(panel, findsOneWidget);
    page.retryPage();
    // iOS: after the start, without an address.
    page.pageStarted('https://pay.example/start');
    page.httpError(502, null);
    page.pageFinished('https://pay.example/start');
    await tester.pump();
    expect(panel, findsOneWidget);
    page.retryPage();
    page.pageStarted('https://pay.example/start');
    page.httpError(404, Uri.parse('https://pay.example/start'));
    page.httpError(500, Uri.parse('https://pay.example/logo.png'));
    page.pageFinished('https://pay.example/start');
    page.httpError(500, null);
    await tester.pump();
    expect(panel, findsNothing);
  });

  testWidgets('a stopped load, or a link to another app, is no lost connection', (tester) async {
    final page = await open(tester);
    page.loadError(url: 'https://pay.example/start', code: -999);
    page.loadError(url: 'https://pay.example/start', code: 102);
    page.loadError(url: 'gopay://pay', code: -10);
    page.loadError(code: -10, type: WebResourceErrorType.unsupportedScheme);
    await tester.pump();
    expect(panel, findsNothing);
  });

  testWidgets('the success address counts, the panel up or not, and only once', (tester) async {
    final page = await open(tester);
    page.loadError(url: 'https://pay.example/start', code: -2);
    expect(page.navigationRequest('https://pay.example/success', isMainFrame: true), NavigationDecision.prevent);
    expect(page.navigationRequest('https://pay.example/success', isMainFrame: true), NavigationDecision.prevent);
    await tester.pumpAndSettle();
    expect(result, isTrue);
    expect(find.text('pay'), findsOneWidget);
  });

  testWidgets('leaving a page that cannot be asked about: not paid, unless the connection was lost once it was reached', (tester) async {
    var page = await open(tester);
    page.loadError(url: 'https://pay.example/start', code: -2);
    unawaited(page.leavePage());
    await tester.pumpAndSettle();
    expect(result, isFalse, reason: 'it never opened: nothing can have been paid');
    page = await open(tester);
    page.pageFinished('https://pay.example/start');
    unawaited(page.leavePage());
    await tester.pumpAndSettle();
    expect(result, isFalse);
    page = await open(tester);
    page.pageFinished('https://pay.example/start');
    page.loadError(url: 'https://bank.example/3ds', code: -2);
    unawaited(page.leavePage());
    await tester.pumpAndSettle();
    expect(result, isNull);
    page = await open(tester);
    page.pageFinished('https://pay.example/start');
    NetworkMonitor.offline.value = true;
    unawaited(page.leavePage());
    await tester.pumpAndSettle();
    expect(result, isNull);
  });

  for (final (PaymentAnswer? answer, bool? expected) in [
    (PaymentAnswer.paid, true),
    (PaymentAnswer.notPaid, false),
    (PaymentAnswer.open, false),
    (PaymentAnswer.unknown, null),
    (null, null),
  ]) {
    testWidgets('leaving asks the gateway once: ${answer?.name ?? 'no answer'}', (tester) async {
      int asked = 0;
      final page = await open(tester, gateway: () {
        asked++;
        return answer == null ? Completer<PaymentAnswer>().future : Future.value(answer);
      });
      unawaited(page.leavePage());
      await tester.pump(PaymentPage.askLimit + const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(asked, 1);
      expect(result, expected);
    });
  }

  testWidgets('polling survives errors and ends after 10 minutes: not known', (tester) async {
    int asked = 0;
    final page = await open(tester, gateway: () async {
      asked++;
      throw TimeoutException('no answer');
    });
    page.pollPayment(const Duration(seconds: 30));
    await tester.pump(const Duration(minutes: 9));
    expect(asked, greaterThan(10));
    expect(result, 'open');
    await tester.pump(const Duration(minutes: 1, seconds: 1));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });

  testWidgets('paid while "Cancel Payment" is open: the question and the page both close, paid', (tester) async {
    PaymentAnswer answer = PaymentAnswer.open;
    final page = await open(tester, gateway: () async => answer);
    page.pollPayment(const Duration(seconds: 3));
    unawaited(page.confirmLeave(question: 'Cancel Payment?'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    answer = PaymentAnswer.paid;
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(result, isTrue);
    expect(find.text('pay'), findsOneWidget);
  });

  testWidgets('back from the gateway: its answer decides, waited for 90 seconds at most', (tester) async {
    PaymentAnswer answer = PaymentAnswer.unknown;
    var page = await open(tester, gateway: () async => answer);
    page.confirmPayment();
    await tester.pump();
    expect(find.text('Confirming your payment…'), findsOneWidget);
    answer = PaymentAnswer.paid;
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(result, isTrue);
    answer = PaymentAnswer.unknown;
    page = await open(tester, gateway: () async => answer);
    page.confirmPayment();
    for (int i = 0; i < 31; i++) {
      await tester.pump(const Duration(seconds: 3));
    }
    await tester.pumpAndSettle();
    expect(result, isNull);
  });

  test('the status of a return address: pending is not "not paid"', () {
    bool? of(String query) => PaymentPage.returnStatus(Uri.parse('https://spideli.com/admin/payment/success$query'), silent: false);
    expect([of('?status=successful'), of('?status=approved'), of('?status=completed')], everyElement(isTrue));
    expect([of('?status=cancelled'), of('?status=rejected'), of('')], everyElement(isFalse));
    expect([of('?status=pending'), of('?status=in_process')], everyElement(isNull));
  });

  test('Paystack: paid only by the transaction itself; under way or unreadable is not known', () {
    expect(PayStackURLGen.stateOf({'status': true, 'data': {'status': 'success'}}), PaymentAnswer.paid);
    expect(PayStackURLGen.stateOf({'status': true, 'data': {'status': 'failed'}}), PaymentAnswer.notPaid);
    expect(PayStackURLGen.stateOf({'status': true, 'message': 'Verification successful', 'data': {'status': 'abandoned'}}), PaymentAnswer.open);
    expect(PayStackURLGen.stateOf({'status': true, 'data': {'status': 'pending'}}), PaymentAnswer.unknown);
    expect(PayStackURLGen.stateOf('not json'), PaymentAnswer.unknown);
  });

  test('PayFast without an answer: a page that posts the same form, escaped', () {
    final String html = PayStackURLGen.formPage('https://www.payfast.co.za/eng/process', {'amount': '10', 'name_first': '"><b>', 'email_address': null});
    expect(html, contains('action="https:&#47;&#47;www.payfast.co.za&#47;eng&#47;process"'));
    expect(html, contains('name="amount" value="10"'));
    expect(html.contains('"><b>'), isFalse);
  });
}
