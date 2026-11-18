// F21: Spideli's commission on each tontine payout
// (APP-SPEC-F21-TONTINE-COMMISSION).
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/utils/finance_group_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:flutter_test/flutter_test.dart';

DateTime? _d(dynamic v) => v is DateTime ? v : null;

String _plain(String s) => s.replaceAll(RegExp('[\u2066-\u2069]'), '');

void main() {
  Tontine t({Object? percent, bool field = true, int current = 1}) => Tontine.fromMap({
        'id': 't1',
        'name': 'Family',
        'currency': 'XAF',
        'contributionAmount': 2500,
        'frequency': 'monthly',
        'membersLimit': 4,
        'payoutOrderMethod': 'fixed',
        'status': 'active',
        'adminIds': ['a'],
        'memberIds': ['a', 'b', 'c', 'd'],
        'currentCycle': current,
        'startDate': DateTime(2026, 11, 1),
        if (field) 'commissionPercent': percent,
      }, _d);

  FinanceWrite one(List<FinanceWrite> ws, String path) => ws.singleWhere((w) => w.path == path);
  Map<String, dynamic> tx(List<FinanceWrite> ws) => ws.singleWhere((w) => w.path.startsWith('ledger_transactions/')).data;
  List<Map<String, dynamic>> lines(List<FinanceWrite> ws) => List<Map<String, dynamic>>.from(tx(ws)['lines'] as List);

  group('the percentage', () {
    test('0 to 99, decimals allowed; blank, absent or not a number is 0', () {
      expect(TontineCommission.percentOf(5), 5.0);
      expect(TontineCommission.percentOf(2.5), 2.5);
      expect(TontineCommission.percentOf('1.75'), 1.75);
      expect(TontineCommission.percentOf(''), 0.0);
      expect(TontineCommission.percentOf(null), 0.0);
      expect(TontineCommission.percentOf('abc'), 0.0);
      expect(TontineCommission.percentOf(-3), 0.0);
      expect(TontineCommission.percentOf(double.nan), 0.0);
      expect(TontineCommission.percentOf(150), 99.0);
    });

    test('the region setting is read from commissionPercent', () {
      Map<String, dynamic> cfg([Object? v]) => {
            'currencies': ['XAF'],
            'frequencies': ['monthly'],
            'paymentMethods': ['wallet'],
            'minMembers': 2,
            'maxMembers': 10,
            'commissionPercent': ?v,
          };
      expect(TontineConfig.parse(cfg(2))!.commissionPercent, 2.0);
      expect(TontineConfig.parse(cfg())!.commissionPercent, 0.0, reason: 'absent = 0');
      expect(TontineConfig.parse(cfg(''))!.commissionPercent, 0.0, reason: 'blank = 0');
    });

    test('a tontine without the field pays 0 %', () {
      expect(t(field: false).commissionPercent, 0.0);
      expect(t(percent: 5).commissionPercent, 5.0);
    });

    test('label without trailing zeros', () {
      expect(TontineCommission.label(2), '2');
      expect(TontineCommission.label(2.5), '2.5');
      expect(TontineCommission.label(0.25), '0.25');
      expect(TontineCommission.label(10), '10');
      expect(TontineCommission.label(0.004), '0.004', reason: 'never "0" while a commission is taken');
    });
  });

  group('the split', () {
    test('5 % of 10,000: 500 to Spideli, 9,500 to the member', () {
      final s = TontineCommission.split(10000, 5);
      expect((s.gross, s.commission, s.paid), (10000, 500, 9500));
    });

    test('rounded to whole minor units', () {
      expect(TontineCommission.split(1001, 2.5).commission, 25, reason: '25.025');
      expect(TontineCommission.split(30, 5).commission, 2, reason: '1.5 rounds up');
      expect(TontineCommission.split(10000, 0).commission, 0);
    });

    test('a payout record: awaiting approval, still to come off; once paid, as stored', () {
      final pending = TontineCommission.ofPayout({'status': 'pending_approval', 'amount': 10000}, 5);
      expect((pending.gross, pending.commission, pending.paid), (10000, 500, 9500));
      final paid = TontineCommission.ofPayout({'status': 'paid', 'amount': 9500, 'grossAmount': 10000, 'commission': 500}, 7);
      expect((paid.gross, paid.commission, paid.paid), (10000, 500, 9500), reason: 'what was taken, not the current rate');
      final old = TontineCommission.ofPayout({'status': 'paid', 'amount': 15000}, 5);
      expect((old.gross, old.commission, old.paid), (15000, 0, 15000), reason: 'paid before F21');
    });

    test('the member always receives something', () {
      expect(TontineCommission.split(1, 99).commission, 0);
      expect(TontineCommission.split(1, 99).paid, 1);
      final s = TontineCommission.split(2, 99);
      expect((s.commission, s.paid), (1, 1));
    });
  });

  test('creation copies the region\'s rate onto the tontine and the invitations', () {
    Map<String, dynamic> created(double pct) => TontineWrites.create(
          tontineId: 'x',
          uid: 'a',
          displayName: 'Awa',
          email: '',
          name: 'N',
          description: '',
          rules: '',
          contributionAmount: 1000,
          currency: 'XAF',
          frequency: 'monthly',
          membersLimit: 3,
          payoutOrderMethod: 'fixed',
          startDate: DateTime(2026, 12, 1),
          commissionPercent: pct,
        ).singleWhere((w) => w.path == 'tontines/x').data;
    expect(created(2)['commissionPercent'], 2.0);
    expect(created(0)['commissionPercent'], 0.0, reason: '0 when none');
    final invite = TontineWrites.invite(t: t(percent: 3), inviterUid: 'a', inviterName: 'Awa', inviteeUid: 'e', inviteeName: 'Eve', inviteeEmail: '').single;
    expect(invite.data['commissionPercent'], 3.0);
  });

  group('the payout', () {
    final payout = {'id': 't1_2', 'tontineId': 't1', 'cycleId': 't1_2', 'cycleNumber': 2, 'beneficiaryUserId': 'c', 'amount': 10000, 'status': 'pending_approval'};
    final next = {'id': 't1_3', 'number': 3, 'dueDate': Timestamp.fromDate(DateTime(2027, 1, 1))};

    test('one posting of three lines: the pot debited what it collected', () {
      final p = TontineWrites.approvePayout(t: t(percent: 5, current: 2), payout: payout, nextCycle: next, approverUid: 'a', walletId: 'wallet_c_XAF', walletExists: true);
      expect(lines(p.writes), [
        {'accountId': 'tontine_t1', 'direction': 'debit', 'amount': 10000},
        {'accountId': 'wallet_c_XAF', 'direction': 'credit', 'amount': 9500},
        {'accountId': 'platform_XAF', 'direction': 'credit', 'amount': 500},
      ]);
      expect(tx(p.writes)['type'], 'tontine_payout');
      expect(tx(p.writes)['accountIds'], ['tontine_t1', 'wallet_c_XAF', 'platform_XAF']);
      expect(one(p.writes, 'financial_accounts/platform_XAF').data['balance'], FieldValue.increment(500));
      expect(one(p.writes, 'financial_accounts/tontine_t1').data['balance'], FieldValue.increment(-10000));
      expect(one(p.writes, 'financial_accounts/wallet_c_XAF').data['balance'], FieldValue.increment(9500));
      final po = one(p.writes, 'tontine_payouts/t1_2').data;
      expect(po['status'], 'paid');
      expect(po['amount'], 9500, reason: 'what the member received');
      expect(po['grossAmount'], 10000);
      expect(po['commission'], 500);
      expect(po['commissionPercent'], 5.0);
      expect(po['txId'], p.txId);
    });

    test('a tontine created before the commission pays it all, in two lines', () {
      final p = TontineWrites.approvePayout(t: t(field: false, current: 2), payout: payout, nextCycle: next, approverUid: 'a', walletId: 'wallet_c_XAF', walletExists: false);
      expect(lines(p.writes), [
        {'accountId': 'tontine_t1', 'direction': 'debit', 'amount': 10000},
        {'accountId': 'wallet_c_XAF', 'direction': 'credit', 'amount': 10000},
      ]);
      expect(p.writes.where((w) => w.path == 'financial_accounts/platform_XAF'), isEmpty);
      final po = one(p.writes, 'tontine_payouts/t1_2').data;
      expect((po['amount'], po['grossAmount'], po['commission'], po['commissionPercent']), (10000, 10000, 0, 0.0));
      expect(one(p.writes, 'financial_accounts/wallet_c_XAF').data['balance'], 10000, reason: 'a new wallet starts with the payout');
    });

    test('the history reads the split from the posting', () {
      final p = TontineWrites.approvePayout(t: t(percent: 5, current: 2), payout: payout, nextCycle: next, approverUid: 'a', walletId: 'wallet_c_XAF', walletExists: true);
      final stored = {...tx(p.writes)};
      final split = LedgerView.tontinePayout(stored)!;
      expect((split.collected, split.commission, split.received, split.cycle), (10000, 500, 9500, 2));
      expect(LedgerView.descriptionFor(stored), 'Family #2');
      expect(LedgerView.signedAmount(lines(p.writes), const {'wallet_c_XAF': 'credit'}), 9500, reason: 'the member sees what they received');
      expect(LedgerView.tontinePayout({'type': 'deposit', 'lines': stored['lines']}), isNull);
    });

    test('the push says what was collected, taken and received', () {
      final values = TontinePayoutText.placeholders('Family', 2, TontineCommission.split(10000, 5), 'XAF');
      expect(_plain(values['amount']!), _plain(values['received']!), reason: 'the existing template reads the amount received');
      expect(values['cycle'], '2');
      expect(_plain(values['summary']!), 'Tontine payout: Family #2 — ${_plain(FinanceMoney.format(10000, 'XAF'))} collected, ${_plain(FinanceMoney.format(500, 'XAF'))} commission, ${_plain(FinanceMoney.format(9500, 'XAF'))} received');
    });
  });
}
