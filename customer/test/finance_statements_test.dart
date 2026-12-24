// F22 (client point 74, 22 Dec 2026): the admin set 1 free day and 500 FCFA
// a month, yet any period could be picked and nothing was paid. The rules of
// paid statements: the settings (only the shapes the security rules accept),
// the free window, the months to buy, the writes of one purchase and how a
// statement fee reads in the history.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:customer/service/finance_direct.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/finance_statement_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const on = {
    'statements': {
      'enabled': true,
      'freeDays': 1,
      'pricePerMonth': {'XAF': 500},
    },
  };
  Map<String, dynamic> withStatements(Map<String, dynamic> s) => {'currencies': ['XAF'], 'statements': s};

  group('the settings', () {
    test("the admin's 1 free day and 500 XAF a month: paid", () {
      final c = StatementsConfig.parse(on);
      expect((c.paywall, c.freeDays, c.priceOf('XAF'), c.priceOf('EUR')), (true, 1, 500, 0));
      final plain = StatementsConfig.parse(withStatements({'enabled': true, 'freeDays': 30, 'pricePerMonth': 500}), regionCurrency: 'XAF');
      expect((plain.paywall, plain.freeDays, plain.priceOf('XAF')), (true, 30, 500), reason: 'a plain number prices the region\'s currency');
      expect(StatementsConfig.parse(withStatements({'enabled': true, 'freeDays': 0, 'pricePerMonth': 500}), regionCurrency: 'XAF').freeDays, 1, reason: 'below 1 counts as 1');
      expect(StatementsConfig.parse(withStatements({'enabled': true, 'freeDays': -3, 'pricePerMonth': 500}), regionCurrency: 'XAF').freeDays, 1);
    });

    test('free, as before, for anything the rules would refuse to sell (never hide what cannot be bought)', () {
      bool paid(Map<String, dynamic>? doc, {String? cur = 'XAF'}) => StatementsConfig.parse(doc, regionCurrency: cur).paywall;
      expect(paid(null), isFalse, reason: 'no settings document');
      expect(paid(const {'currencies': ['XAF']}), isFalse, reason: 'no statements map');
      expect(paid(withStatements({'enabled': false, 'freeDays': 1, 'pricePerMonth': 500})), isFalse);
      expect(paid(withStatements({'enabled': 'true', 'freeDays': 1, 'pricePerMonth': 500})), isFalse, reason: 'enabled must be the boolean true');
      expect(paid(withStatements({'enabled': 1, 'freeDays': 1, 'pricePerMonth': 500})), isFalse);
      expect(paid(withStatements({'enabled': true, 'pricePerMonth': 500})), isFalse, reason: 'freeDays missing');
      expect(paid(withStatements({'enabled': true, 'freeDays': '1', 'pricePerMonth': 500})), isFalse, reason: 'freeDays as text');
      expect(paid(withStatements({'enabled': true, 'freeDays': 1.5, 'pricePerMonth': 500})), isFalse);
      expect(paid(withStatements({'enabled': true, 'freeDays': 1, 'pricePerMonth': '500'})), isFalse, reason: 'a price as text');
      expect(paid(withStatements({'enabled': true, 'freeDays': 1, 'pricePerMonth': {'XAF': '500'}})), isFalse);
      expect(paid(withStatements({'enabled': true, 'freeDays': 1, 'pricePerMonth': {'XAF': 500.5}})), isFalse, reason: 'not a whole number');
      expect(paid(withStatements({'enabled': true, 'freeDays': 1, 'pricePerMonth': 0})), isFalse);
      expect(paid(withStatements({'enabled': true, 'freeDays': 1, 'pricePerMonth': {'XAF': -500}})), isFalse);
      expect(paid(withStatements({'enabled': true, 'freeDays': 1, 'pricePerMonth': 500}), cur: null), isFalse, reason: 'a plain number with no region currency');
      expect(paid(withStatements({'enabled': true, 'freeDays': 1})), isFalse, reason: 'no price');
      expect(paid(const {'statements': 'on'}), isFalse);
    });
  });

  group('the free window and the months', () {
    final now = DateTime(2026, 12, 14, 10);
    final access = StatementAccess(config: StatementsConfig.parse(on), now: now);
    Map<String, dynamic> tx(DateTime at, {String cur = 'XAF', String type = 'deposit', Map<String, dynamic>? source}) =>
        {'type': type, 'currency': cur, 'createdAt': Timestamp.fromDate(at), 'source': ?source};

    test('1 day = today since midnight; 7 days from the 8th', () {
      expect(access.freeFrom, DateTime(2026, 12, 14));
      expect(StatementAccess(config: StatementsConfig.parse(withStatements({'enabled': true, 'freeDays': 7, 'pricePerMonth': 500}), regionCurrency: 'XAF'), now: now).freeFrom,
          DateTime(2026, 12, 8));
      expect(access.visible(tx(DateTime(2026, 12, 13, 23, 59))), isFalse);
      expect(access.visible(tx(DateTime(2026, 12, 14))), isTrue);
      expect(access.visible({'type': 'deposit', 'currency': 'XAF', 'createdAt': null}), isTrue, reason: 'just made (no server time yet)');
      expect(access.visible(tx(DateTime(2026, 8, 5), cur: 'EUR')), isTrue, reason: 'a currency without a price is free');
    });

    test('paywall off: everything is visible, nothing to buy', () {
      final free = StatementAccess(config: StatementsConfig.off, now: now);
      expect(free.visible(tx(DateTime(2021, 1, 1))), isTrue);
      expect(free.lockedMonths([tx(DateTime(2026, 8, 5))]), isEmpty);
    });

    test("the customer's own statement fees, and a reversal of one, always show", () {
      expect(access.visible(tx(DateTime(2026, 11, 2), type: 'statement_fee')), isTrue);
      expect(access.visible(tx(DateTime(2026, 11, 3), type: 'reversal', source: {'kind': 'statement_unlocks', 'id': 'u1_XAF_2026-08'})), isTrue);
      expect(access.visible(tx(DateTime(2026, 11, 3), type: 'reversal', source: {'kind': 'money_transfers', 'id': 't'})), isFalse);
    });

    test('Aug 1 - Dec 14 with postings every month: 5 months, 2 500 XAF; a month bought is open', () {
      final txs = [
        for (final d in [DateTime(2026, 8, 5), DateTime(2026, 9, 9), DateTime(2026, 10, 1), DateTime(2026, 11, 30), DateTime(2026, 12, 13), DateTime(2026, 12, 14, 9)]) tx(d),
        tx(DateTime(2026, 8, 20)),
      ];
      final locked = access.lockedMonths(txs);
      expect([for (final m in locked) m.month], ['2026-08', '2026-09', '2026-10', '2026-11', '2026-12']);
      expect(StatementAccess.totals(locked), {'XAF': 2500});
      final bought = StatementAccess(config: access.config, unlocked: const {'XAF_2026-09'}, now: now);
      expect(bought.lockedMonths(txs), hasLength(4));
      expect(StatementAccess.totals(bought.lockedMonths(txs)), {'XAF': 2000});
      expect(bought.visible(tx(DateTime(2026, 9, 9))), isTrue);
      expect(access.withUnlocked(locked).lockedMonths(txs), isEmpty);
    });

    test('empty months are never charged; today alone and an unpriced currency: nothing to buy', () {
      expect([for (final m in access.lockedMonths([tx(DateTime(2026, 10, 3)), tx(DateTime(2026, 11, 4))])) m.month], ['2026-10', '2026-11']);
      expect(access.lockedMonths([tx(DateTime(2026, 12, 14, 8))]), isEmpty);
      expect(access.lockedMonths([tx(DateTime(2026, 8, 5), cur: 'EUR')]), isEmpty);
    });

    test('the month is the local calendar month', () {
      expect(StatementAccess.monthKey(DateTime(2026, 8, 31, 23, 59)), '2026-08');
      expect(StatementAccess.monthKey(DateTime(2026, 9, 1)), '2026-09');
      expect(const StatementMonth('XAF', '2026-08', 500).start, DateTime(2026, 8));
    });
  });

  group('one purchase', () {
    test('the posting wallet -> platform_XAF and statement_unlocks/{uid}_XAF_2026-08 in one batch', () {
      final p = FinancePay.toPlatform(
        type: StatementWrites.feeType,
        uid: 'u1',
        currency: 'XAF',
        walletId: 'wallet_u1_XAF',
        amount: 500,
        sourceKind: StatementWrites.collection,
        sourceId: StatementWrites.unlockId('u1', 'XAF', '2026-08'),
        description: StatementWrites.description('2026-08'),
      );
      final w = StatementWrites.unlock(uid: 'u1', regionId: 'yde', currency: 'XAF', month: '2026-08', amount: 500, posting: p);
      expect([for (final x in w) x.path], ['ledger_transactions/${p.txId}', 'financial_accounts/wallet_u1_XAF', 'financial_accounts/platform_XAF', 'statement_unlocks/u1_XAF_2026-08']);
      final t = w.first.data;
      expect((t['type'], t['funding'], t['description']), ('statement_fee', 'wallet', 'Account statement: 2026-08'));
      expect(t['source'], {'kind': 'statement_unlocks', 'id': 'u1_XAF_2026-08'});
      final u = w.last;
      expect(u.op, 'create');
      expect(u.data.keys.toSet(), {'id', 'userId', 'regionId', 'currency', 'month', 'amount', 'txId', 'reference', 'createdAt'});
      expect((u.data['id'], u.data['userId'], u.data['regionId'], u.data['month'], u.data['amount'], u.data['txId'], u.data['reference']),
          ('u1_XAF_2026-08', 'u1', 'yde', '2026-08', 500, p.txId, p.reference));
    });
  });

  group('in the history', () {
    test('a statement_fee reads "Statement fee" with its month, the data in English', () {
      expect(LedgerView.typeLabel('statement_fee'), 'Statement fee');
      expect(LedgerView.descriptionFor({'type': 'statement_fee', 'description': 'Account statement: 2026-08'}), 'Aug 2026');
      expect(LedgerView.descriptionFor({'type': 'statement_fee', 'description': 'Something else'}), 'Something else');
      expect(StatementWrites.monthOf('Account statement: 2026-13'), isNull);
    });
  });
}
