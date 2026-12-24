// Client point #113 (.qa/specs/APP-SPEC-113-ADVERT-PAYMENT.md 4 items 2-4)
// and the client's decision of 23 Dec 2026 (.qa/specs/APP-PAYMENT-API-PROPOSAL.md):
// the app pays through the website's server API, never a spideli.com page.
// While AdvertPay.available is off, Pay shows the advert's price and "coming
// soon" and starts nothing; once on, the Pay sheet lists the methods (the
// store panel's, or the server's) and AdvertPay.start gets the advert and
// the chosen method, and the server's answer is told.
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:vendor/app/add_advertisement_screen/advert_pay_screen.dart';
import 'package:vendor/models/advertisement_model.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/service/advert_service.dart';
import 'package:vendor/utils/advert_payment_rules.dart';

void main() {
  const AdvertQuote quote = AdvertQuote(zoneId: 'zone_yaounde', regionId: 'yaounde', days: 10, pricePerDay: 2000, total: 20000, currency: 'XAF');
  final VendorModel store = VendorModel(id: 's_b', title: 'Bravo');
  final AdvertisementModel ad = AdvertisementModel(id: 'ad_1', vendorId: 's_b', status: 'approved', paymentStatus: false);

  void reset() {
    AdvertPay.available = false;
    AdvertPay.methods = AdvertPay.appMethods;
    AdvertPay.start = AdvertPay.notWired;
  }

  setUp(() {
    reset();
    AdvertService.db = () => FakeFirebaseFirestore();
  });
  tearDown(reset);

  group('Pay sheet (spec 4 item 4)', () {
    String? chosen;
    setUp(() => chosen = 'none');

    Future<void> sheet(WidgetTester tester, {num balance = 50000}) async {
      await tester.pumpWidget(GetMaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                chosen = await showModalBottomSheet<String>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => AdvertPaySheet(
                    ad: ad,
                    store: store,
                    quote: quote,
                    settings: () async => {
                      'wallet': {'isEnabled': true},
                      'mycoolpay': {'isEnabled': true},
                      'flutterwave': {'isEnable': true},
                      'stripe': {'isEnabled': true},
                    },
                    balance: () async => balance,
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('the wallet with its balance first; FlutterWave without keys and Stripe greyed; Pay pops the method', (tester) async {
      await sheet(tester);
      expect(find.byKey(const ValueKey('advert-pay-method-wallet')), findsOneWidget);
      expect(find.byKey(const ValueKey('advert-pay-method-mycoolpay')), findsOneWidget);
      expect(find.text('Not set up yet'), findsOneWidget);
      expect(find.text('Not available for advertisement payments yet'), findsOneWidget);
      expect(find.textContaining('10 days × '), findsOneWidget);
      // Tapping a greyed one changes nothing.
      await tester.tap(find.byKey(const ValueKey('advert-pay-method-stripe')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('advert-pay-method-mycoolpay')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('advert-pay-go')));
      await tester.pumpAndSettle();
      expect(chosen, 'mycoolpay');
    });

    testWidgets('a wallet that cannot cover it is greyed, saying why', (tester) async {
      await sheet(tester, balance: 100);
      expect(find.textContaining('Not enough money in the store wallet'), findsOneWidget);
    });
  });

  group('Pay (23 Dec 2026: through the server API, off until it exists)', () {
    late List<(String?, String)> started;
    AdvertPayOutcome? outcome;
    bool closed = false;

    setUp(() {
      started = [];
      outcome = null;
      closed = false;
      AdvertPay.start = ({required AdvertisementModel ad, required String method}) async {
        started.add((ad.id, method));
        return {
          'advert': {'paymentStatus': true, 'payment': {'amount': 20000, 'currency': 'XAF', 'method': method}},
          'checkout': {'status': 'completed'},
        };
      };
    });

    Future<void> pay(WidgetTester tester) async {
      await tester.pumpWidget(GetMaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                outcome = await showAdvertPaySheet(context, ad: ad, store: store, quote: quote);
                closed = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    test('off by default, the API not wired', () async {
      expect(AdvertPay.available, isFalse);
      expect(await AdvertPay.methods(ad: ad), isNull);
      await expectLater(AdvertPay.notWired(ad: ad, method: 'wallet'), throwsUnsupportedError);
    });

    testWidgets('off: the price (days × price of a day = total) and "coming soon"; no methods; Done closes; nothing started', (tester) async {
      await pay(tester);
      final Finder sheet = find.byType(AdvertPayComingSoonSheet);
      expect(sheet, findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text(AdvertPay.comingSoon)), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.textContaining('10 days × ')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.byKey(const ValueKey('advert-pay-total'))), findsOneWidget);
      expect(find.byType(AdvertPaySheet), findsNothing);
      expect(find.byKey(const ValueKey('advert-pay-go')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('advert-pay-done')));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect((closed, outcome), (true, null));
      expect(started, isEmpty);
    });

    testWidgets("on: the server's methods, then the hook gets the advert and the method; its answer is told", (tester) async {
      AdvertPay.available = true;
      AdvertPay.methods = ({required AdvertisementModel ad}) async => const [
            AdvertPayOption(method: 'wallet', label: AdvertPayMethods.walletLabel, usable: false, reason: AdvertPayMethods.lowBalance),
            AdvertPayOption(method: 'mypvit', label: 'MyPVit', usable: true),
          ];
      await pay(tester);
      expect(find.byType(AdvertPayComingSoonSheet), findsNothing);
      expect(find.byKey(const ValueKey('advert-pay-method-mycoolpay')), findsNothing);
      expect(find.textContaining('Not enough money in the store wallet'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('advert-pay-go')));
      await tester.pumpAndSettle();
      expect(started, [('ad_1', 'mypvit')]);
      expect(find.byKey(const ValueKey('advert-pay-result')), findsOneWidget);
      expect(find.text('Advertisement paid'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect((closed, outcome), (true, AdvertPayOutcome.paid));
    });

    testWidgets('on: the store leaves the methods: nothing started', (tester) async {
      AdvertPay.available = true;
      await pay(tester);
      expect(find.byType(AdvertPaySheet), findsOneWidget);
      Navigator.of(tester.element(find.byType(AdvertPaySheet))).pop();
      await tester.pumpAndSettle();
      expect((closed, outcome), (true, null));
      expect(started, isEmpty);
    });
  });
}
