// F14 (APP-SPEC-F14-FINANCE-TOPUP-GATEWAYS): "Add money" with MyCoolPay,
// MyPVIT, Sebpay or PI-SPI runs on the website. The request the app writes
// is the one finance/rules-test/test/topups.test.js accepts.
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/screen_ui/finance/finance_topup_screen.dart';
import 'package:customer/screen_ui/finance/finance_widgets.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_payment_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/finance_topup_rules.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:webview_flutter/webview_flutter.dart' show NavigationDecision;

void main() {
  group('which gateways, and where (spec section 1)', () {
    test('the five #92 gateways run on the website; the others stay in the app', () {
      expect(FinanceTopups.gateways, {'mycoolpay', 'mypvit', 'sebpay_cm', 'sebpay_gn', 'pispi'});
      for (final g in ['stripe', 'paypal', 'flutterwave', 'orange_money', 'wallet', null]) {
        expect(FinanceTopups.isWebsite(g), isFalse, reason: '$g');
      }
    });

    test('method families and currencies of the spec table', () {
      Set<String> fam(String k) => FinanceGateways.of(k)!.families;
      expect(fam('mycoolpay'), {'mobile_money', 'card'});
      expect(fam('mypvit'), {'mobile_money', 'card'}, reason: 'MyPVIT also takes Visa / Mastercard');
      expect(fam('sebpay_cm'), {'mobile_money'});
      expect(fam('sebpay_gn'), {'mobile_money'});
      expect(fam('pispi'), {'mobile_money'});
      expect(FinanceGateways.of('sebpay_gn')!.currencies, {'GNF'});
      expect(FinanceGateways.of('pispi')!.currencies, {'XOF'});
      expect(FinanceGateways.of('mypvit')!.currencies, {'XAF'});
    });

    test('listed only with a method family the region offers, in the region\'s own currency (review)', () {
      final pispi = FinanceGateways.of('pispi')!;
      final mypvit = FinanceGateways.of('mypvit')!;
      expect(FinanceTopups.familyOffered(pispi, ['mobile_money']), isTrue);
      expect(FinanceTopups.familyOffered(pispi, ['card']), isFalse, reason: 'PI-SPI is mobile money: the rules would refuse it');
      expect(FinanceTopups.familyOffered(mypvit, ['card']), isTrue, reason: 'MyPVIT takes cards');
      expect(FinanceTopups.familyOffered(mypvit, ['wave', 'paypal']), isFalse);
      expect(FinanceTopups.currencyOk('XOF', 'XOF'), isTrue);
      expect(FinanceTopups.currencyOk('EUR', 'XOF'), isFalse, reason: 'another currency of the wallet: the website takes the region\'s only');
      expect(FinanceTopups.currencyOk('XOF', null), isFalse, reason: 'no Finance region known');
    });

    test('not listed at all where the region\'s currency is not one it takes (phone test, 17 Nov 2026)', () {
      FinanceGateway g(String k) => FinanceGateways.of(k)!;
      const mm = ['mobile_money', 'card'];
      expect(FinanceTopups.listed(g('sebpay_cm'), mm, 'XAF'), isTrue);
      expect(FinanceTopups.listed(g('sebpay_gn'), mm, 'XAF'), isFalse, reason: 'Sebpay Guinée takes GNF: it showed greyed in Cameroon beside Sebpay Cameroun');
      expect(FinanceTopups.listed(g('sebpay_gn'), mm, 'GNF'), isTrue);
      expect(FinanceTopups.listed(g('mycoolpay'), mm, 'INR'), isFalse, reason: 'India: no website gateway takes INR, the sheet says none is available');
      expect(FinanceTopups.listed(g('pispi'), mm, 'XOF'), isTrue);
      expect(FinanceTopups.listed(g('pispi'), ['card'], 'XOF'), isFalse, reason: 'the family still decides');
      expect(FinanceTopups.listed(g('mypvit'), mm, null), isFalse, reason: 'no Finance region known');
      expect(FinanceTopups.takesRegionCurrency(g('mypvit'), 'XAF'), isTrue);
      // Listed in an XAF region, it stays greyed for a top-up in EUR (the customer can switch back).
      expect(FinanceTopups.currencyOk('EUR', 'XAF'), isFalse);
    });

    test('switched on (isEnabled or enable), and regionIds empty or naming the region', () {
      expect(FinanceTopups.offeredIn({'isEnabled': true}, 'yde'), isTrue);
      expect(FinanceTopups.offeredIn({'enable': true, 'regionIds': []}, 'yde'), isTrue);
      expect(FinanceTopups.offeredIn({'isEnabled': true, 'regionIds': ['yde', 'dla']}, 'yde'), isTrue);
      expect(FinanceTopups.offeredIn({'isEnabled': true, 'regionIds': ['dla']}, 'yde'), isFalse);
      expect(FinanceTopups.offeredIn({'isEnabled': false, 'enable': false}, 'yde'), isFalse);
      expect(FinanceTopups.offeredIn({}, 'yde'), isFalse);
      expect(FinanceTopups.offeredIn(null, 'yde'), isFalse, reason: 'no settings document');
      expect(FinanceTopups.offeredIn({'isEnabled': true}, null), isFalse, reason: 'no region');
      expect(FinanceTopups.offeredIn({'isEnabled': 'true'}, 'yde'), isTrue, reason: 'as the rules read it: true, "true" or 1');
      expect(FinanceTopups.offeredIn({'enable': 1}, 'yde'), isTrue);
      expect(FinanceTopups.offeredIn({'isEnabled': true, 'regionIds': 'yde'}, 'dla'), isTrue, reason: 'not a list: every region, as the rules read it');
      // The app's own rule for calling PI-SPI itself (sandbox only) does not apply: the website runs it.
      expect(FinanceTopups.offeredIn({'isEnabled': true, 'isSandbox': false, 'gateway': 'pispi'}, 'dkr'), isTrue);
    });
  });

  group('the request and its status (spec section 2)', () {
    test('the request is exactly the spec\'s fields, status created, server time', () {
      final r = FinanceTopups.request(uid: 'amina', regionId: 'dkr', gateway: 'pispi', amount: 1000, currency: 'XOF');
      expect(r.keys.toSet(), {'userId', 'regionId', 'gateway', 'amount', 'currency', 'status', 'createdAt'});
      expect((r['userId'], r['regionId'], r['gateway'], r['amount'], r['currency'], r['status']), ('amina', 'dkr', 'pispi', 1000, 'XOF', 'created'));
      expect(r['createdAt'], FieldValue.serverTimestamp());
    });

    test('the website page and the id rule', () {
      expect(FinanceTopups.page('Ab12Cd34Ef56Gh78Ij90').toString(), 'https://spideli.com/finance/topup/Ab12Cd34Ef56Gh78Ij90');
      expect(FinanceTopups.validId('Ab12Cd34Ef56Gh78Ij90'), isTrue, reason: 'a Firestore auto id (20 characters)');
      expect(FinanceTopups.validId('short'), isFalse);
      expect(FinanceTopups.validId('a/b-cdefgh'), isFalse);
      expect(FinanceTopups.validId('stripe_pi_FAKE000001'), isFalse, reason: 'never a payment_receipts id ({method}_{reference}) (review)');
    });

    test('the website\'s own page, never the gateway\'s: an error answer there offers Retry (phone test)', () {
      const id = 'Ab12Cd34Ef56Gh78Ij90';
      expect(FinanceTopups.isPage(FinanceTopups.page(id), id), isTrue);
      expect(FinanceTopups.isPage(Uri.parse('https://www.spideli.com/finance/topup/$id'), id), isTrue);
      expect(FinanceTopups.isPage(Uri.parse('https://spideli.com/finance/topup/$id/?lang=fr'), id), isTrue);
      expect(FinanceTopups.isPage(Uri.parse('http://spideli.com/finance/topup/$id'), id), isFalse);
      expect(FinanceTopups.isPage(Uri.parse('https://spideli.com/finance/topup/Zz99Yy88Xx77Ww66Vv55'), id), isFalse, reason: 'another request');
      expect(FinanceTopups.isPage(Uri.parse('https://spideli.com/finance/topup/$id/return'), id), isFalse);
      expect(FinanceTopups.isPage(Uri.parse('https://pay.mycoolpay.example/checkout/$id'), id), isFalse, reason: "the gateway's page shows its own answer");
      expect(FinanceTopups.isPage(Uri.parse('https://spideli.com.evil.example/finance/topup/$id'), id), isFalse);
      expect(FinanceTopups.isPage(null, id), isFalse);
    });

    test('the panel with Retry only for a page that could not be opened, on Android and iOS (review)', () {
      const id = 'Ab12Cd34Ef56Gh78Ij90';
      final page = FinanceTopups.page(id);
      final gateway = Uri.parse('https://pay.mycoolpay.example/checkout/$id');
      bool e(int status, {Uri? uri, Uri? started, bool shown = false}) => FinanceTopups.pageError(status: status, uri: uri, started: started, shown: shown, id: id);
      expect(e(404, uri: page), isTrue, reason: 'Android: the answer names the page (not uploaded yet, or the request unknown)');
      expect(e(404, started: page), isTrue, reason: 'iOS names nothing: the page the browser started stands in');
      expect(e(500, uri: page), isTrue);
      expect(e(503, started: page), isTrue);
      for (final refusal in [403, 410, 422, 419, 429, 400]) {
        expect(e(refusal, uri: page), isFalse, reason: '$refusal: the website\'s own answer, which the customer reads');
      }
      expect(e(404, uri: page, shown: true), isFalse, reason: 'once the page was shown, its forms and polls answer for themselves');
      expect(e(404, started: gateway), isFalse, reason: "iOS on the gateway's page: its answer is shown");
      expect(e(404, uri: Uri.parse('https://spideli.com/favicon.ico'), started: page), isFalse, reason: 'Android: an image of the page');
      expect(e(200, uri: page), isFalse);
    });

    test('a failed top-up keeps the website\'s reason for the Wallet tab (review)', () {
      expect(FinanceTopups.failureReason({'status': 'failed', 'failureReason': '  Balance too low. '}), 'Balance too low.');
      expect(FinanceTopups.failureReason({'status': 'failed', 'failureReason': ' '}), isNull);
      expect(FinanceTopups.failureReason({'status': 'failed'}), isNull);
      expect(FinanceTopups.failureReason({'status': 'paying', 'failureReason': 'x'}), isNull, reason: 'only once it failed');
    });

    test('the same page whatever its case, trailing slash or fragment; loads only replaced or stopped are not failures (review)', () {
      final page = FinanceTopups.page('Ab12Cd34Ef56Gh78Ij90');
      expect(FinanceTopups.sameAddress(page, Uri.parse('https://SPIDELI.com/finance/topup/Ab12Cd34Ef56Gh78Ij90/#top')), isTrue);
      expect(FinanceTopups.sameAddress(page, Uri.parse('https://spideli.com/finance/topup/Ab12Cd34Ef56Gh78Ij90?lang=fr')), isFalse, reason: 'another address');
      expect(FinanceTopups.sameAddress(page, Uri.parse('https://pay.mycoolpay.example/checkout/1')), isFalse);
      expect(FinanceTopups.sameAddress(page, null), isFalse);
      expect([for (final c in [-999, 102]) FinanceTopups.cancelledLoad(c)], [true, true], reason: 'iOS: replaced by another load; an app link kept out of the browser');
      expect([for (final c in [-1009, -1001, -2, -6, 0]) FinanceTopups.cancelledLoad(c)], [false, false, false, false, false], reason: 'offline, timed out, host or connection errors');
    });

    test('client point 64: a load that timed out is told apart from one that got no answer at all', () {
      expect([for (final c in [-1001, -8]) FinanceTopups.timedOutLoad(c)], [true, true], reason: "iOS's NSURLErrorTimedOut, Android's ERROR_TIMEOUT: the website may be at work on it");
      expect([for (final c in [-1009, -1003, -1004, -1005, -2, -6, 0, -999, 102]) FinanceTopups.timedOutLoad(c)], everyElement(isFalse),
          reason: 'offline, host or connection errors, and the loads only replaced or stopped');
    });

    test('the Add money sheet lists a website gateway only where it takes the region\'s currency (phone test, the sheet\'s own listing)', () {
      const methods = ['mobile_money', 'card'];
      const enabled = {'mycoolpay', 'mypvit', 'sebpay_cm', 'sebpay_gn'};
      final xaf = FinancePaySheet.listedOptions(methods, 1500, 'XAF', enabled: enabled, website: true, regionCurrency: 'XAF');
      expect([for (final o in xaf) o.gateway], ['mycoolpay', 'mypvit', 'sebpay_cm'], reason: 'no greyed Sebpay Guinee beside Sebpay Cameroun');
      expect(xaf.every((o) => o.unavailable == null), isTrue);
      final eur = FinancePaySheet.listedOptions(methods, 1000, 'EUR', enabled: enabled, website: true, regionCurrency: 'XAF');
      expect([for (final o in eur) o.gateway], ['mycoolpay', 'mypvit', 'sebpay_cm']);
      expect(eur.every((o) => o.unavailable != null), isTrue, reason: 'greyed for EUR: the customer can switch back to XAF');
      expect(FinancePaySheet.listedOptions(methods, 10000, 'INR', enabled: enabled, website: true, regionCurrency: 'INR'), isEmpty,
          reason: 'India: "No payment method is available in your region."');
      final other = FinancePaySheet.listedOptions(methods, 1500, 'XAF', enabled: enabled, regionCurrency: 'XAF');
      expect({for (final o in other) o.gateway}, enabled, reason: "another Finance payment keeps the in-app #92 sheet as it was");
    });

    test('the Wallet tab\'s rows: a chip that fits, and no + once the payment failed (phone test)', () {
      expect(FinanceTopups.chipLabel(TopupStatus.failed), 'Not completed', reason: '"Payment not completed" was cut in the chip');
      expect(FinanceTopups.chipLabel(TopupStatus.paying), 'Payment in progress');
      expect(FinanceTopups.chipLabel(TopupStatus.paidNotCredited), 'Payment received');
      expect(FinanceTopups.amountText(TopupStatus.failed, 2000, 'XAF'), FinanceMoney.format(2000, 'XAF'));
      expect(FinanceTopups.amountText(TopupStatus.failed, 2000, 'XAF').contains('+'), isFalse, reason: 'nothing came in');
      expect(FinanceTopups.amountText(TopupStatus.paying, 1000, 'XAF'), FinanceMoney.signed(1000, 'XAF'));
      expect(FinanceTopups.amountText(TopupStatus.paidNotCredited, 3000, 'XAF'), FinanceMoney.signed(3000, 'XAF'));
    });

    test('final statuses close the browser; each status says what it means', () {
      expect([for (final s in TopupStatus.values) if (s.isFinal) s.key], ['completed', 'failed', 'paid_not_credited']);
      expect(TopupStatus.of('paid_not_credited'), TopupStatus.paidNotCredited);
      expect(TopupStatus.of('nope'), isNull);
      const reassure = 'If you paid, the money reaches your wallet once the payment is confirmed.';
      expect((FinanceTopups.title(TopupStatus.paying), FinanceTopups.message(TopupStatus.paying)), ('Payment in progress', reassure), reason: 'left while paying: the reassurance (review)');
      expect((FinanceTopups.title(null), FinanceTopups.message(null)), ('Payment not confirmed', reassure), reason: 'no status read: unknown, hedged');
      expect((FinanceTopups.title(TopupStatus.created), FinanceTopups.message(TopupStatus.created)), ('Payment not completed', 'The payment was not started.'),
          reason: 'spec: created = not opened, never "in progress" (review)');
      expect(FinanceTopups.message(TopupStatus.failed), 'The payment did not go through. You were not charged.');
      expect(FinanceTopups.message(TopupStatus.paidNotCredited), 'We received your payment; our team will add it to your wallet.');
      expect([for (final s in [TopupStatus.paying, TopupStatus.paidNotCredited, TopupStatus.failed]) FinanceTopups.chip(s)], ['processing', 'pending', 'failed'],
          reason: 'in progress, needs the team, failed: never the grey "closed" chip (review)');
    });

    test('the Wallet tab lists what is still open, and a failure for a day (review)', () {
      final now = DateTime(2026, 11, 17, 12);
      bool shown(String status, Duration age) => FinanceTopups.shown({'status': status}, now, now.subtract(age));
      expect(shown('paying', const Duration(minutes: 30)), isTrue);
      expect(shown('paying', const Duration(hours: 3)), isFalse, reason: 'abandoned at the gateway: not "in progress" forever');
      expect(shown('paid_not_credited', const Duration(days: 30)), isTrue, reason: 'money owed: until the team credits it');
      expect(shown('failed', const Duration(hours: 5)), isTrue, reason: 'the customer who left sees why');
      expect(shown('failed', const Duration(days: 2)), isFalse);
      expect(shown('created', Duration.zero), isFalse, reason: 'never opened: nothing to follow');
      expect(shown('completed', Duration.zero), isFalse, reason: 'in the history as a deposit');
      expect(FinanceTopups.shown({'status': 'paying'}, now, null), isFalse, reason: 'no time yet');
      expect(FinanceTopups.listedStatuses, ['paying', 'paid_not_credited', 'failed']);
    });
  });

  group('the in-app browser follows the request (spec section 2, step 5)', () {
    // The "Payment in progress" banner spins: never pumpAndSettle while it shows.
    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
    }

    Future<(Map<String, dynamic>?, bool)> run(WidgetTester tester, StreamController<Map<String, dynamic>?> status, Future<void> Function() during) async {
      Map<String, dynamic>? result;
      bool closed = false;
      await tester.pumpWidget(GetMaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await Navigator.of(context).push<Map<String, dynamic>?>(MaterialPageRoute(
                  builder: (_) => FinanceTopupScreen(topupId: 'Ab12Cd34Ef56Gh78Ij90', title: 'PI-SPI', showWebView: false, status: status.stream),
                ));
                closed = true;
              },
              child: const Text('pay'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('pay'));
      await settle(tester);
      await during();
      return (result, closed);
    }

    testWidgets('the black bar keeps the status bar readable (phone test: its icons vanished)', (tester) async {
      final status = StreamController<Map<String, dynamic>?>();
      await run(tester, status, () async {
        expect(tester.widget<AppBar>(find.byType(AppBar)).systemOverlayStyle, SystemUiOverlayStyle.light);
        status.add({'status': 'completed'});
        await settle(tester);
      });
      unawaited(status.close());
    });

    testWidgets('the back arrow is labelled "Back" for screen readers, in the app\'s language (23 Dec 2026: it had no label)', (tester) async {
      final Locale? before = Get.locale;
      addTearDown(() => Get.locale = before);
      for (final (Locale locale, String back) in [(const Locale('en', 'US'), 'Back'), (const Locale('fr', 'FR'), 'Retour'), (const Locale('ar', 'AR'), 'رجوع')]) {
        final status = StreamController<Map<String, dynamic>?>();
        await tester.pumpWidget(GetMaterialApp(
          key: ValueKey(locale),
          translationsKeys: const {'en_US': enUS, 'fr_FR': frFR, 'ar_AR': arAR},
          locale: locale,
          home: FinanceTopupScreen(topupId: 'Ab12Cd34Ef56Gh78Ij90', title: 'MyPVIT', barTitle: 'Commodities', showWebView: false, status: status.stream),
        ));
        await tester.pump();
        final Finder arrow = find.widgetWithIcon(IconButton, Icons.arrow_back);
        expect(tester.getSemantics(arrow), containsSemantics(label: back, isButton: true, hasTapAction: true), reason: '$locale');
        await tester.pumpWidget(const SizedBox());
        unawaited(status.close());
      }
    });

    testWidgets('the website\'s page not found: the panel, Retry keeps it until the page answers, the page once shown is never covered (review)', (tester) async {
      final status = StreamController<Map<String, dynamic>?>();
      await run(tester, status, () async {
        final s = tester.state<FinanceTopupScreenState>(find.byType(FinanceTopupScreen));
        final page = FinanceTopups.page('Ab12Cd34Ef56Gh78Ij90').toString();
        // Android's order, as seen on the phone (18 Nov 2026): the HTTP error, then started, then finished.
        s.httpError(404, Uri.parse(page));
        s.pageStarted(page);
        s.pageFinished(page);
        await settle(tester);
        expect(find.text('Could not open the payment page.'), findsOneWidget, reason: 'Android: the error comes before the page starts');
        await tester.tap(find.text('Retry'));
        await tester.pump();
        expect(find.text('Could not open the payment page.'), findsOneWidget, reason: 'no flash of the error page while it reloads');
        expect(find.text('Retry'), findsNothing);
        // iOS's order: started, then the HTTP error (naming no page), then finished.
        s.pageStarted(page);
        s.httpError(500, null);
        s.pageFinished(page);
        await settle(tester);
        expect(find.text('Retry'), findsOneWidget, reason: 'iOS: answered again, Retry is back');
        await tester.tap(find.text('Retry'));
        await tester.pump();
        s.pageStarted(page);
        s.pageFinished(page);
        await settle(tester);
        expect(find.text('Could not open the payment page.'), findsNothing, reason: 'the page loaded');
        s.httpError(422, Uri.parse(page));
        s.httpError(404, Uri.parse(page));
        await settle(tester);
        expect(find.text('Could not open the payment page.'), findsNothing, reason: "the page's own forms and polls answer for themselves");
        status.add({'status': 'completed'});
        await settle(tester);
      });
      unawaited(status.close());
    });

    testWidgets('redirects: the page the browser went to is the one that counts, on Android and iOS (review)', (tester) async {
      final status = StreamController<Map<String, dynamic>?>();
      await run(tester, status, () async {
        final s = tester.state<FinanceTopupScreenState>(find.byType(FinanceTopupScreen));
        final page = FinanceTopups.page('Ab12Cd34Ef56Gh78Ij90').toString();
        const www = 'https://www.spideli.com/finance/topup/Ab12Cd34Ef56Gh78Ij90';
        // Android: the page redirects to its www address, which answers 404. The cancelled step reports a finish of its own.
        s.pageStarted(page);
        expect(s.navigationRequest(www, isMainFrame: true), NavigationDecision.navigate);
        s.pageFinished(page);
        s.httpError(404, Uri.parse(www));
        s.pageStarted(www);
        s.pageFinished(www);
        await settle(tester);
        expect(find.text('Could not open the payment page.'), findsOneWidget, reason: 'the cancelled step never counted as the page shown');
        status.add({'status': 'completed'});
        await settle(tester);
      });
      final status2 = StreamController<Map<String, dynamic>?>();
      await run(tester, status2, () async {
        final s = tester.state<FinanceTopupScreenState>(find.byType(FinanceTopupScreen));
        final page = FinanceTopups.page('Ab12Cd34Ef56Gh78Ij90').toString();
        // iOS: the page sends the customer to the gateway, whose own error answer names no address.
        expect(s.navigationRequest(page, isMainFrame: true), NavigationDecision.navigate);
        s.pageStarted(page);
        expect(s.navigationRequest('https://pay.mypvit.example/checkout/77', isMainFrame: true), NavigationDecision.navigate);
        expect(s.navigationRequest('https://frames.example/widget', isMainFrame: false), NavigationDecision.navigate);
        s.httpError(500, null);
        s.pageFinished('https://pay.mypvit.example/checkout/77');
        await settle(tester);
        expect(find.text('Could not open the payment page.'), findsNothing, reason: "the gateway's own answer is shown");
        status2.add({'status': 'completed'});
        await settle(tester);
      });
      unawaited(status.close());
      unawaited(status2.close());
    });

    testWidgets('iOS: a load only replaced or stopped never covers the page; offline does, and its Retry is judged as the first load (review)', (tester) async {
      final status = StreamController<Map<String, dynamic>?>();
      await run(tester, status, () async {
        final s = tester.state<FinanceTopupScreenState>(find.byType(FinanceTopupScreen));
        final page = FinanceTopups.page('Ab12Cd34Ef56Gh78Ij90').toString();
        s.pageStarted(page);
        s.pageFinished(page);
        s.loadError(code: -999);
        s.loadError(code: 102);
        await settle(tester);
        expect(find.text('Could not open the payment page.'), findsNothing, reason: 'a double tap, an app link kept outside');
        s.loadError(code: -1009);
        await settle(tester);
        expect(find.text('Could not open the payment page.'), findsOneWidget, reason: 'offline');
        await tester.tap(find.text('Retry'));
        await tester.pump();
        s.pageStarted(page);
        s.httpError(503, null);
        s.pageFinished(page);
        await settle(tester);
        expect(find.text('Retry'), findsOneWidget, reason: "the website in maintenance: never its bare 503 page, even after the page was shown once");
        status.add({'status': 'completed'});
        await settle(tester);
      });
      unawaited(status.close());
    });

    testWidgets('a refusal page of the website (410, 403) is shown as it is, with its reason (review)', (tester) async {
      final status = StreamController<Map<String, dynamic>?>();
      await run(tester, status, () async {
        final s = tester.state<FinanceTopupScreenState>(find.byType(FinanceTopupScreen));
        final page = FinanceTopups.page('Ab12Cd34Ef56Gh78Ij90').toString();
        s.pageStarted(page);
        s.httpError(410, Uri.parse(page));
        s.httpError(403, null);
        s.pageFinished(page);
        await settle(tester);
        expect(find.text('Could not open the payment page.'), findsNothing);
        status.add({'status': 'completed'});
        await settle(tester);
      });
      unawaited(status.close());
    });

    testWidgets('leaving: the website\'s own last word decides what the customer is told (review)', (tester) async {
      final status = StreamController<Map<String, dynamic>?>();
      Map<String, dynamic>? result;
      await tester.pumpWidget(GetMaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await Navigator.of(context).push<Map<String, dynamic>?>(MaterialPageRoute(
                  builder: (_) => FinanceTopupScreen(
                    topupId: 'Ab12Cd34Ef56Gh78Ij90',
                    title: 'PI-SPI',
                    showWebView: false,
                    status: status.stream,
                    readNow: () async => {'status': 'paying'},
                  ),
                ));
              },
              child: const Text('pay'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('pay'));
      await settle(tester);
      status.add({'status': 'created'});
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_back));
      await settle(tester);
      await tester.tap(find.text('Leave'));
      await settle(tester);
      expect(result?['status'], 'paying', reason: 'the website had just started it: never "not started"');
      unawaited(status.close());
    });

    testWidgets('leaving: a page dialog never opens over the re-read, and the screen itself closes (review)', (tester) async {
      final status = StreamController<Map<String, dynamic>?>();
      final read = Completer<Map<String, dynamic>?>();
      Map<String, dynamic>? result;
      bool closed = false;
      await tester.pumpWidget(GetMaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await Navigator.of(context).push<Map<String, dynamic>?>(MaterialPageRoute(
                  builder: (_) => FinanceTopupScreen(topupId: 'Ab12Cd34Ef56Gh78Ij90', title: 'PI-SPI', showWebView: false, status: status.stream, readNow: () => read.future),
                ));
                closed = true;
              },
              child: const Text('pay'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('pay'));
      await settle(tester);
      status.add({'status': 'paying'});
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_back));
      await settle(tester);
      await tester.tap(find.text('Leave'));
      await tester.pump();
      final s = tester.state<FinanceTopupScreenState>(find.byType(FinanceTopupScreen));
      unawaited(s.pageAlert('Accept the request in your bank app'));
      await tester.pump();
      expect(find.byType(AlertDialog), findsNothing, reason: 'the customer is leaving');
      read.complete({'status': 'paying'});
      await settle(tester);
      expect((closed, result?['status']), (true, 'paying'));
      expect(find.text('pay'), findsOneWidget, reason: 'back on the screen under it, nothing left open');
      unawaited(status.close());
    });

    testWidgets('closing gives the status bar back to the theme (review: light icons stayed over the cab map)', (tester) async {
      final status = StreamController<Map<String, dynamic>?>();
      await run(tester, status, () async {
        expect(SystemChrome.latestStyle, SystemUiOverlayStyle.light, reason: 'light icons on the black bar');
        status.add({'status': 'completed'});
        await settle(tester);
      });
      await settle(tester);
      expect(SystemChrome.latestStyle, SystemUiOverlayStyle.dark, reason: "the theme's, under a screen with no bar of its own");
      unawaited(status.close());
    });

    testWidgets('created, then paying (banner), then completed: closes with the request', (tester) async {
      final status = StreamController<Map<String, dynamic>?>();
      final (r, closed) = await run(tester, status, () async {
        status.add({'status': 'created'});
        await tester.pump();
        expect(find.text('Payment in progress'), findsNothing);
        status.add({'status': 'paying'});
        await tester.pump();
        expect(find.text('Payment in progress'), findsOneWidget);
        status.add({'status': 'completed', 'ledgerReference': 'SPF-261117-ABC234'});
        await settle(tester);
      });
      expect(closed, isTrue);
      expect(r?['status'], 'completed');
      unawaited(status.close());
    });

    testWidgets('failed and paid_not_credited close too, with the reason', (tester) async {
      for (final s in ['failed', 'paid_not_credited']) {
        final status = StreamController<Map<String, dynamic>?>();
        final (r, closed) = await run(tester, status, () async {
          status.add({'status': s, 'failureReason': 'refused'});
          await settle(tester);
        });
        expect((closed, r?['status'], r?['failureReason']), (true, s, 'refused'));
        unawaited(status.close());
      }
    });

    testWidgets('leaving asks first; the request\'s last word comes back (it may still complete)', (tester) async {
      final status = StreamController<Map<String, dynamic>?>();
      final (r, closed) = await run(tester, status, () async {
        status.add({'status': 'paying'});
        await tester.pump();
        await tester.tap(find.byIcon(Icons.arrow_back));
        await settle(tester);
        expect(find.text('Leave the payment?'), findsOneWidget);
        await tester.tap(find.text('Stay'));
        await settle(tester);
        expect(find.byType(FinanceTopupScreen), findsOneWidget, reason: 'stayed');
        await tester.tap(find.byIcon(Icons.arrow_back));
        await settle(tester);
        await tester.tap(find.text('Leave'));
        await settle(tester);
      });
      expect((closed, r?['status']), (true, 'paying'));
      unawaited(status.close());
    });

    testWidgets('completed while "Leave the payment?" is open: the question goes, the result comes back', (tester) async {
      final status = StreamController<Map<String, dynamic>?>();
      final (r, closed) = await run(tester, status, () async {
        await tester.tap(find.byIcon(Icons.arrow_back));
        await settle(tester);
        expect(find.text('Leave the payment?'), findsOneWidget);
        status.add({'status': 'completed'});
        await settle(tester);
      });
      expect((closed, r?['status']), (true, 'completed'));
      expect(find.text('Leave the payment?'), findsNothing);
      unawaited(status.close());
    });

    testWidgets('client point 64: offline before the page ever opened: the wifi panel, no "not charged" line, and Back (the phone\'s too) leaves without the question', (tester) async {
      final status = StreamController<Map<String, dynamic>?>();
      final (r, closed) = await run(tester, status, () async {
        status.add({'status': 'created'});
        await tester.pump();
        final s = tester.state<FinanceTopupScreenState>(find.byType(FinanceTopupScreen));
        s.loadError(code: -1009);
        await settle(tester);
        expect(find.text('Could not open the payment page.'), findsOneWidget);
        expect(find.byIcon(Icons.wifi_off_rounded), findsOneWidget);
        expect(find.text('This payment page is not available right now. You were not charged.'), findsNothing, reason: 'no answer: the page may well be there');
        expect(find.text('The payment service did not answer. Please try again in a moment.'), findsNothing);
        await tester.binding.handlePopRoute();
        await settle(tester);
        expect(find.text('Leave the payment?'), findsNothing, reason: 'nothing could be paid on a page that never opened');
      });
      expect((closed, r?['status']), (true, 'created'), reason: 'the request\'s last word: "The payment was not started."');
      unawaited(status.close());
    });

    testWidgets('client point 64: a page shown once: a failure after it, or a 404 on Retry, never says "not charged", and leaving still asks', (tester) async {
      final status = StreamController<Map<String, dynamic>?>();
      final (_, closed) = await run(tester, status, () async {
        final s = tester.state<FinanceTopupScreenState>(find.byType(FinanceTopupScreen));
        final page = FinanceTopups.page('Ab12Cd34Ef56Gh78Ij90').toString();
        // Not there at first (404), then Retry opens it: the line goes with the panel.
        s.httpError(404, Uri.parse(page));
        s.pageStarted(page);
        s.pageFinished(page);
        await settle(tester);
        expect(find.text('This payment page is not available right now. You were not charged.'), findsOneWidget);
        await tester.tap(find.text('Retry'));
        await tester.pump();
        s.pageStarted(page);
        s.pageFinished(page);
        await settle(tester);
        expect(find.text('Could not open the payment page.'), findsNothing, reason: 'the page opened');
        expect(find.text('This payment page is not available right now. You were not charged.'), findsNothing);
        s.loadError(code: -1009);
        await settle(tester);
        expect(find.byIcon(Icons.wifi_off_rounded), findsOneWidget);
        await tester.tap(find.byIcon(Icons.arrow_back));
        await settle(tester);
        expect(find.text('Leave the payment?'), findsOneWidget, reason: 'the page was shown: a payment may have started on it');
        await tester.tap(find.text('Stay'));
        await settle(tester);
        await tester.tap(find.text('Retry'));
        await tester.pump();
        // Android's order again: Retry's own load answers 404.
        s.httpError(404, Uri.parse(page));
        s.pageStarted(page);
        s.pageFinished(page);
        await settle(tester);
        expect(find.text('Could not open the payment page.'), findsOneWidget, reason: "Retry's load is judged as the first one");
        expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);
        expect(find.text('This payment page is not available right now. You were not charged.'), findsNothing, reason: 'the page was shown once');
        await tester.tap(find.byIcon(Icons.arrow_back));
        await settle(tester);
        expect(find.text('Leave the payment?'), findsOneWidget);
        await tester.tap(find.text('Leave'));
        await settle(tester);
      });
      expect(closed, isTrue);
      unawaited(status.close());
    });

    testWidgets('client point 64: a load that took too long (the 60 s limit, or the phone\'s own timeout) still asks, even after a 404', (tester) async {
      final status = StreamController<Map<String, dynamic>?>();
      final (r, closed) = await run(tester, status, () async {
        final s = tester.state<FinanceTopupScreenState>(find.byType(FinanceTopupScreen));
        final page = FinanceTopups.page('Ab12Cd34Ef56Gh78Ij90').toString();
        s.httpError(404, Uri.parse(page));
        s.pageStarted(page);
        s.pageFinished(page);
        await settle(tester);
        expect(find.text('This payment page is not available right now. You were not charged.'), findsOneWidget);
        await tester.tap(find.text('Retry'));
        await tester.pump();
        expect(find.text('This payment page is not available right now. You were not charged.'), findsOneWidget, reason: 'the panel stays as it was while Retry reloads');
        await tester.tap(find.byIcon(Icons.arrow_back));
        await settle(tester);
        expect(find.text('Leave the payment?'), findsOneWidget, reason: 'Retry is loading: the page may open');
        await tester.tap(find.text('Stay'));
        await settle(tester);
        s.loadTimedOut();
        await settle(tester);
        expect(find.byIcon(Icons.wifi_off_rounded), findsOneWidget);
        expect(find.text('This payment page is not available right now. You were not charged.'), findsNothing);
        await tester.tap(find.byIcon(Icons.arrow_back));
        await settle(tester);
        expect(find.text('Leave the payment?'), findsOneWidget, reason: 'the website may be at work on it');
        await tester.tap(find.text('Stay'));
        await settle(tester);
        // iOS's own time limit (-1001) is the same.
        await tester.tap(find.text('Retry'));
        await tester.pump();
        s.loadError(code: -1001);
        await settle(tester);
        await tester.tap(find.byIcon(Icons.arrow_back));
        await settle(tester);
        expect(find.text('Leave the payment?'), findsOneWidget);
        await tester.tap(find.text('Stay'));
        await settle(tester);
        status.add({'status': 'completed'});
        await settle(tester);
      });
      expect((closed, r?['status']), (true, 'completed'));
      unawaited(status.close());
    });

    testWidgets('client point 64 (review): a request already at the gateway (one left unfinished is reused for 15 minutes) never reads "not charged", and leaving still asks', (tester) async {
      final status = StreamController<Map<String, dynamic>?>();
      final (r, closed) = await run(tester, status, () async {
        final s = tester.state<FinanceTopupScreenState>(find.byType(FinanceTopupScreen));
        final page = FinanceTopups.page('Ab12Cd34Ef56Gh78Ij90').toString();
        // The page answers 404 before the request's status is read.
        s.httpError(404, Uri.parse(page));
        s.pageStarted(page);
        s.pageFinished(page);
        await settle(tester);
        expect(find.text('This payment page is not available right now. You were not charged.'), findsOneWidget);
        // Then the status: the customer went to the gateway on an earlier visit.
        status.add({'status': 'paying'});
        await settle(tester);
        expect(find.text('Payment in progress'), findsOneWidget);
        expect(find.text('Could not open the payment page.'), findsOneWidget);
        expect(find.text('This payment page is not available right now. You were not charged.'), findsNothing, reason: 'the customer may have paid at the gateway');
        await tester.tap(find.byIcon(Icons.arrow_back));
        await settle(tester);
        expect(find.text('Leave the payment?'), findsOneWidget, reason: 'a payment was started');
        await tester.tap(find.text('Stay'));
        await settle(tester);
        // No answer at all on Retry: the same.
        await tester.tap(find.text('Retry'));
        await tester.pump();
        s.loadError(code: -1009);
        await settle(tester);
        await tester.binding.handlePopRoute();
        await settle(tester);
        expect(find.text('Leave the payment?'), findsOneWidget);
        await tester.tap(find.text('Leave'));
        await settle(tester);
      });
      expect((closed, r?['status']), (true, 'paying'));
      unawaited(status.close());
    });

    // Client point 64: the client reads the app in French; Arabic reads right to
    // left. One language per test (GetX keeps the first language's words).
    for (final (String language, Locale locale, String line) in const [
      ('French', Locale('fr', 'FR'), "Cette page de paiement n'est pas disponible pour le moment. Vous n'avez pas été débité."),
      ('Arabic', Locale('ar', 'AR'), 'صفحة الدفع هذه غير متاحة حاليًا. لم يُخصم منك أي مبلغ.'),
    ]) {
      testWidgets('client point 64: the page not found, in $language on a small phone', (tester) async {
        final Locale? localeBefore = Get.locale;
        final Map<String, Map<String, String>> wordsBefore = {...Get.translations};
        addTearDown(() {
          Get.locale = localeBefore;
          Get.clearTranslations();
          Get.addTranslations(wordsBefore);
        });
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final status = StreamController<Map<String, dynamic>?>();
        await tester.pumpWidget(GetMaterialApp(
          translationsKeys: const {'en_US': enUS, 'fr_FR': frFR, 'ar_AR': arAR},
          locale: locale,
          builder: (context, child) => Directionality(textDirection: locale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr, child: child!),
          home: FinanceTopupScreen(topupId: 'Ab12Cd34Ef56Gh78Ij90', title: 'MyPVIT', showWebView: false, status: status.stream),
        ));
        final s = tester.state<FinanceTopupScreenState>(find.byType(FinanceTopupScreen));
        final page = FinanceTopups.page('Ab12Cd34Ef56Gh78Ij90').toString();
        s.httpError(404, Uri.parse(page));
        s.pageStarted(page);
        s.pageFinished(page);
        await settle(tester);
        final Map<String, String> words = locale.languageCode == 'fr' ? frFR : arAR;
        expect(find.text(words['Could not open the payment page.']!), findsOneWidget);
        expect(find.text(line), findsOneWidget);
        expect(find.text(words['Retry']!), findsOneWidget);
        expect(find.text('This payment page is not available right now. You were not charged.'), findsNothing);
        unawaited(status.close());
      });
    }

    testWidgets('client point 64 (review): large text on a small phone: the panel scrolls, so Retry stays within reach (French, 200 %)', (tester) async {
      final Locale? localeBefore = Get.locale;
      final Map<String, Map<String, String>> wordsBefore = {...Get.translations};
      addTearDown(() {
        Get.locale = localeBefore;
        Get.clearTranslations();
        Get.addTranslations(wordsBefore);
      });
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final status = StreamController<Map<String, dynamic>?>();
      await tester.pumpWidget(GetMaterialApp(
        translationsKeys: const {'en_US': enUS, 'fr_FR': frFR, 'ar_AR': arAR},
        locale: const Locale('fr', 'FR'),
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)), child: child!),
        home: FinanceTopupScreen(topupId: 'Ab12Cd34Ef56Gh78Ij90', title: 'MyPVIT', showWebView: false, status: status.stream),
      ));
      final s = tester.state<FinanceTopupScreenState>(find.byType(FinanceTopupScreen));
      final page = FinanceTopups.page('Ab12Cd34Ef56Gh78Ij90').toString();
      final String retry = frFR['Retry']!;
      s.httpError(404, Uri.parse(page));
      s.pageStarted(page);
      s.pageFinished(page);
      await settle(tester);
      expect(find.text(frFR['This payment page is not available right now. You were not charged.']!), findsOneWidget);
      await tester.ensureVisible(find.text(retry));
      await tester.pump();
      await tester.tap(find.text(retry));
      await tester.pump();
      expect(find.text(retry), findsNothing, reason: 'Retry was reached: it is loading');
      // The tallest panel: a 5xx under the "Payment in progress" banner (iOS's order).
      status.add({'status': 'paying'});
      s.pageStarted(page);
      s.httpError(503, null);
      s.pageFinished(page);
      await settle(tester);
      expect(find.text(frFR['The payment service did not answer. Please try again in a moment.']!), findsOneWidget);
      await tester.ensureVisible(find.text(retry));
      await tester.pump();
      await tester.tap(find.text(retry));
      await tester.pump();
      expect(find.text(retry), findsNothing);
      unawaited(status.close());
    });

    testWidgets('Recent top-ups: a failed one with its reason, no + and a chip that fits; a tap shows it all (phone test, review)', (tester) async {
      final now = Timestamp.now();
      await tester.pumpWidget(GetMaterialApp(
        theme: DsTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: FinanceTopupsInProgress(
              topups: Stream.value([
                {'id': 'a', 'gateway': 'sebpay_cm', 'amount': 2000, 'currency': 'XAF', 'status': 'failed', 'failureReason': '  The Mobile Money balance is too low. ', 'createdAt': now},
                {'id': 'b', 'gateway': 'mypvit', 'amount': 3000, 'currency': 'XAF', 'status': 'paid_not_credited', 'createdAt': now},
              ]),
            ),
          ),
        ),
      ));
      await settle(tester);
      expect(find.textContaining('Reason: The Mobile Money balance is too low.'), findsOneWidget);
      expect(find.text('Not completed'), findsOneWidget);
      expect(find.text('Payment received'), findsOneWidget);
      expect(find.text(FinanceMoney.format(2000, 'XAF')), findsOneWidget, reason: 'nothing came in: no +');
      expect(find.text(FinanceMoney.signed(3000, 'XAF')), findsOneWidget);
      await tester.tap(find.text('Sebpay'));
      await settle(tester);
      expect(find.text('Payment not completed'), findsOneWidget);
      expect(find.text('The payment did not go through. You were not charged.'), findsOneWidget);
      expect(find.text('Reason: The Mobile Money balance is too low.'), findsWidgets);
      await tester.tap(find.text('Done'));
      await settle(tester);
    });

    test('Android intent: links name the app, its package and a web fallback (review)', () {
      final l = FinanceTopups.intentLink('intent://pay?ref=A1#Intent;scheme=orangemoney;package=com.orange.om;S.browser_fallback_url=https%3A%2F%2Fpay.example.com%2Fa%3Fb%3D1;end')!;
      expect(l.app.toString(), 'orangemoney://pay?ref=A1');
      expect(l.package, 'com.orange.om');
      expect(l.fallback.toString(), 'https://pay.example.com/a?b=1');
      expect(FinanceTopups.intentLink('intent://x#Intent;package=com.mtn.momo;end')!.app, isNull, reason: 'no scheme: the store page next');
      expect(FinanceTopups.intentLink('intent://x#Intent;scheme=om;S.browser_fallback_url=javascript%3Aalert(1);end')!.fallback, isNull, reason: 'a web page only');
      expect(FinanceTopups.intentLink('https://checkout.mypvit.pro/x'), isNull);
      expect(FinanceTopups.intentLink('tel:+237600000000'), isNull);
    });

    test('links to other apps open outside; web pages stay inside', () {
      final s = FinanceTopupScreenState();
      expect(s.onNavigation('https://checkout.mypvit.pro/x').name, 'navigate');
      expect(s.onNavigation('https://spideli.com/finance/topup/Ab12Cd34Ef56Gh78Ij90').name, 'navigate');
    });
  });
}
