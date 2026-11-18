// F18: Spideli's fees on a member loan (APP-SPEC-F18-LOAN-FEES): the
// origination fee and the insurance premium at the pay-out, the commission
// on the lenders' interest and the late fee share at collect.
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart' show FieldValue;
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/utils/finance_lending_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  DateTime? d(dynamic v) => v is DateTime ? v : null;

  Map<String, dynamic> settings([Map<String, dynamic> extra = const {}]) => {
        'currencies': ['XAF'],
        'durationsMonths': [6],
        'repaymentFrequencies': ['monthly'],
        'interest': {'method': 'flat', 'annualPercent': 12},
        'voting': {'quorumPercent': 50, 'approvalPercent': 60, 'durationHours': 48},
        'paymentMethods': ['wallet'],
        'feePercent': 2,
        'insurance': {
          'premiumPercent': {'excellent': 2, 'good': 3, 'fair': 4, 'poor': 5},
          'insurerSharePercent': 80,
        },
        'lenderCommissionPercent': 10,
        'lateFee': {'platformSharePercent': 50, 'capPercent': 10},
        ...extra,
      };

  const fees = LoanFees(
    originationPercent: 2,
    riskBand: 'good',
    insurancePremiumPercent: 3,
    insurerSharePercent: 80,
    lenderCommissionPercent: 10,
    lateFeePlatformSharePercent: 50,
  );

  Loan loan({LoanFees? f = fees, String status = 'active', int amount = 100000, int repaid = 0, List<String> lenders = const ['A', 'B']}) => Loan.fromMap({
        'id': 'l1',
        'borrowerId': 'b',
        'groupId': 't1',
        'status': status,
        'currency': 'XAF',
        'amount': amount,
        'fundedAmount': amount,
        'outstandingAmount': amount,
        'repaidAmount': repaid,
        'durationMonths': 6,
        'repaymentFrequency': 'monthly',
        'lenderIds': lenders,
        if (f != null) 'fees': f.toMap(),
      }, d);

  FinanceWrite one(List<FinanceWrite> ws, String path) => ws.singleWhere((w) => w.path == path);
  Map<String, dynamic> tx(List<FinanceWrite> ws) => ws.singleWhere((w) => w.path.startsWith('ledger_transactions/')).data;
  List<Map<String, dynamic>> lines(List<FinanceWrite> ws) => List<Map<String, dynamic>>.from(tx(ws)['lines'] as List);

  group('settings and the loan\'s fees', () {
    test('the region\'s fees are read; blank or absent is 0', () {
      final c = LendingConfig.parse(settings())!;
      expect(c.feePercent, 2.0);
      expect(c.insurancePremiumPercent, {'excellent': 2.0, 'good': 3.0, 'fair': 4.0, 'poor': 5.0});
      expect(c.insurerSharePercent, 80.0);
      expect(c.lenderCommissionPercent, 10.0);
      expect(c.lateFeePlatformSharePercent, 50.0);
      expect(c.lateFeeCapPercent, 10.0);
      final bare = LendingConfig.parse(settings({'insurance': null, 'lenderCommissionPercent': '', 'lateFee': {'capPercent': ''}}))!;
      expect(bare.insurancePremiumPercent.values.toSet(), {0.0});
      expect(bare.lenderCommissionPercent, 0.0);
      expect(bare.lateFeeCapPercent, isNull, reason: 'blank = no cap');
    });

    test('the risk band: the document\'s band, else its score, else Poor', () {
      expect(LoanRisk.bandOf({'band': 'Good'}), 'good');
      expect(LoanRisk.bandOf({'score': 760}), 'excellent');
      expect(LoanRisk.bandOf({'score': 670}), 'good');
      expect(LoanRisk.bandOf({'score': 580}), 'fair');
      expect(LoanRisk.bandOf({'score': 579}), 'poor');
      expect(LoanRisk.bandOf({'band': 'unknown'}), 'poor');
      expect(LoanRisk.bandOf(null), 'poor');
    });

    test('fixed from the settings for the borrower\'s band, and written on the request', () {
      final f = LoanFees.fromConfig(LendingConfig.parse(settings())!, 'good');
      expect(f.toMap(), fees.toMap());
      expect(LoanFees.fromConfig(LendingConfig.parse(settings())!, 'weird').insurancePremiumPercent, 5.0, reason: 'unknown band = poor');
      final w = LoanPlans.apply(
        loanId: 'l1',
        uid: 'b',
        groupId: '',
        groupName: 'Loan Centre',
        memberIds: const [],
        amount: 100000,
        currency: 'XAF',
        purpose: 'business',
        durationMonths: 6,
        repaymentFrequency: 'monthly',
        description: '',
        visibility: 'public',
        fees: f,
      ).single;
      expect(w.data['fees'], fees.toMap());
      expect(Loan.fromMap({...w.data, 'id': 'l1'}, d).fees!.toMap(), fees.toMap());
    });

    test('a loan made before F18 has no fees', () {
      expect(loan(f: null).fees, isNull);
      expect(LenderShare.withholds(loan(f: null)), isFalse);
    });
  });

  group('the pay-out (section 3)', () {
    test('the spec example: 100,000 at 2 % + 3 % (Good), insurer 80 %', () {
      final s = fees.disbursement(100000);
      expect((s.origination, s.premium, s.insurer, s.brokerage, s.toBorrower, s.retained), (2000, 3000, 2400, 600, 95000, 5000));
    });

    test('the borrower always receives at least 1', () {
      const all = LoanFees(originationPercent: 60, riskBand: 'poor', insurancePremiumPercent: 60, insurerSharePercent: 80, lenderCommissionPercent: 0, lateFeePlatformSharePercent: 0);
      final s = all.disbursement(100);
      expect(s.toBorrower, 1);
      expect(s.origination + s.premium, 99);
      expect(s.insurer + s.brokerage, s.premium);
    });

    test('the agreement carries the loan\'s own origination fee', () {
      final c = LendingConfig.parse(settings({'feePercent': 3}))!;
      expect(LoanPlans.agreement(loan(status: 'funding'), c, DateTime(2026, 11, 16))['fee'], 2000, reason: 'the rate fixed on the loan, not today\'s');
      expect(LoanPlans.agreement(loan(f: null, status: 'funding'), c, DateTime(2026, 11, 16))['fee'], 3000, reason: 'an older loan follows the settings');
    });

    test('the pay-out keeps the fees in the loan account; the record says what each is', () {
      final agreement = LoanPlans.agreement(loan(status: 'agreement_pending'), LendingConfig.parse(settings())!, DateTime(2026, 11, 16));
      final p = LoanPlans.accept(loan: loan(status: 'agreement_pending'), agreement: agreement, uid: 'b', walletId: 'wallet_b_XAF', walletExists: true, now: DateTime(2026, 11, 16));
      expect(lines(p.writes), [
        {'accountId': 'loan_l1', 'direction': 'debit', 'amount': 95000},
        {'accountId': 'wallet_b_XAF', 'direction': 'credit', 'amount': 95000},
      ]);
      final r = one(p.writes, 'loan_disbursements/l1').data;
      expect((r['amount'], r['fee'], r['originationFee'], r['insurancePremium'], r['insurerShare'], r['brokerage'], r['retained']), (95000, 0, 2000, 3000, 2400, 600, 5000));
      expect(LoanPlans.pendingFees(r).map((f) => f.type), ['loan_origination_fee', 'loan_insurance_premium', 'loan_insurance_brokerage']);
    });

    test('an older loan is paid out as before (its fee on the same posting)', () {
      final l = loan(f: null, status: 'agreement_pending');
      final p = LoanPlans.accept(loan: l, agreement: {'version': 1, 'fee': 2000, 'totalRepayable': 106000, 'installments': const []}, uid: 'b', walletId: 'wallet_b_XAF', walletExists: true, now: DateTime(2026, 11, 16));
      expect(lines(p.writes).length, 3);
      expect(lines(p.writes)[2], {'accountId': 'platform_XAF', 'direction': 'credit', 'amount': 2000});
      final r = one(p.writes, 'loan_disbursements/l1').data;
      expect(r.containsKey('retained'), isFalse);
      expect(LoanPlans.pendingFees(r), isEmpty);
    });

    test('each fee is its own posting, in the borrower\'s name, recorded once', () {
      final record = {'originationFee': 2000, 'insurancePremium': 3000, 'insurerShare': 2400, 'brokerage': 600};
      final l = loan();
      final origination = LoanPlans.disbursementFee(loan: l, disbursement: record, fee: LoanPlans.disbursementFees[0], uid: 'b');
      expect(lines(origination.writes), [
        {'accountId': 'loan_l1', 'direction': 'debit', 'amount': 2000},
        {'accountId': 'platform_XAF', 'direction': 'credit', 'amount': 2000},
      ]);
      expect(tx(origination.writes)['type'], 'loan_origination_fee');
      expect(tx(origination.writes)['userIds'], ['b']);
      expect(tx(origination.writes)['source'], {'kind': 'loan_disbursements', 'id': 'l1'});
      expect(one(origination.writes, 'loan_disbursements/l1').data, {'originationTxId': origination.txId});

      final premium = LoanPlans.disbursementFee(loan: l, disbursement: record, fee: LoanPlans.disbursementFees[1], uid: 'b', insurerExists: false);
      expect(lines(premium.writes)[1], {'accountId': 'loan_insurance_XAF', 'direction': 'credit', 'amount': 2400});
      final account = one(premium.writes, 'financial_accounts/loan_insurance_XAF');
      expect(account.op, 'create', reason: 'created by its first credit');
      expect((account.data['kind'], account.data['balance'], account.data['currency']), ('insurer_payable', 2400, 'XAF'));

      final brokerage = LoanPlans.disbursementFee(loan: l, disbursement: record, fee: LoanPlans.disbursementFees[2], uid: 'b');
      expect(tx(brokerage.writes)['type'], 'loan_insurance_brokerage');
      expect(lines(brokerage.writes)[1], {'accountId': 'platform_XAF', 'direction': 'credit', 'amount': 600});

      expect(LoanPlans.pendingFees({...record, 'originationTxId': 'tx_1'}).map((f) => f.type), ['loan_insurance_premium', 'loan_insurance_brokerage']);
      expect(LoanPlans.pendingFees({...record, 'brokerage': 0, 'originationTxId': 'tx_1', 'insuranceTxId': 'tx_2'}), isEmpty, reason: 'a 0 fee is skipped');
    });
  });

  group('the lenders (section 4)', () {
    // The spec example: 100,000 lent by A (60 %) and B (40 %); the first
    // repayment of 56,000 covers a late fee of 1,000, interest 5,000 and
    // principal 50,000.
    final schedule = [
      {'number': 2, 'principal': 50000, 'interest': 5000, 'penalty': 0},
      {'number': 1, 'principal': 50000, 'interest': 5000, 'penalty': 1000},
    ];
    final a = {'id': 'l1_A_1', 'lenderId': 'A', 'amount': 60000, 'collected': 0};
    final b = {'id': 'l1_B_1', 'lenderId': 'B', 'amount': 40000, 'collected': 0};

    test('what the repayments covered: late fee first, then interest, then principal, in order', () {
      expect(LoanCoverage.covered(schedule, 56000), (interest: 5000, penalty: 1000));
      expect(LoanCoverage.covered(schedule, 3000), (interest: 2000, penalty: 1000));
      expect(LoanCoverage.covered(schedule, 111000), (interest: 10000, penalty: 1000));
    });

    test('the spec example: A 33,000, B 22,000, Spideli 1,000', () {
      final l = loan(repaid: 56000);
      final pa = LenderShare.parts(l, a, installments: schedule);
      expect((pa.gross, pa.interest, pa.penalty, pa.commission, pa.lateShare, pa.net), (33600, 3000, 600, 300, 300, 33000));
      final pb = LenderShare.parts(l, b, installments: schedule);
      expect((pb.gross, pb.commission, pb.lateShare, pb.net), (22400, 200, 200, 22000));
      expect(pa.commission + pa.lateShare + pb.commission + pb.lateShare, 1000);
      expect(LenderShare.available(l, [a, b], installments: schedule), 55000);
    });

    test('a later collect pays only what is new; settled when all is paid or withheld', () {
      final l = loan(repaid: 56000);
      final done = {...a, 'collected': 33000, 'commissionWithheld': 300, 'lateFeeWithheld': 300};
      final p = LenderShare.parts(l, done, installments: schedule);
      expect((p.payNow, p.commissionNow, p.lateNow, p.settled), (0, 0, 0, true));
      final later = LenderShare.parts(loan(repaid: 111000), done, installments: schedule);
      // +55,000 repaid: 5,000 interest (A: 3,000 -> 300 commission), no late fee.
      expect((later.gross, later.commissionNow, later.lateNow, later.payNow), (66600, 300, 0, 66600 - 600 - 300 - 33000));
      expect(LenderShare.withheld([done]), 600);
    });

    test('a late fee added after a part payment: never plans beyond the share, never repays the commission', () {
      // 10,000 lent in full, 15 % commission, 5 % late fee share; 500 repaid
      // and collected (75 withheld, 425 paid); then a late fee of 475 lands
      // on the same installment, nothing more repaid.
      const f = LoanFees(originationPercent: 0, riskBand: 'good', insurancePremiumPercent: 0, insurerSharePercent: 0, lenderCommissionPercent: 15, lateFeePlatformSharePercent: 5);
      final l = loan(f: f, amount: 10000, repaid: 500);
      final funding = {'id': 'l1_A_1', 'amount': 10000, 'collected': 425, 'commissionWithheld': 75};
      final p = LenderShare.parts(l, funding, installments: [
        {'number': 1, 'principal': 9000, 'interest': 1000, 'penalty': 475},
      ]);
      expect((p.commissionNow, p.lateNow, p.payNow), (0, 0, 0), reason: 'the 500 is all paid or withheld');
      expect(p.collected + p.commissionWithheld + p.lateFeeWithheld + p.commissionNow + p.lateNow + p.payNow, lessThanOrEqualTo(p.gross));
    });

    test('whatever the schedule, the parts never add up beyond the share', () {
      // Rounding: 267 of 1,000 lent, 10 % commission; collected at 888 repaid, then 3 more.
      const f = LoanFees(originationPercent: 0, riskBand: 'good', insurancePremiumPercent: 0, insurerSharePercent: 0, lenderCommissionPercent: 10, lateFeePlatformSharePercent: 50);
      final schedule = [
        {'number': 1, 'principal': 333, 'interest': 17, 'penalty': 0},
        {'number': 2, 'principal': 333, 'interest': 135, 'penalty': 0},
        {'number': 3, 'principal': 334, 'interest': 118, 'penalty': 0},
      ];
      final first = LenderShare.parts(loan(f: f, amount: 1000, repaid: 888), {'amount': 267}, installments: schedule);
      final after = {'amount': 267, 'collected': first.payNow, 'commissionWithheld': first.commissionNow, 'lateFeeWithheld': first.lateNow};
      final p = LenderShare.parts(loan(f: f, amount: 1000, repaid: 891), after, installments: schedule);
      expect(p.collected + p.commissionWithheld + p.lateFeeWithheld + p.commissionNow + p.lateNow + p.payNow, lessThanOrEqualTo(p.gross));
      for (int repaid = 0; repaid <= 1400; repaid += 7) {
        for (final penalty in [0, 40, 300]) {
          final sched = [
            {...schedule[0], 'penalty': penalty},
            ...schedule.skip(1),
          ];
          final q = LenderShare.parts(loan(f: f, amount: 1000, repaid: repaid), after, installments: sched);
          expect(q.collected + q.commissionWithheld + q.lateFeeWithheld + q.commissionNow + q.lateNow + q.payNow, lessThanOrEqualTo(math.max(q.gross, q.collected + q.commissionWithheld + q.lateFeeWithheld)), reason: 'repaid $repaid, penalty $penalty');
          expect([q.commissionNow, q.lateNow, q.payNow].every((v) => v >= 0), isTrue);
        }
      }
    });

    test('a loan without fees pays the whole share, as before', () {
      final l = loan(f: null, repaid: 56000);
      final p = LenderShare.parts(l, a);
      expect((p.gross, p.commission, p.lateShare, p.payNow), (33600, 0, 0, 33600));
      expect(p.payNow, LenderShare.due(repaid: 56000, lent: 60000, loanAmount: 100000, collected: 0));
    });

    test('withheld amounts are their own postings to the platform, in the lender\'s name', () {
      final l = loan(repaid: 56000);
      final c = LoanPlans.withhold(loan: l, funding: a, uid: 'A', kind: 'commission', amount: 300);
      expect(lines(c.writes), [
        {'accountId': 'loan_l1', 'direction': 'debit', 'amount': 300},
        {'accountId': 'platform_XAF', 'direction': 'credit', 'amount': 300},
      ]);
      expect(tx(c.writes)['type'], 'loan_interest_commission');
      expect(tx(c.writes)['userIds'], ['A']);
      expect(tx(c.writes)['source'], {'kind': 'loan_fundings', 'id': 'l1_A_1'});
      expect(one(c.writes, 'loan_fundings/l1_A_1').data['commissionWithheld'], 300);
      final late = LoanPlans.withhold(loan: l, funding: {...a, 'lateFeeWithheld': 100}, uid: 'A', kind: 'late', amount: 200);
      expect(tx(late.writes)['type'], 'loan_late_fee_share');
      expect(one(late.writes, 'loan_fundings/l1_A_1').data['lateFeeWithheld'], 300);
      expect(one(late.writes, 'financial_accounts/platform_XAF').data['balance'], FieldValue.increment(200));
    });
  });

  group('history (section 6)', () {
    test('each fee has its own line, shown for information: no sign, so the history adds up to the balance', () {
      Map<String, dynamic> tx(String type, String from, String to, int amount) => {
            'type': type,
            'currency': 'XAF',
            'createdAt': 0,
            'lines': [
              {'accountId': from, 'direction': 'debit', 'amount': amount},
              {'accountId': to, 'direction': 'credit', 'amount': amount},
            ],
          };
      for (final t in LedgerView.loanChargeTypes) {
        expect(LedgerView.typeLabel(t), isNot('Transaction'), reason: t);
        expect(LedgerView.infoTypes, contains(t));
        expect(LedgerView.infoNote(t), isNotNull, reason: t);
      }
      expect(LedgerView.infoNote('loan_origination_fee'), contains('paid out'));
      expect(LedgerView.infoNote('loan_interest_commission'), contains('your share'));
      expect(LedgerView.infoNote('loan_lender_payout'), isNull);
      // The borrower of section 3's example: +95,000 paid out, the three fees beside it.
      const wallet = 'wallet_b_XAF';
      final history = [
        tx('loan_disbursement', 'loan_l1', wallet, 95000),
        tx('loan_origination_fee', 'loan_l1', 'platform_XAF', 2000),
        tx('loan_insurance_premium', 'loan_l1', 'loan_insurance_XAF', 2400),
        tx('loan_insurance_brokerage', 'loan_l1', 'platform_XAF', 600),
      ];
      expect([for (final t in history) LedgerView.infoAmount(t)], [null, 2000, 2400, 600]);
      final rows = FinanceStatement.rows(history, const {wallet: 'credit'}, (_) => null);
      expect(rows.map((r) => r.signedAmount).reduce((a, b) => a + b), 95000, reason: 'what reached the wallet');
      expect(rows.map((r) => r.infoAmount), [null, 2000, 2400, 600]);
      expect(FinanceStatement.totals(rows)['XAF'], (moneyIn: 95000, moneyOut: 0));
      expect(LedgerView.infoAmount({'type': 'loan_lender_payout'}), isNull);
    });
  });
}
