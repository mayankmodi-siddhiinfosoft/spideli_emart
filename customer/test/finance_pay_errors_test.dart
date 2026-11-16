import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:customer/payment/paystack/paystack_url_genrater.dart';
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/service/finance_payment_service.dart';
import 'package:customer/utils/finance_payment_rules.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/region_service.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Client point 98: a Finance payment that fails says why, and the gateway
/// settings and the wallet balance are read without breaking on odd data.
void main() {
  group('a failed payment step says what happened', () {
    String message(Object e) => FinancePayErrors.messageKey(FinancePaymentService.mapError(e).reason);
    const fallback = 'Something went wrong. Please try again.';

    test('a lost or slow connection is a connection problem, not "something went wrong"', () {
      for (final code in ['unavailable', 'deadline-exceeded']) {
        final e = FinancePaymentService.mapError(FirebaseException(plugin: 'cloud_firestore', code: code));
        expect(e.reason, 'network', reason: code);
      }
    });

    test('a transaction that kept meeting newer data, or a document gone: it changed in the meantime', () {
      expect(FinancePaymentService.mapError(FirebaseException(plugin: 'cloud_firestore', code: 'aborted')).reason, 'state_changed');
      // A document gone keeps its code (the internal transfer retries on it) and reads as a change.
      expect(FinancePaymentService.mapError(FirebaseException(plugin: 'cloud_firestore', code: 'not-found')).reason, 'not-found');
      expect(message(FirebaseException(plugin: 'cloud_firestore', code: 'not-found')), FinancePayErrors.messageKey('state_changed'));
      expect(message(FirebaseException(plugin: 'cloud_firestore', code: 'failed-precondition')), isNot(fallback));
    });

    test('a refusal of the rules and a reason of the step keep their own messages', () {
      expect(FinancePaymentService.mapError(FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied')).reason, 'permission_denied');
      expect(FinancePaymentService.mapError(const FinanceException('insufficient_funds')).reason, 'insufficient_funds');
      expect(message(const FinanceException('amount_out_of_range')), isNot(fallback));
    });
  });

  test('PayStack: a cancelled or abandoned checkout is not a payment, only a successful one is', () {
    expect(PayStackURLGen.isPaid({'status': true, 'message': 'Verification successful', 'data': {'status': 'abandoned'}}), isFalse);
    expect(PayStackURLGen.isPaid({'status': true, 'data': {'status': 'failed'}}), isFalse);
    expect(PayStackURLGen.isPaid({'status': false, 'message': 'Transaction reference not found'}), isFalse);
    expect(PayStackURLGen.isPaid({'status': true, 'data': {'status': 'success'}}), isTrue);
    expect(PayStackURLGen.isPaid('not json'), isFalse);
  });

  group('gateway settings', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Preferences.initPref();
    });

    test('a gateway whose settings document does not exist reads as switched off, without stopping the others', () {
      expect(RegionService.gatewaySettings(Preferences.mercadoPago, null), isEmpty);
    });

    test('a stored gateway keeps its settings', () async {
      await Preferences.setString(Preferences.flutterWave, jsonEncode({'isEnable': true}));
      expect(RegionService.gatewaySettings(Preferences.flutterWave, null)['isEnable'], isTrue);
    });
  });

  group('the Finance wallet balance', () {
    test('a balance saved as text still reads as a number; a broken one as 0', () async {
      final db = FakeFirebaseFirestore();
      await db.collection('financial_accounts').doc('wallet_u1_XAF').set({'userId': 'u1', 'currency': 'XAF', 'kind': 'wallet', 'status': 'active', 'balance': '25000'});
      expect((await FinanceLedger.wallet('u1', 'XAF', db: db)).balance, 25000);
      await db.collection('financial_accounts').doc('wallet_u1_XAF').update({'balance': 'abc'});
      expect((await FinanceLedger.wallet('u1', 'XAF', db: db)).balance, 0);
      await db.collection('financial_accounts').doc('wallet_u1_XAF').update({'balance': 18000});
      expect((await FinanceLedger.wallet('u1', 'XAF', db: db)).balance, 18000);
    });
  });
}
