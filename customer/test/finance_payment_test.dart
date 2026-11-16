import 'dart:io';

import 'package:customer/service/finance_ledger.dart';
import 'package:customer/utils/finance_payment_rules.dart';
import 'package:flutter_test/flutter_test.dart';

/// The pay sheet's rules (.claude/FINANCE-DIRECT-FIRESTORE.md section 2.3):
/// which gateways a module's methods offer, amounts in each gateway's unit,
/// and the payment handed to the module.
void main() {
  group('gateways offered', () {
    const all = {'stripe', 'paypal', 'flutterwave', 'orange_money', 'paystack', 'mercadopago', 'xendit', 'midtrans', 'payfast', 'razorpay'};
    List<String> keys(List<FinanceGateway> l) => l.map((g) => g.key).toList();

    test("a module that takes gateway payments lists every gateway the region enabled, as the app's checkouts do (client point 98)", () {
      // Live lending: wallet, Mobile Money and Wave. Stripe is listed too, not only the Mobile Money gateways.
      expect(keys(FinanceGateways.offered(['wallet', 'mobile_money', 'wave'], {'stripe', 'orange_money', 'flutterwave'}, 'XAF')), ['orange_money', 'flutterwave', 'stripe']);
      expect(keys(FinanceGateways.offered(['mobile_money'], {'flutterwave'}, 'XAF')), ['flutterwave']);
    });

    test('those that can charge the currency first, the others after them, to be shown as not available', () {
      expect(keys(FinanceGateways.offered(['wallet', 'mobile_money', 'wave'], all, 'XAF')),
          ['orange_money', 'flutterwave', 'stripe', 'paypal', 'paystack', 'mercadopago', 'xendit', 'midtrans', 'payfast', 'razorpay']);
      // India: Razorpay and Stripe can charge INR; Flutterwave is listed after them.
      expect(keys(FinanceGateways.offered(['wallet', 'mobile_money', 'wave'], {'flutterwave', 'razorpay'}, 'INR')), ['razorpay', 'flutterwave']);
    });

    test('never a gateway the region did not enable; a wallet-only module lists none', () {
      expect(FinanceGateways.offered(['mobile_money'], const {}, 'XAF'), isEmpty);
      expect(FinanceGateways.offered(['wallet'], all, 'XAF'), isEmpty);
      expect(FinanceGateways.wantsGateways(['wallet']), isFalse);
      expect(FinanceGateways.wantsGateways(['wallet', 'wave']), isTrue);
    });

    test('a module accepts a payment taken by any gateway the sheet could list, and no unknown one', () {
      expect(FinanceGateways.accepts(['wallet', 'mobile_money', 'wave'], 'stripe'), isTrue);
      expect(FinanceGateways.accepts(['card'], 'orange_money'), isTrue);
      expect(FinanceGateways.accepts(['wallet'], 'stripe'), isFalse);
      expect(FinanceGateways.accepts(['wallet', 'mobile_money'], 'nope'), isFalse);
    });

    test("each gateway shows the logo of the app's other checkouts", () {
      for (final g in FinanceGateways.all) {
        expect(File(g.logo).existsSync(), isTrue, reason: g.logo);
      }
    });
  });

  group('amounts', () {
    test('Stripe: XAF has no decimals there either; USD in cents', () {
      expect(FinanceGateways.units('stripe', 10150, 'XAF'), 10150);
      expect(FinanceGateways.units('stripe', 1250, 'USD'), 1250);
      expect(FinanceGateways.units('paystack', 1250, 'NGN'), 1250);
    });

    test('major units as the gateways take them', () {
      expect(FinanceGateways.major(10150, 'XAF'), '10150');
      expect(FinanceGateways.major(1205, 'USD'), '12.05');
      expect(FinanceGateways.majorNum(1250, 'USD'), 12.5);
      expect(FinanceGateways.majorNum(500, 'XAF'), 500);
    });

    test('Razorpay: in paise, as the order the app creates (exact, not rounded to rupees)', () {
      expect(FinanceGateways.units('razorpay', 150000, 'INR'), 150000);
      expect(FinanceGateways.units('razorpay', 150050, 'INR'), 150050);
      expect(FinanceGateways.chargeable('razorpay', 150050, 'INR'), isTrue);
    });

    test('Midtrans: whole rupiah only (gross_amount is a whole number)', () {
      expect(FinanceGateways.units('midtrans', 1500000, 'IDR'), 15000);
      expect(FinanceGateways.units('midtrans', 1500050, 'IDR'), isNull);
      expect(FinanceGateways.chargeable('midtrans', 1500050, 'IDR'), isFalse);
    });

    test('chargeable only in a currency the integration supports', () {
      expect(FinanceGateways.chargeable('orange_money', 5000, 'XAF'), isTrue);
      expect(FinanceGateways.chargeable('orange_money', 5000, 'XOF'), isFalse);
      expect(FinanceGateways.chargeable('stripe', 0, 'XAF'), isFalse);
      expect(FinanceGateways.chargeable('nope', 100, 'XAF'), isFalse);
    });
  });

  group('the payment handed to submit', () {
    test('wallet: a funding and the map the callables took', () {
      final p = FinancePayment.of(const FinanceFunding.wallet());
      expect(p.isWallet, isTrue);
      expect(p.isPayout, isFalse);
      expect(p['method'], 'wallet');
      expect(p.funding.isWallet, isTrue);
      expect(p.receiptId, isNull);
    });

    test('gateway: method and reference, one receipt per payment', () {
      final p = FinancePayment.of(const FinanceFunding.gateway('stripe', 'pi_123'));
      expect(p.isWallet, isFalse);
      expect(p['method'], 'stripe');
      expect(p['reference'], 'pi_123');
      expect(p.funding.receiptId, 'stripe_pi_123');
      // A function written for the funding takes it.
      String describe(FinanceFunding f) => f.toString();
      expect(describe(p), isNotEmpty);
    });

    test('payout: the destination, never a gateway funding', () {
      final p = FinancePayment.payout(FinanceDestination.bank(bankName: 'Afriland', bankCode: '10005', holderName: 'Jean Dupont', accountNumber: '10005000011234567890'));
      expect(p.isPayout, isTrue);
      expect(p.isWallet, isTrue, reason: 'no gateway takes money for a payout');
      expect(p['method'], 'bank');
      expect(p.destination!['accountMasked'], '•••• 7890');
      expect(() => p.destination!['x'] = 1, throwsUnsupportedError);
    });

    test('destinations as shown', () {
      expect(FinanceDestination.describe(FinanceDestination.mobileMoney('Orange Money', '+237699123456')), 'Orange Money · +237699123456');
      expect(FinanceDestination.describe(FinanceDestination.wave('+221771234567')), 'Wave · +221771234567');
      expect(FinanceDestination.describe(FinanceDestination.wallet()), '');
      expect(FinanceDestination.mask('1234'), '1234');
    });
  });

  test('messages: the app\'s own reasons, else the shared ones', () {
    expect(FinancePayErrors.messageKey('payment_not_completed'), 'The payment was not completed.');
    expect(FinancePayErrors.messageKey('insufficient_funds'), 'Insufficient balance.');
    expect(FinancePayErrors.messageKey('permission_denied'), contains('not allowed'));
    expect(FinancePayErrors.messageKey(null), contains('Something went wrong'));
  });

  test('replies: received, processing, or started', () {
    expect(FinancePayReply.succeeded({'status': 'succeeded'}), isTrue);
    expect(FinancePayReply.succeeded({'status': 'processing'}), isFalse);
    expect(FinancePayReply.processing({'status': 'processing'}), isTrue);
    expect(FinancePayReply.processing({'status': 'pending'}), isFalse);
  });
}
