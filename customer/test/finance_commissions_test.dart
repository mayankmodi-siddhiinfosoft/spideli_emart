// F8: Spideli's commissions on savings, investments and insurance
// (APP-SPEC-F8-FINANCE-COMMISSIONS).
import 'package:cloud_firestore/cloud_firestore.dart' show FieldValue;
import 'package:customer/service/finance_direct.dart';
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/utils/finance_group_rules.dart';
import 'package:customer/utils/finance_insurance_rules.dart';
import 'package:customer/utils/finance_investment_rules.dart';
import 'package:customer/utils/finance_region_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:flutter_test/flutter_test.dart';

DateTime? _d(dynamic v) => v is DateTime ? v : null;

void main() {
  FinanceWrite one(List<FinanceWrite> ws, String path) => ws.singleWhere((w) => w.path == path);
  Map<String, dynamic> tx(List<FinanceWrite> ws) => ws.singleWhere((w) => w.path.startsWith('ledger_transactions/')).data;
  List<Map<String, dynamic>> lines(List<FinanceWrite> ws) => List<Map<String, dynamic>>.from(tx(ws)['lines'] as List);

  group('savings (section 1)', () {
    SavingsGoal goal({Object? percent, int saved = 10000}) => SavingsGoal.fromMap({
          'id': 'g1',
          'name': 'Trip',
          'purpose': 'travel',
          'ownerId': 'o',
          'memberIds': ['o'],
          'currency': 'XAF',
          'targetAmount': 100000,
          'savedAmount': saved,
          'status': 'active',
          'commissionPercent': ?percent,
        }, _d);

    test('the region\'s rate is read, and copied onto every new goal (0 when none)', () {
      Map<String, dynamic> cfg([Object? v]) => {
            'purposes': ['travel'],
            'currencies': ['XAF'],
            'paymentMethods': ['wallet'],
            'commissionPercent': ?v,
          };
      expect(SavingsConfig.parse(cfg(5))!.commissionPercent, 5.0);
      expect(SavingsConfig.parse(cfg())!.commissionPercent, 0.0);
      expect(SavingsConfig.parse(cfg(''))!.commissionPercent, 0.0);
      Map<String, dynamic> created(double pct) => SavingsWrites.create(
            goalId: 'g1',
            uid: 'o',
            name: 'Trip',
            purpose: 'travel',
            description: '',
            targetAmount: 100000,
            currency: 'XAF',
            commissionPercent: pct,
          ).singleWhere((w) => w.path == 'savings_goals/g1').data;
      expect(created(5)['commissionPercent'], 5.0);
      expect(created(0)['commissionPercent'], 0.0);
      expect(goal().commissionPercent, 0.0, reason: 'a goal made before F8');
    });

    test('the spec example: 5 %, a withdrawal of 2,000: the member receives 1,900, Spideli 100, the goal falls by 2,000', () {
      final p = SavingsWrites.withdraw(goal: goal(percent: 5), withdrawalId: 'w1', uid: 'o', amount: 2000, walletId: 'wallet_o_XAF', walletExists: true);
      expect(lines(p.writes), [
        {'accountId': 'goal_g1', 'direction': 'debit', 'amount': 2000},
        {'accountId': 'wallet_o_XAF', 'direction': 'credit', 'amount': 1900},
        {'accountId': 'platform_XAF', 'direction': 'credit', 'amount': 100},
      ]);
      expect(tx(p.writes)['type'], 'savings_withdrawal');
      final w = one(p.writes, 'savings_withdrawals/w1').data;
      expect((w['amount'], w['paidAmount'], w['commission'], w['status']), (2000, 1900, 100, 'completed'));
      expect(one(p.writes, 'savings_goals/g1').data['savedAmount'], FieldValue.increment(-2000));
    });

    test('a goal made before F8 pays it all, in two lines', () {
      final p = SavingsWrites.withdraw(goal: goal(), withdrawalId: 'w1', uid: 'o', amount: 2000, walletId: 'wallet_o_XAF', walletExists: true);
      expect(lines(p.writes).length, 2);
      final w = one(p.writes, 'savings_withdrawals/w1').data;
      expect((w['paidAmount'], w['commission']), (2000, 0));
    });

    test('cancelling takes the commission on the whole balance', () {
      final p = SavingsWrites.cancel(goal: goal(percent: 5, saved: 30000), uid: 'o', walletId: 'wallet_o_XAF', walletExists: false);
      expect(lines(p.writes), [
        {'accountId': 'goal_g1', 'direction': 'debit', 'amount': 30000},
        {'accountId': 'wallet_o_XAF', 'direction': 'credit', 'amount': 28500},
        {'accountId': 'platform_XAF', 'direction': 'credit', 'amount': 1500},
      ]);
      expect(one(p.writes, 'financial_accounts/wallet_o_XAF').data['balance'], 28500, reason: 'a new wallet starts with what it received');
      expect(one(p.writes, 'savings_goals/g1').data['savedAmount'], FieldValue.increment(-30000));
    });

    test('never the whole amount: at least 1 is left for the member', () {
      final p = SavingsWrites.withdraw(goal: goal(percent: 99), withdrawalId: 'w1', uid: 'o', amount: 1, walletId: 'wallet_o_XAF', walletExists: true);
      expect(lines(p.writes).length, 2);
      expect(lines(p.writes)[1]['amount'], 1);
    });

    test('the history shows the withdrawal\'s split', () {
      final p = SavingsWrites.withdraw(goal: goal(percent: 5), withdrawalId: 'w1', uid: 'o', amount: 2000, walletId: 'wallet_o_XAF', walletExists: true);
      final split = LedgerView.commissionSplit(tx(p.writes))!;
      expect((split.gross, split.commission, split.received), (2000, 100, 1900));
    });
  });

  group('investments (section 2)', () {
    final fund = Fund.fromMap({
      'id': 'f1',
      'name': 'Money market',
      'assetClass': 'money_market',
      'currency': 'XAF',
      'minInvestment': 5000,
      'fees': {'subscriptionPercent': 1, 'redemptionPercent': 1},
      'navPerUnit': 1000,
      'termsVersion': 3,
      'status': 'open',
    }, (_) => null);

    test('the region\'s rates are read from commission.subscriptionPercent / redemptionPercent', () {
      final c = InvestmentConfig.parse({
        'currencies': ['XAF'],
        'paymentMethods': ['wallet'],
        'riskDisclosure': 'Risky',
        'commission': {'subscriptionPercent': 2, 'redemptionPercent': '1.5'},
      })!;
      expect((c.subscriptionCommissionPercent, c.redemptionCommissionPercent), (2.0, 1.5));
      final none = InvestmentConfig.parse({'currencies': ['XAF'], 'paymentMethods': ['wallet'], 'riskDisclosure': 'Risky'})!;
      expect((none.subscriptionCommissionPercent, none.redemptionCommissionPercent), (0.0, 0.0));
    });

    test('the spec example: 2 % on 10,000 at a 1 % fee: fee 100, commission 198, invested 9,702', () {
      final e = InvestmentCalculator.subscription(fund, 10000, commissionPercent: 2);
      expect((e.fee, e.commission, e.net), (100, 198, 9702));
      expect(e.units, 9.702);
      expect(InvestmentCalculator.subscription(fund, 10000).commission, 0, reason: 'no commission without a rate');
    });

    test('the spec example: a redemption of 5,000: fee 50, commission 99, the customer receives 4,851', () {
      final e = InvestmentCalculator.redemption(fund, 5000, commissionPercent: 2);
      expect((e.fee, e.commission, e.net), (50, 99, 4851));
    });

    test('the subscription carries its rate and commission; its posting is the amount less the commission', () {
      final e = InvestmentCalculator.subscription(fund, 10000, commissionPercent: 2);
      final p = FinancePay.toPlatform(
        type: 'investment_subscription',
        uid: 'u1',
        currency: 'XAF',
        walletId: 'wallet_u1_XAF',
        amount: 10000 - e.commission,
        sourceKind: 'investment_subscriptions',
        sourceId: 's1',
      );
      final ws = InvestmentWrites.subscribe(id: 's1', uid: 'u1', fund: fund, amount: 10000, fee: e.fee, signatureName: 'U', posting: p, paidWith: const {'method': 'wallet'}, commissionPercent: 2, commission: e.commission);
      final s = one(ws, 'investment_subscriptions/s1').data;
      expect((s['amount'], s['fee'], s['commissionPercent'], s['commission']), (10000, 100, 2.0, 198));
      expect(lines(ws).last, {'accountId': 'platform_XAF', 'direction': 'credit', 'amount': 9802});
    });

    test('the commission is its own posting, once, in the customer\'s history', () {
      final record = {'id': 's1', 'currency': 'XAF', 'fundName': 'Money market', 'commission': 198};
      final ws = InvestmentWrites.subscriptionCommission(subscription: record, uid: 'u1', walletId: 'wallet_u1_XAF')!;
      expect(lines(ws), [
        {'accountId': 'wallet_u1_XAF', 'direction': 'debit', 'amount': 198},
        {'accountId': 'platform_XAF', 'direction': 'credit', 'amount': 198},
      ]);
      expect(tx(ws)['type'], 'investment_commission');
      expect(tx(ws)['userIds'], ['u1']);
      expect(tx(ws)['source'], {'kind': 'investment_subscriptions', 'id': 's1'});
      expect(one(ws, 'investment_subscriptions/s1').data['commissionTxId'], tx(ws)['id']);
      expect(InvestmentWrites.subscriptionCommission(subscription: {...record, 'commissionTxId': 'tx_1'}, uid: 'u1', walletId: 'w'), isNull, reason: 'posted already');
      expect(InvestmentWrites.subscriptionCommission(subscription: {...record, 'commission': 0}, uid: 'u1', walletId: 'w'), isNull, reason: 'none to post');
      for (final ended in ['rejected', 'cancelled', 'payment_failed']) {
        expect(InvestmentWrites.subscriptionCommission(subscription: {...record, 'status': ended}, uid: 'u1', walletId: 'w'), isNull, reason: 'never on a $ended order');
      }
      expect(InvestmentWrites.subscriptionCommission(subscription: {...record, 'status': 'processing'}, uid: 'u1', walletId: 'w'), isNotNull);
      expect(LedgerView.typeLabel('investment_commission'), 'Spideli commission');
    });

    test('a redemption request carries its rate and its region', () {
      final w = InvestmentWrites.redeem(id: 'r1', uid: 'u1', fundId: 'f1', fundName: 'MM', currency: 'XAF', full: true, destination: const {'method': 'wallet'}, reference: 'SPF-1', commissionPercent: 2).single;
      expect(w.data['commissionPercent'], 2.0);
      expect(FinanceRegionRules.stamp([w], 'reg1').single.data['regionId'], 'reg1');
    });
  });

  group('insurance (section 3)', () {
    final premium = {'id': 'pol_2', 'policyId': 'pol', 'userId': 'u1', 'amount': 10000, 'currency': 'XAF', 'status': 'paid', 'payment': {'method': 'wallet'}};
    const policy = {'brokeragePercent': 20};

    test('the spec example: 20 % on 10,000: Spideli keeps 2,000, 8,000 set aside for the insurer', () {
      expect(InsuranceWrites.brokerageSplit(10000, 20), (brokerage: 2000, insurer: 8000));
      final ws = InsuranceWrites.insurerShare(premium: premium, policy: policy, uid: 'u1', insurerExists: false)!;
      expect(lines(ws), [
        {'accountId': 'platform_XAF', 'direction': 'debit', 'amount': 8000},
        {'accountId': 'insurance_payable_XAF', 'direction': 'credit', 'amount': 8000},
      ]);
      expect(tx(ws)['type'], 'insurance_insurer_share');
      expect(tx(ws)['userIds'], ['u1']);
      expect(tx(ws)['source'], {'kind': 'insurance_premiums', 'id': 'pol_2'});
      final account = one(ws, 'financial_accounts/insurance_payable_XAF');
      expect((account.op, account.data['kind'], account.data['balance']), ('create', 'insurer_payable', 8000));
      expect(one(ws, 'insurance_premiums/pol_2').data['insurerShareTxId'], tx(ws)['id']);
      expect(tx(ws)['description'].toString().replaceAll(RegExp('[\u2066-\u2069]'), ''), "Insurer's share of the premium (Spideli brokerage 20 %: ${FinanceMoney.plain(2000, 'XAF')})");
    });

    test('nothing to post: not paid, the first premium, no rate, 100 %, or done already', () {
      expect(InsuranceWrites.insurerShare(premium: {...premium, 'status': 'due'}, policy: policy, uid: 'u1'), isNull);
      expect(InsuranceWrites.insurerShare(premium: {...premium, 'id': 'pol_1'}, policy: policy, uid: 'u1'), isNull, reason: 'the admin sets it aside at activation');
      expect(InsuranceWrites.insurerShare(premium: premium, policy: const {}, uid: 'u1'), isNull, reason: 'a policy without brokeragePercent');
      expect(InsuranceWrites.insurerShare(premium: premium, policy: const {'brokeragePercent': 100}, uid: 'u1'), isNull, reason: 'nothing left for the insurer');
      expect(InsuranceWrites.insurerShare(premium: {...premium, 'insurerShareTxId': 'tx_1'}, policy: policy, uid: 'u1'), isNull);
      final adminPaid = Map<String, dynamic>.from(premium)..remove('payment');
      expect(InsuranceWrites.insurerShare(premium: adminPaid, policy: policy, uid: 'u1'), isNull, reason: 'a premium the app did not collect: the admin sets its share aside');
      expect(InsuranceWrites.insurerShare(premium: premium, policy: policy, uid: 'u1')!.any((w) => w.path.startsWith('financial_accounts/insurance_payable_XAF') && w.op == 'update'), isTrue);
    });

    test('the history shows it for information, not as the customer\'s money', () {
      final ws = InsuranceWrites.insurerShare(premium: premium, policy: policy, uid: 'u1')!;
      expect(LedgerView.infoAmount(tx(ws)), 8000);
      expect(LedgerView.descriptionFor(tx(ws)), '');
      expect(LedgerView.typeLabel('insurance_insurer_share'), "Insurer's share of the premium");
      expect(LedgerView.infoAmount({'type': 'insurance_premium'}), isNull);
    });
  });
}
