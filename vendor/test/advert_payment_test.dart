// Client point #113 (.qa/specs/APP-SPEC-113-ADVERT-PAYMENT.md): the store's
// advert statuses, the price (days x price per day of the store's zone and
// region), the payment methods, and what the store is told of a payment
// the website's server made (23 Dec 2026: through its API, AdvertPay; the
// app writes no request). Pure rules: lib/utils/advert_payment_rules.dart.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/utils/advert_payment_rules.dart';

void main() {
  final DateTime now = DateTime(2026, 12, 23, 12);

  group('status as the store sees it (spec 3.5)', () {
    AdvertShown shown(String? status, {bool? paused, bool? paid, DateTime? start, DateTime? end}) =>
        AdvertRules.shown(status: status, isPaused: paused, paid: paid, start: start ?? DateTime(2026, 12, 20), end: end ?? DateTime(2026, 12, 30, 23, 59, 59), now: now);

    test('pending and updated show Pending; canceled Canceled', () {
      expect(shown('pending'), AdvertShown.pending);
      expect(shown('updated', paid: true), AdvertShown.pending);
      expect(shown('canceled', paid: true), AdvertShown.canceled);
      expect(AdvertRules.label(AdvertShown.canceled), 'Cancelled');
      expect(AdvertRules.label(AdvertShown.pending), 'Pending');
    });

    test('approved: Expired once ended, Paused, Running when started and paid, else Approved', () {
      expect(shown('approved', paid: true, end: DateTime(2026, 12, 22)), AdvertShown.expired);
      expect(shown('approved', paid: false, end: DateTime(2026, 12, 22)), AdvertShown.expired);
      expect(shown('approved', paid: true, paused: true), AdvertShown.paused);
      expect(shown('approved', paid: true), AdvertShown.running);
      expect(shown('approved', paid: false), AdvertShown.approved);
      expect(shown('approved', paid: true, start: DateTime(2026, 12, 24)), AdvertShown.approved);
      expect(shown('something'), AdvertShown.other);
      expect(AdvertRules.label(AdvertShown.other), '');
    });

    test('priority is read only: 1, 2, 3, else N/A', () {
      expect(AdvertRules.priority('1'), '1');
      expect(AdvertRules.priority(' 3 '), '3');
      expect(AdvertRules.priority('N/A'), 'N/A');
      expect(AdvertRules.priority(null), 'N/A');
      expect(AdvertRules.priority('7'), 'N/A');
    });

    test('Pay only on an approved, unpaid advert that has not ended; never on a waiting one', () {
      final DateTime end = DateTime(2026, 12, 30);
      expect(AdvertRules.canPay(status: 'approved', paid: false, end: end, now: now), isTrue);
      expect(AdvertRules.canPay(status: 'approved', paid: null, end: end, now: now), isTrue);
      expect(AdvertRules.canPay(status: 'approved', paid: true, end: end, now: now), isFalse);
      expect(AdvertRules.canPay(status: 'pending', paid: false, end: end, now: now), isFalse);
      expect(AdvertRules.canPay(status: 'updated', paid: false, end: end, now: now), isFalse);
      expect(AdvertRules.canPay(status: 'canceled', paid: false, end: end, now: now), isFalse);
      expect(AdvertRules.canPay(status: 'approved', paid: false, end: DateTime(2026, 12, 22), now: now), isFalse);
    });

    test("a store's edit: a waiting advert stays pending, any other goes to updated", () {
      expect(AdvertRules.statusAfterEdit('pending'), 'pending');
      expect(AdvertRules.statusAfterEdit('approved'), 'updated');
      expect(AdvertRules.statusAfterEdit('canceled'), 'updated');
      expect(AdvertRules.statusAfterEdit('updated'), 'updated');
    });
  });

  group('price (spec 3.2)', () {
    test('days: the duration rounded up, at least one', () {
      // The apps run an advert from 00:00:00 to 23:59:59 of its last day.
      expect(AdvertRules.days(DateTime(2026, 1, 1), DateTime(2026, 1, 10, 23, 59, 59)), 10);
      expect(AdvertRules.days(DateTime(2026, 1, 1), DateTime(2026, 1, 1, 23, 59, 59)), 1);
      expect(AdvertRules.days(DateTime(2026, 1, 1), DateTime(2026, 1, 1)), 1);
      expect(AdvertRules.days(DateTime(2026, 1, 1), DateTime(2026, 1, 2)), 1);
      expect(AdvertRules.days(DateTime(2026, 1, 1), DateTime(2026, 1, 2, 0, 0, 0, 1)), 2);
      expect(AdvertRules.days(DateTime(2026, 1, 2), DateTime(2026, 1, 1)), 1);
    });

    test('price per day: prices[regionId] when a positive number', () {
      final Map<String, dynamic> doc = {
        'zoneId': 'z',
        'prices': {'yaounde': 2000, 'douala': '1500', 'zero': 0, 'minus': -5, 'text': 'abc'},
      };
      expect(AdvertRules.pricePerDay(doc, 'yaounde'), 2000);
      expect(AdvertRules.pricePerDay(doc, 'douala'), 1500);
      expect(AdvertRules.pricePerDay(doc, 'zero'), isNull);
      expect(AdvertRules.pricePerDay(doc, 'minus'), isNull);
      expect(AdvertRules.pricePerDay(doc, 'text'), isNull);
      expect(AdvertRules.pricePerDay(doc, 'other'), isNull);
      expect(AdvertRules.pricePerDay(doc, null), isNull);
      expect(AdvertRules.pricePerDay(null, 'yaounde'), isNull);
      expect(AdvertRules.pricePerDay({'prices': 'x'}, 'yaounde'), isNull);
    });

    test('spec 6: 10 days at 2 000 XAF in Yaounde is 20 000 XAF', () {
      final AdvertQuote? q = AdvertRules.quote(
        start: DateTime(2026, 12, 24),
        end: DateTime(2027, 1, 2, 23, 59, 59),
        prices: {
          'prices': {'yaounde': 2000},
        },
        zoneId: 'zone_yaounde',
        regionId: 'yaounde',
        currency: 'XAF',
      );
      expect(q, isNotNull);
      expect(q!.days, 10);
      expect(q.pricePerDay, 2000);
      expect(q.total, 20000);
      expect(q.currency, 'XAF');
      expect(q.zoneId, 'zone_yaounde');
      expect(q.regionId, 'yaounde');
    });

    test('no price for the zone or region: no quote (cannot be paid online)', () {
      expect(AdvertRules.quote(start: now, end: now, prices: null, zoneId: 'z', regionId: 'r', currency: 'XAF'), isNull);
      expect(AdvertRules.quote(start: now, end: now, prices: {'prices': {}}, zoneId: 'z', regionId: 'r', currency: 'XAF'), isNull);
      expect(AdvertRules.quote(start: now, end: now, prices: {'prices': {'r': 10}}, zoneId: '', regionId: 'r', currency: 'XAF'), isNull);
    });

    test('total keeps the currency decimals', () {
      expect(AdvertRules.total(3, 2000), 6000);
      expect(AdvertRules.total(3, 1.25, decimals: 2), 3.75);
      expect(AdvertRules.total(2, 12.5), 25);
    });
  });

  test('what the server wrote once paid (spec 3.3)', () {
    final AdvertPaid? p = AdvertPaid.of({
      'amount': 20000,
      'currency': 'XAF',
      'days': 10,
      'pricePerDay': 2000,
      'method': 'mycoolpay',
      'reference': 'MCP-1',
      'paidAt': Timestamp.fromDate(DateTime(2026, 12, 23)),
    });
    expect(p!.amount, 20000);
    expect(p.days, 10);
    expect(p.methodLabel, 'MyCoolPay');
    expect(p.reference, 'MCP-1');
    expect(p.paidAt, DateTime(2026, 12, 23));
    expect(AdvertPaid.of({'method': 'wallet', 'methodLabel': 'Wallet'})!.methodLabel, 'Wallet');
    expect(AdvertPaid.of({'method': 'wallet'})!.methodLabel, AdvertPayMethods.walletLabel);
    expect(AdvertPaid.of(null), isNull);
    expect(AdvertPaid.of('paid'), isNull);
  });

  group('payment methods (spec 4 item 4)', () {
    Map<String, Map<String, dynamic>?> settings() => {
          'wallet': {'isEnabled': true},
          'mycoolpay': {'isEnabled': true, 'regionIds': ['yaounde']},
          'mypvit': {'enable': true, 'regionIds': ['libreville']},
          'sebpay_cm': {'isEnabled': true},
          'sebpay_gn': {'isEnabled': true},
          'pispi': {'isEnabled': false},
          'flutterwave': {'isEnable': true, 'publicKey': '', 'secretKey': ''},
          'razorpay': {'isEnabled': true, 'razorpayKey': 'rk', 'razorpaySecret': 'rs'},
          'stripe': {'isEnabled': true},
          'paypal': {'isEnabled': false},
        };

    test('the wallet first with the balance; gateways of the region and currency; others greyed', () {
      final List<AdvertPayOption> list = AdvertPayMethods.options(settings: settings(), regionId: 'yaounde', currency: 'xaf', walletBalance: 50000, total: 20000);
      expect(list.map((o) => o.method).toList(), ['wallet', 'mycoolpay', 'sebpay_cm', 'flutterwave', 'razorpay', 'stripe']);
      expect(list.first.usable, isTrue);
      expect(list.firstWhere((o) => o.method == 'mycoolpay').usable, isTrue);
      final AdvertPayOption fw = list.firstWhere((o) => o.method == 'flutterwave');
      expect((fw.usable, fw.reason), (false, AdvertPayMethods.notSetUp));
      expect(list.firstWhere((o) => o.method == 'razorpay').usable, isTrue);
      final AdvertPayOption stripe = list.firstWhere((o) => o.method == 'stripe');
      expect((stripe.usable, stripe.reason), (false, AdvertPayMethods.notAvailable));
      expect(AdvertPayMethods.firstUsable(list), 'wallet');
    });

    test('a wallet that cannot cover the total is greyed; the first usable is then a gateway', () {
      final List<AdvertPayOption> list = AdvertPayMethods.options(settings: settings(), regionId: 'yaounde', currency: 'XAF', walletBalance: 19999, total: 20000);
      expect((list.first.method, list.first.usable, list.first.reason), ('wallet', false, AdvertPayMethods.lowBalance));
      expect(AdvertPayMethods.firstUsable(list), 'mycoolpay');
      expect(AdvertPayMethods.options(settings: settings(), regionId: 'yaounde', currency: 'XAF', walletBalance: null, total: 1).first.usable, isFalse);
    });

    test('Guinea: Sebpay Guinée only; nothing switched on: nothing listed', () {
      final List<AdvertPayOption> list = AdvertPayMethods.options(settings: settings(), regionId: 'conakry', currency: 'GNF', walletBalance: 0, total: 10);
      expect(list.map((o) => o.method), containsAllInOrder(['wallet', 'sebpay_gn']));
      expect(list.map((o) => o.method), isNot(contains('mycoolpay')));
      expect(AdvertPayMethods.options(settings: const {}, regionId: 'r', currency: 'XAF', walletBalance: 10, total: 1), isEmpty);
    });

    test('switched on by isEnabled, isEnable or enable; regionIds empty means every region', () {
      expect(AdvertPayMethods.on({'isEnabled': true}), isTrue);
      expect(AdvertPayMethods.on({'isEnable': true}), isTrue);
      expect(AdvertPayMethods.on({'enable': 'true'}), isTrue);
      expect(AdvertPayMethods.on({'isEnabled': false}), isFalse);
      expect(AdvertPayMethods.on(null), isFalse);
      expect(AdvertPayMethods.inRegion({'regionIds': []}, 'x'), isTrue);
      expect(AdvertPayMethods.inRegion({'regionIds': ['a']}, 'x'), isFalse);
      expect(AdvertPayMethods.inRegion({'regionIds': ['a']}, null), isFalse);
      expect(AdvertPayMethods.isPayable('stripe'), isFalse);
      expect(AdvertPayMethods.isPayable('wallet'), isTrue);
    });
  });

  group("the server's payment (23 Dec 2026, APP-PAYMENT-API-PROPOSAL.md)", () {
    test('the ID token as a Bearer header', () {
      expect(AdvertCheckouts.bearerHeaders('tok'), {'Authorization': 'Bearer tok'});
      expect(AdvertCheckouts.bearerHeaders(''), isNull);
      expect(AdvertCheckouts.bearerHeaders(null), isNull);
    });

    test('final once the advert is paid or the request ended; what the store is told', () {
      final Map<String, dynamic> paid = {'paymentStatus': true, 'payment': {'amount': 20000}};
      expect(AdvertCheckouts.isFinal(paid, {'status': 'paying'}), isTrue);
      expect(AdvertCheckouts.isFinal({'paymentStatus': false}, {'status': 'paying'}), isFalse);
      expect(AdvertCheckouts.isFinal(null, {'status': 'failed'}), isTrue);
      expect(AdvertCheckouts.isFinal(null, {'status': 'paid_not_credited'}), isTrue);
      expect(AdvertCheckouts.isFinal(null, {'status': 'created'}), isFalse);
      expect(AdvertCheckouts.outcome(paid, null), AdvertPayOutcome.paid);
      expect(AdvertCheckouts.outcome(null, {'status': 'completed'}), AdvertPayOutcome.paid);
      expect(AdvertCheckouts.outcome(null, {'status': 'failed'}), AdvertPayOutcome.failed);
      expect(AdvertCheckouts.outcome(null, {'status': 'paid_not_credited'}), AdvertPayOutcome.receivedNotMarked);
      expect(AdvertCheckouts.outcome(null, {'status': 'created'}), AdvertPayOutcome.notStarted);
      expect(AdvertCheckouts.outcome(null, {'status': 'paying'}), AdvertPayOutcome.unknown);
      expect(AdvertCheckouts.outcome(null, null), AdvertPayOutcome.unknown);
      for (final AdvertPayOutcome o in AdvertPayOutcome.values) {
        expect(AdvertCheckouts.title(o), isNotEmpty);
        expect(AdvertCheckouts.message(o), isNotEmpty);
      }
    });
  });
}
