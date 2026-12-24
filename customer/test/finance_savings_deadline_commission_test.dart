// ignore_for_file: subtype_of_sealed_class
// F84 (APP-SPEC-F84-SAVINGS-DEADLINE-COMMISSION), client point 84: in a
// region whose savings settings have commissionBeforeDeadlinePercent and
// commissionAfterDeadlinePercent, a goal created WITH a deadline carries them;
// a payout takes the "before" rate until the deadline and the "on or after"
// rate from it (a blank one: the single commissionPercent of F8). The spec's
// example: single 1 %, before 5 %, on or after 0.5 %.
import 'package:cloud_firestore/cloud_firestore.dart' show FieldValue, Timestamp;
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/service/localization_service.dart';
import 'package:customer/utils/finance_group_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

DateTime? _d(dynamic v) => v is Timestamp ? v.toDate() : (v is DateTime ? v : null);

void main() {
  FinanceWrite one(List<FinanceWrite> ws, String path) => ws.singleWhere((w) => w.path == path);
  Map<String, dynamic> tx(List<FinanceWrite> ws) => ws.singleWhere((w) => w.path.startsWith('ledger_transactions/')).data;
  List<int> amounts(List<FinanceWrite> ws) => [for (final l in tx(ws)['lines'] as List) (l as Map)['amount'] as int];

  final DateTime deadline = DateTime(2027, 4, 11);
  final DateTime before = DateTime(2027, 3, 1, 10);
  final DateTime after = DateTime(2027, 5, 2, 10);

  Map<String, dynamic> cfg({Object? flat = 1, Object? b = 5, Object? a = 0.5}) => {
        'purposes': ['travel'],
        'currencies': ['XAF'],
        'paymentMethods': ['wallet'],
        'commissionPercent': ?flat,
        'commissionBeforeDeadlinePercent': ?b,
        'commissionAfterDeadlinePercent': ?a,
      };

  SavingsGoal goal({DateTime? due, Object? b = 5, Object? a = 0.5, int saved = 20000, List<String> members = const ['o']}) => SavingsGoal.fromMap({
        'id': 'g1',
        'name': 'Trip',
        'purpose': 'travel',
        'ownerId': 'o',
        'memberIds': members,
        'currency': 'XAF',
        'targetAmount': 100000,
        'savedAmount': saved,
        'status': 'active',
        'commissionPercent': 1,
        'deadline': ?(due == null ? null : Timestamp.fromDate(due)),
        'commissionBeforeDeadlinePercent': ?b,
        'commissionAfterDeadlinePercent': ?a,
      }, _d);

  Map<String, dynamic> created({DateTime? due, double? b = 5, double? a = 0.5}) => SavingsWrites.create(
        goalId: 'g1',
        uid: 'o',
        name: 'Trip',
        purpose: 'travel',
        description: '',
        targetAmount: 100000,
        currency: 'XAF',
        deadline: due,
        commissionPercent: 1,
        commissionBeforeDeadlinePercent: b,
        commissionAfterDeadlinePercent: a,
      ).singleWhere((w) => w.path == 'savings_goals/g1').data;

  group('the settings and the new goal', () {
    test('the two rates are read; a blank, text or missing one is null (the single rate); 0 is a rate', () {
      final c = SavingsConfig.parse(cfg())!;
      expect((c.commissionPercent, c.commissionBeforeDeadlinePercent, c.commissionAfterDeadlinePercent, c.hasDeadlineRates), (1.0, 5.0, 0.5, true));
      final blank = SavingsConfig.parse(cfg(b: '', a: null))!;
      expect((blank.commissionBeforeDeadlinePercent, blank.commissionAfterDeadlinePercent, blank.hasDeadlineRates), (null, null, false));
      expect(SavingsConfig.parse(cfg(b: '5'))!.commissionBeforeDeadlinePercent, isNull, reason: 'numbers only, as the rules read them');
      expect(SavingsConfig.parse(cfg(a: 0))!.commissionAfterDeadlinePercent, 0.0);
      expect(SavingsConfig.parse(cfg(b: 150))!.commissionBeforeDeadlinePercent, 99.0);
    });

    test('a goal with a deadline carries both; without a deadline neither; a blank one is left out', () {
      final g = created(due: deadline);
      expect((g['commissionPercent'], g['commissionBeforeDeadlinePercent'], g['commissionAfterDeadlinePercent']), (1.0, 5.0, 0.5));
      final none = created();
      expect(none.keys.where((k) => k.contains('Deadline')), isEmpty);
      expect(none['commissionPercent'], 1.0);
      final half = created(due: deadline, a: null);
      expect((half.containsKey('commissionBeforeDeadlinePercent'), half.containsKey('commissionAfterDeadlinePercent')), (true, false));
      final noRates = created(due: deadline, b: null, a: null);
      expect(noRates.keys.where((k) => k.contains('DeadlinePercent')), isEmpty, reason: 'a region without F84: as before');
    });
  });

  group('the rate of the day', () {
    test('5 % before the deadline, 0.5 % from it (the deadline day included), the single rate otherwise', () {
      final g = goal(due: deadline);
      expect(g.hasDeadlineRates, isTrue);
      expect(g.rateAt(before), const SavingsRate(5, SavingsRate.beforeDeadline));
      expect(g.rateAt(deadline), const SavingsRate(0.5, SavingsRate.afterDeadline), reason: 'on the deadline');
      expect(g.rateAt(deadline.subtract(const Duration(milliseconds: 1))).rule, SavingsRate.beforeDeadline);
      expect(g.rateAt(after), const SavingsRate(0.5, SavingsRate.afterDeadline));
      expect(goal(due: deadline, a: null).rateAt(after), const SavingsRate(1, SavingsRate.flat), reason: 'a blank "after" rate');
      expect(goal(due: deadline, b: null).rateAt(before), const SavingsRate(1, SavingsRate.flat), reason: 'a blank "before" rate');
      expect(goal(due: deadline, a: 0).rateAt(after), const SavingsRate(0, SavingsRate.afterDeadline), reason: '0 % is a rate');
      final flat = goal(due: deadline, b: null, a: null);
      expect((flat.hasDeadlineRates, flat.rateAt(before)), (false, const SavingsRate(1, SavingsRate.flat)));
      expect(goal().rateAt(before), const SavingsRate(1, SavingsRate.flat), reason: 'no deadline');
    });
  });

  group('the solo owner\'s payouts', () {
    test('the spec: 2,000 before the deadline: 1,900 to the wallet, 100 to Spideli; the record says 5 % before_deadline', () {
      final p = SavingsWrites.withdraw(goal: goal(due: deadline), withdrawalId: 'w1', uid: 'o', amount: 2000, walletId: 'wallet_o_XAF', walletExists: true, now: before);
      expect(amounts(p.writes), [2000, 1900, 100]);
      final w = one(p.writes, 'savings_withdrawals/w1').data;
      expect((w['amount'], w['paidAmount'], w['commission'], w['commissionPercent'], w['commissionRule']), (2000, 1900, 100, 5.0, 'before_deadline'));
      expect(one(p.writes, 'savings_goals/g1').data['savedAmount'], FieldValue.increment(-2000));
    });

    test('the spec: 2,000 after the deadline pays 1,990 (0.5 %)', () {
      final p = SavingsWrites.withdraw(goal: goal(due: deadline), withdrawalId: 'w1', uid: 'o', amount: 2000, walletId: 'wallet_o_XAF', walletExists: true, now: after);
      expect(amounts(p.writes), [2000, 1990, 10]);
      final w = one(p.writes, 'savings_withdrawals/w1').data;
      expect((w['commissionPercent'], w['commissionRule']), (0.5, 'after_deadline'));
    });

    test('the spec: a goal without a deadline: 1 % as before, and its record as before F84', () {
      final p = SavingsWrites.withdraw(goal: goal(b: null, a: null), withdrawalId: 'w1', uid: 'o', amount: 2000, walletId: 'wallet_o_XAF', walletExists: true, now: before);
      expect(amounts(p.writes), [2000, 1980, 20]);
      final w = one(p.writes, 'savings_withdrawals/w1').data;
      expect(w.keys.toSet().intersection({'commissionPercent', 'commissionRule'}), isEmpty);
    });

    test('cancelling: the whole balance at the rate of the day', () {
      final early = SavingsWrites.cancel(goal: goal(due: deadline, saved: 8000), uid: 'o', walletId: 'wallet_o_XAF', walletExists: true, now: before);
      expect(amounts(early.writes), [8000, 7600, 400]);
      final late = SavingsWrites.cancel(goal: goal(due: deadline, saved: 8000), uid: 'o', walletId: 'wallet_o_XAF', walletExists: true, now: after);
      expect(amounts(late.writes), [8000, 7960, 40]);
    });

    test('a group goal\'s request carries no rate (the admin records the one of the day it pays)', () {
      final p = SavingsWrites.withdraw(goal: goal(due: deadline, members: const ['o', 'm']), withdrawalId: 'w1', uid: 'm', amount: 2000, walletId: 'wallet_m_XAF', walletExists: true, now: before);
      final w = one(p.writes, 'savings_withdrawals/w1').data;
      expect(w['status'], 'requested');
      expect(w.keys.toSet().intersection({'commissionPercent', 'commissionRule', 'commission', 'paidAmount'}), isEmpty);
    });
  });

  group('the words', () {
    setUpAll(() => Get.addTranslations(LocalizationService().keys));
    tearDown(() => Get.locale = const Locale('en', 'US'));

    test('a rate with decimals: "0,5" in French, "0.5" otherwise (emulator check, 24 Dec)', () {
      expect(TontineCommission.label(0.5), '0.5');
      Get.locale = const Locale('fr', 'FR');
      expect((TontineCommission.label(0.5), TontineCommission.label(5), TontineCommission.label(2.25)), ('0,5', '5', '2,25'));
      Get.locale = const Locale('ar', 'AR');
      expect(TontineCommission.label(0.5), '0.5');
    });

    test('the two rates and the refused deadline change, in the three languages, with their placeholders', () {
      const String rates = '@before % if money is taken out before @date, @after % from that date';
      for (final (code, country, word) in [('en', 'US', 'before'), ('fr', 'FR', 'avant'), ('ar', 'AR', 'قبل')]) {
        Get.locale = Locale(code, country);
        final String t = rates.trParams({'before': '5', 'after': '0.5', 'date': '11 Apr 2027'});
        expect(t, allOf(contains('5'), contains('0.5'), contains('11 Apr 2027'), contains(word), isNot(contains('@'))), reason: code);
        expect(FinanceErrors.messageKey('deadline_fixed').tr, isNot(FinanceErrors.messageKey('deadline_fixed')), reason: '$code translated', skip: code == 'en');
      }
    });
  });
}
