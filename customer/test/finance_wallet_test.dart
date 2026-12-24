import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/service/finance_wallet_service.dart';
import 'package:customer/utils/finance_payment_rules.dart';
import 'package:customer/utils/finance_wallet_rules.dart';
import 'package:flutter_test/flutter_test.dart';

/// The wallet operations the app writes (.claude/FINANCE-DIRECT-FIRESTORE.md
/// section 3.2): settings, fees, conversion figures and each batch.
void main() {
  final raw = {
    'currencies': ['XAF', 'EUR'],
    'deposit': {
      'enabled': true,
      'min': {'XAF': 500},
      'max': {'XAF': 1000000},
    },
    'withdraw': {
      'enabled': true,
      'methods': ['mobile_money', 'bank', 'crypto'],
      'min': {'XAF': 1000},
      'feePercent': 1,
      'feeFixed': {'XAF': 100},
      'feeMax': {'XAF': 2000},
      'delay': 'Within 24 hours',
    },
    'convert': {
      'enabled': true,
      'currencies': ['XAF', 'EUR'],
      'feePercent': 0.5,
    },
    'security': {
      'reauthAbove': {'XAF': 50000},
    },
  };

  Map<String, dynamic> doc(List<FinanceWrite> w, String prefix) => w.firstWhere((x) => x.path.startsWith(prefix)).data;
  List<FinanceWrite> all(List<FinanceWrite> w, String prefix) => w.where((x) => x.path.startsWith(prefix)).toList();

  group('platform_settings/wallet', () {
    test('parsed; unknown methods dropped; fails closed', () {
      final c = WalletConfig.parse(raw)!;
      expect(c.deposit.enabled, isTrue);
      expect(c.deposit.methods, ['mobile_money', 'wave', 'card', 'paypal'], reason: 'every gateway family by default');
      expect(c.withdraw.methods, ['mobile_money', 'bank']);
      expect(c.withdraw.delay, 'Within 24 hours');
      expect(c.convert.enabled, isTrue);
      expect(c.convert.maxRateAge, const Duration(hours: 48));
      expect(WalletConfig.parse(null), isNull);
      expect(WalletConfig.parse({'currencies': []}), isNull);
      expect(WalletConfig.parse({'currencies': ['XAF']})!.withdraw.enabled, isFalse);
      expect(WalletConfig.parse({...raw, 'convert': {'enabled': true, 'currencies': ['XAF']}})!.convert.enabled, isFalse, reason: 'two currencies to convert');
    });

    test('limits, fee and re-authentication', () {
      final c = WalletConfig.parse(raw)!;
      expect(c.deposit.limits.problem(400, 'XAF'), contains('minimum'));
      expect(c.deposit.limits.problem(2000000, 'XAF'), contains('maximum'));
      expect(c.deposit.limits.problem(5000, 'XAF'), isNull);
      expect(WalletRules.withdrawFee(c, 10000, 'XAF'), 200);
      expect(WalletRules.withdrawFee(c, 1000000, 'XAF'), 2000, reason: 'capped');
      expect(c.needsReauth(49999, 'XAF'), isFalse);
      expect(c.needsReauth(50000, 'XAF'), isTrue);
      expect(c.needsReauth(1, 'EUR'), isTrue, reason: 'no threshold: always');
    });
  });

  group('conversion', () {
    test('XAF -> EUR: fee in XAF, what arrives rounded down to the cent', () {
      // 1 XAF = 0.0015245 EUR; 100 000 XAF, 0.5 % fee = 500 XAF.
      final c = WalletRules.conversion(amount: 100000, from: 'XAF', to: 'EUR', rate: 0.0015245, feePercent: 0.5)!;
      expect(c.fee, 500);
      // 99 500 x 0.0015245 = 151.68775 EUR -> 15168 cents.
      expect(c.receive, 15168);
    });

    test('EUR -> XAF', () {
      final c = WalletRules.conversion(amount: 1000, from: 'EUR', to: 'XAF', rate: 655.957, feePercent: 0)!;
      expect(c.receive, 6559, reason: '10.00 EUR = 6 559.57 XAF, floored');
    });

    test('nothing arrives: refused', () {
      expect(WalletRules.conversion(amount: 1, from: 'XAF', to: 'EUR', rate: 0.0015, feePercent: 0), isNull);
      expect(WalletRules.conversion(amount: 100, from: 'XAF', to: 'XAF', rate: 1, feePercent: 0), isNull);
    });

    test('the latest fresh rate, direct or inverse', () {
      final now = DateTime(2026, 10, 14, 12);
      DateTime? d(dynamic v) => v as DateTime?;
      final snaps = [
        {'id': 'snap1', 'from': 'EUR', 'to': 'XAF', 'rate': 655.957, 'observedAt': DateTime(2026, 10, 14, 8), 'source': 'BEAC'},
        {'from': 'XAF', 'to': 'EUR', 'rate': 0.0015, 'observedAt': DateTime(2026, 10, 10), 'source': 'old'},
      ];
      final r = WalletRules.rateOf(snaps, 'XAF', 'EUR', now, const Duration(hours: 48), d)!;
      expect(r.source, 'BEAC');
      expect(r.id, 'snap1', reason: 'the conversion names the snapshot it used');
      expect(r.rate, closeTo(1 / 655.957, 1e-12));
      expect(WalletRules.rateOf(snaps.sublist(1), 'XAF', 'EUR', now, const Duration(hours: 48), d), isNull, reason: 'too old');
    });
  });

  // Client point 67: the Convert screen lists the From currency's rates, read
  // and judged as the conversion reads and judges its own.
  group('the rates listed on the Convert screen', () {
    final now = DateTime(2026, 12, 16, 12);
    const maxAge = Duration(hours: 48);
    final toDate = FinanceWalletService.toDate;
    Map<String, dynamic> snap(String id, String from, String to, Object rate, Object observedAt, {String source = 'BEAC'}) =>
        {'id': id, 'from': from, 'to': to, 'pair': '${from}_$to', 'rate': rate, 'observedAt': observedAt, 'source': source};
    Timestamp ago(Duration d) => Timestamp.fromDate(now.subtract(d));

    test('fresh: the newest of the pair and its inverse, usable, the same snapshot the conversion takes', () {
      final snaps = [
        snap('e1', 'EUR', 'XAF', 655.957, ago(const Duration(hours: 2))),
        snap('x1', 'XAF', 'EUR', 0.0015, ago(const Duration(days: 4)), source: 'old'),
      ];
      final v = WalletRules.latestRate(snaps, 'XAF', 'EUR', now, maxAge, toDate)!;
      expect((v.from, v.to, v.id, v.source, v.usable), ('XAF', 'EUR', 'e1', 'BEAC', true));
      expect(v.rate, closeTo(1 / 655.957, 1e-12), reason: 'the inverse pair, 1 / rate');
      expect(v.observedAt, now.subtract(const Duration(hours: 2)));
      final r = WalletRules.rateOf(snaps, 'XAF', 'EUR', now, maxAge, toDate)!;
      expect((r.id, r.rate), (v.id, v.rate), reason: 'the list and the conversion agree');
      final direct = WalletRules.latestRate(snaps, 'EUR', 'XAF', now, maxAge, toDate)!;
      expect((direct.id, direct.rate), ('e1', 655.957));
    });

    test('a NaN or infinite rate (bad data) is never listed, used or converted at: the older good one is', () {
      final snaps = [
        snap('e1', 'EUR', 'XAF', 655.957, ago(const Duration(hours: 5))),
        snap('bad1', 'EUR', 'XAF', double.nan, ago(const Duration(hours: 1))),
        snap('bad2', 'XAF', 'EUR', double.infinity, ago(const Duration(minutes: 30))),
      ];
      expect(WalletRules.latestRate(snaps, 'EUR', 'XAF', now, maxAge, toDate)!.id, 'e1');
      expect(WalletRules.rateOf(snaps, 'EUR', 'XAF', now, maxAge, toDate)!.id, 'e1');
      expect(WalletRules.latestRate(snaps.sublist(1), 'EUR', 'XAF', now, maxAge, toDate), isNull);
      expect(WalletRules.rateOf(snaps.sublist(1), 'EUR', 'XAF', now, maxAge, toDate), isNull);
      for (final double r in [double.nan, double.infinity, double.negativeInfinity]) {
        expect(WalletRules.conversion(amount: 10000, from: 'XAF', to: 'EUR', rate: r, feePercent: 1), isNull, reason: '$r');
      }
    });

    test('a newer inverse wins over an older direct pair', () {
      final snaps = [
        snap('e1', 'EUR', 'XAF', 655.957, ago(const Duration(hours: 5))),
        snap('x2', 'XAF', 'EUR', 0.00152, ago(const Duration(hours: 1))),
      ];
      final v = WalletRules.latestRate(snaps, 'XAF', 'EUR', now, maxAge, toDate)!;
      expect((v.id, v.rate), ('x2', 0.00152));
      expect(WalletRules.rateOf(snaps, 'XAF', 'EUR', now, maxAge, toDate)!.id, 'x2');
    });

    test('a tie between the pair and its inverse: the snapshot the conversion takes, whatever order the listeners answer in', () {
      // Both directions published at the same time and not exact inverses:
      // their amounts differ, so another snapshot on the screen than at the
      // confirmation would refuse it with state_changed.
      final at = ago(const Duration(hours: 1));
      final asTheConversionReads = [snap('x1', 'XAF', 'EUR', 0.001524, at), snap('e1', 'EUR', 'XAF', 655.957, at)];
      int receive(double rate) => WalletRules.conversion(amount: 10000, from: 'XAF', to: 'EUR', rate: rate, feePercent: 1)!.receive;
      expect(receive(0.001524), isNot(receive(1 / 655.957)));
      final r = WalletRules.rateOf(asTheConversionReads, 'XAF', 'EUR', now, maxAge, toDate)!;
      expect(r.id, 'x1', reason: 'FinanceWalletService.rate lists the pair, then its inverse');
      for (final answered in [asTheConversionReads, asTheConversionReads.reversed.toList()]) {
        final v = WalletRules.latestRate(answered, 'XAF', 'EUR', now, maxAge, toDate)!;
        expect((v.id, v.rate), (r.id, r.rate));
      }
      // From EUR, its pair is EUR_XAF.
      expect(WalletRules.rateOf(asTheConversionReads.reversed.toList(), 'EUR', 'XAF', now, maxAge, toDate)!.id, 'e1');
      expect(WalletRules.latestRate(asTheConversionReads, 'EUR', 'XAF', now, maxAge, toDate)!.id, 'e1');
    });

    test('too old: listed with its date but not usable, and the conversion still refuses it', () {
      final stale = [snap('u1', 'USD', 'XAF', 603.5, ago(const Duration(hours: 72)))];
      final v = WalletRules.latestRate(stale, 'XAF', 'USD', now, maxAge, toDate)!;
      expect(v.usable, isFalse);
      expect(v.observedAt, now.subtract(const Duration(hours: 72)));
      expect(v.rate, closeTo(1 / 603.5, 1e-12));
      expect(WalletRules.rateOf(stale, 'XAF', 'USD', now, maxAge, toDate), isNull, reason: 'the conversion refuses it');
      // The same limit for both, to the minute: maxRateAgeHours of the region.
      final edge = [snap('u2', 'USD', 'XAF', 603.5, ago(maxAge))];
      expect(WalletRules.latestRate(edge, 'XAF', 'USD', now, maxAge, toDate)!.usable, isTrue);
      expect(WalletRules.rateOf(edge, 'XAF', 'USD', now, maxAge, toDate), isNotNull);
      final past = [snap('u3', 'USD', 'XAF', 603.5, ago(maxAge + const Duration(minutes: 1)))];
      expect(WalletRules.latestRate(past, 'XAF', 'USD', now, maxAge, toDate)!.usable, isFalse);
      expect(WalletRules.rateOf(past, 'XAF', 'USD', now, maxAge, toDate), isNull);
      final shorter = WalletConfig.parse({
        ...raw,
        'convert': {'enabled': true, 'currencies': ['XAF', 'USD'], 'maxRateAgeHours': 12},
      })!;
      final day = [snap('u4', 'USD', 'XAF', 603.5, ago(const Duration(hours: 13)))];
      expect(WalletRules.latestRate(day, 'XAF', 'USD', now, shorter.convert.maxRateAge, toDate)!.usable, isFalse, reason: 'the region\'s own limit');
    });

    test('none published: null; what the conversion skips is skipped; no cross rate through a third currency', () {
      expect(WalletRules.latestRate(const [], 'XAF', 'EUR', now, maxAge, toDate), isNull);
      final skipped = [
        snap('z1', 'EUR', 'XAF', 0, ago(const Duration(hours: 1))),
        snap('z2', 'EUR', 'XAF', -655.957, ago(const Duration(hours: 1))),
        snap('z3', 'EUR', 'XAF', 655.957, '2026-12-16T11:00:00Z'),
        snap('z4', 'eur', 'xaf', 655.957, ago(const Duration(hours: 1))),
      ];
      expect(WalletRules.latestRate(skipped, 'XAF', 'EUR', now, maxAge, toDate), isNull);
      expect(WalletRules.rateOf(skipped, 'XAF', 'EUR', now, maxAge, toDate), isNull);
      final viaXaf = [
        snap('e1', 'EUR', 'XAF', 655.957, ago(const Duration(hours: 1))),
        snap('u1', 'USD', 'XAF', 603.5, ago(const Duration(hours: 1))),
      ];
      expect(WalletRules.latestRate(viaXaf, 'EUR', 'USD', now, maxAge, toDate), isNull);
      expect(WalletRules.rateOf(viaXaf, 'EUR', 'USD', now, maxAge, toDate), isNull);
    });

    test('written with the stronger currency first, whichever way the money goes', () {
      expect(WalletRules.rateLabel('XAF', 'EUR', 1 / 655.957), '1 EUR = 655.957 XAF');
      expect(WalletRules.rateLabel('EUR', 'XAF', 655.957), '1 EUR = 655.957 XAF');
      expect(WalletRules.rateLabel('EUR', 'USD', 1.0825), '1 EUR = 1.0825 USD');
      expect(WalletRules.rateLabel('USD', 'EUR', 1 / 1.0825), '1 EUR = 1.0825 USD');
      expect(WalletRules.rateLabel('XAF', 'XOF', 1), '1 XAF = 1 XOF');
      expect(WalletRules.rateLabel('EUR', 'GNF', 9500.5), '1 EUR = 9 500.5 GNF', reason: 'thousands spaced, as amounts are');
      expect(WalletRules.rateLabel('GBP', 'USD', 1.2734567891), '1 GBP = 1.273457 USD', reason: 'up to 6 decimals');
      expect(WalletRules.quoted('XAF', 'USD', 1 / 603.5), (base: 'USD', value: '603.5', quote: 'XAF'));
    });
  });

  group('batches', () {
    test('deposit: keyed by the gateway payment, platform -> wallet, receipt, wallet created', () {
      const funding = FinanceFunding.gateway('orange_money', 'OM123');
      final w = WalletRules.depositWrites(
        uid: 'u1',
        currency: 'XAF',
        amount: 5000,
        funding: funding,
        wallet: (id: 'wallet_u1_XAF', exists: false),
        purposeKind: 'money_transfers',
        purposeId: 't1',
      );
      final op = doc(w, 'wallet_operations/');
      expect(w.first.path, 'wallet_operations/orange_money_OM123');
      expect(op['type'], 'deposit');
      expect(op['status'], 'completed');
      expect(op['userId'], 'u1');
      expect(op['purpose'], {'kind': 'money_transfers', 'id': 't1'});
      final tx = doc(w, 'ledger_transactions/');
      expect(tx['lines'], [
        {'accountId': 'platform_XAF', 'direction': 'debit', 'amount': 5000},
        {'accountId': 'wallet_u1_XAF', 'direction': 'credit', 'amount': 5000},
      ]);
      expect(tx['funding'], 'gateway');
      expect(tx['source'], {'kind': 'wallet_operations', 'id': 'orange_money_OM123'});
      expect(op['txId'], tx['id']);
      expect(all(w, 'payment_receipts/').single.path, 'payment_receipts/orange_money_OM123');
      expect(w.singleWhere((x) => x.path == 'financial_accounts/wallet_u1_XAF').op, 'create');
    });

    test('withdrawal: pending, amount + fee from the wallet to the platform in two lines', () {
      final w = WalletRules.withdrawWrites(
        uid: 'u1',
        opId: 'k1',
        currency: 'XAF',
        amount: 10000,
        fee: 200,
        destination: FinanceDestination.mobileMoney('Orange Money', '+237699123456'),
        walletId: 'wallet_u1_XAF',
        txId: 'tx_1_abc',
      );
      final op = doc(w, 'wallet_operations/');
      expect(op['status'], 'pending');
      expect(op['total'], 10200);
      expect(op['destination']['number'], '+237699123456');
      final tx = doc(w, 'ledger_transactions/');
      expect(tx['id'], 'tx_1_abc');
      expect(tx['type'], 'withdrawal');
      expect(tx['lines'], [
        {'accountId': 'wallet_u1_XAF', 'direction': 'debit', 'amount': 10200},
        {'accountId': 'platform_XAF', 'direction': 'credit', 'amount': 10200},
      ]);
      expect(all(w, 'payment_receipts/'), isEmpty);
    });

    test('conversion: one batch, two postings, four different accounts', () {
      final c = WalletRules.conversion(amount: 100000, from: 'XAF', to: 'EUR', rate: 0.0015245, feePercent: 0.5)!;
      final w = WalletRules.convertWrites(
        uid: 'u1',
        opId: 'k2',
        c: c,
        fromWalletId: 'wallet_u1_XAF',
        toWallet: (id: 'wallet_u1_EUR', exists: false),
        txIdFrom: 'tx_1_a',
        txIdTo: 'tx_1_ab',
        rateSource: 'BEAC',
        rateObservedAt: DateTime(2026, 10, 14),
        rateSnapshotId: 'snap1',
      );
      final accounts = w.where((x) => x.path.startsWith('financial_accounts/')).map((x) => x.path).toList();
      expect(accounts, ['financial_accounts/wallet_u1_XAF', 'financial_accounts/platform_XAF', 'financial_accounts/platform_EUR', 'financial_accounts/wallet_u1_EUR']);
      expect(accounts.toSet().length, 4, reason: 'each account once per batch');
      final txs = all(w, 'ledger_transactions/').map((x) => x.data).toList();
      expect(txs.map((t) => t['type']), ['conversion', 'conversion']);
      expect(txs[0]['reference'], txs[1]['reference']);
      expect((txs[1]['lines'] as List)[1], {'accountId': 'wallet_u1_EUR', 'direction': 'credit', 'amount': 15168});
      final op = doc(w, 'wallet_operations/');
      expect(op['receiveAmount'], 15168);
      expect(op['txIds'], ['tx_1_a', 'tx_1_ab']);
      expect(op['toCurrency'], 'EUR');
      expect(op['rateSnapshotId'], 'snap1', reason: 'the rules cap receiveAmount with this snapshot\'s rate');
    });
  });
}
