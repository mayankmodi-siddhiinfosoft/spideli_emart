import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:driver/lang/app_en.dart';
import 'package:driver/lang/app_fr.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/utils/driver_bonus.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the level', () {
    test('everyone is Bronze until the job says otherwise', () {
      expect(DriverLevel.of(null), DriverLevel.bronze);
      expect(DriverLevel.of(''), DriverLevel.bronze);
      expect(DriverLevel.of('platinum'), DriverLevel.bronze);
      expect(DriverLevel.of('silver'), DriverLevel.silver);
      expect(DriverLevel.of(' Gold '), DriverLevel.gold);
    });

    test('it is read from the driver and never written back', () {
      final UserModel me = UserModel.fromJson({'id': 'd1', 'driverLevel': 'gold'});
      expect(me.driverLevel, 'gold');
      expect(me.toJson().containsKey('driverLevel'), isFalse);
    });
  });

  test('who has bonuses: not a store delivery man, not a company owner', () {
    expect(DriverBonusRules.showsBonuses(vendorId: '', isOwner: false), isTrue);
    expect(DriverBonusRules.showsBonuses(), isTrue);
    expect(DriverBonusRules.showsBonuses(vendorId: 'store1'), isFalse);
    expect(DriverBonusRules.showsBonuses(isOwner: true), isFalse);
  });

  group('a rule in progress', () {
    Map<String, dynamic> raw({Object? done = 12, Object? nextTarget = 20, Object? nextBonus = 2000, Object? eligible = true, Object? reason}) => {
      'ruleId': 'r1',
      'name': 'Weekly 20 rides',
      'period': 'weekly',
      'periodKey': '2026-W45',
      'measure': 'trips',
      'done': done,
      'nextTarget': nextTarget,
      'nextBonus': nextBonus,
      'tiers': [
        {'target': 40, 'bonus': 5000},
        {'target': 20, 'bonus': 2000},
      ],
      'eligible': eligible,
      'reason': reason,
    };

    test('it reads the job\'s fields, with the tiers in order', () {
      final rule = DriverRuleProgress.fromJson(raw());
      expect(rule.name, 'Weekly 20 rides');
      expect(rule.weekly, isTrue);
      expect(rule.byValue, isFalse);
      expect(rule.ratio, 0.6);
      expect(rule.allReached, isFalse);
      expect(rule.nextBonus, 2000);
      expect(rule.tiers.map((t) => t.target), [20, 40]);
      expect(rule.eligible, isTrue);
    });

    test('the bonus already reached is the highest tier passed, not each one', () {
      expect(DriverRuleProgress.fromJson(raw(done: 12)).reachedBonus, isNull);
      expect(DriverRuleProgress.fromJson(raw(done: 25, nextTarget: 40, nextBonus: 5000)).reachedBonus, 2000);
      expect(DriverRuleProgress.fromJson(raw(done: 45, nextTarget: null, nextBonus: null)).reachedBonus, 5000);
    });

    test('with no next target the highest one is reached', () {
      final rule = DriverRuleProgress.fromJson(raw(done: 45, nextTarget: null, nextBonus: null));
      expect(rule.allReached, isTrue);
      expect(rule.ratio, 1);
    });

    test('more than the target still reads as a full bar', () {
      expect(DriverRuleProgress.fromJson(raw(done: 30)).ratio, 1);
    });

    test('monthly and by value', () {
      final rule = DriverRuleProgress.fromJson({...raw(), 'period': 'monthly', 'measure': 'value'});
      expect(rule.weekly, isFalse);
      expect(rule.byValue, isTrue);
    });

    test('not eligible, and why', () {
      final rule = DriverRuleProgress.fromJson(raw(eligible: false, reason: DriverBonusReasons.rating));
      expect(rule.eligible, isFalse);
      expect(rule.reason, 'rating');
    });

    test('numbers saved as text and a broken tier do not stop the screen', () {
      final rule = DriverRuleProgress.fromJson({
        ...raw(done: '12', nextTarget: '20'),
        'tiers': [
          {'target': '20', 'bonus': '2000'},
          {'target': null},
          'bad',
        ],
      });
      expect(rule.ratio, 0.6);
      expect(rule.tiers.single.bonus, 2000);
    });
  });

  group('the progress document', () {
    test('no document, or no rules: nothing is running', () {
      expect(DriverBonusProgress.fromJson(null).rules, isEmpty);
      expect(DriverBonusProgress.fromJson({'regionId': 'r'}).rules, isEmpty);
    });

    test('it keeps the region and when it was refreshed', () {
      final DateTime at = DateTime(2026, 11, 5, 15);
      final progress = DriverBonusProgress.fromJson({
        'regionId': 'r',
        'updatedAt': Timestamp.fromDate(at),
        'rules': [
          {'name': 'A'},
          'bad',
        ],
      });
      expect(progress.regionId, 'r');
      expect(progress.updatedAt, at);
      expect(progress.rules.single.name, 'A');
    });
  });

  group('a past result', () {
    DriverBonusResult result(String status, {double bonus = 0, String key = '2026-W44', DateTime? at}) => DriverBonusResult.fromJson({
      'ruleName': 'Weekly',
      'regionId': 'r',
      'periodKey': key,
      'trips': 23,
      'value': 45000,
      'bonus': bonus,
      'status': status,
      'paidToCompany': false,
      'createdAt': at == null ? null : Timestamp.fromDate(at),
    });

    test('only money that reached a wallet counts as credited', () {
      expect(result(DriverBonusResult.paid, bonus: 2000).credited, isTrue);
      expect(result(DriverBonusResult.capped, bonus: 500).credited, isTrue);
      expect(result(DriverBonusResult.capped).credited, isFalse);
      expect(result(DriverBonusResult.notReached).credited, isFalse);
      expect(result(DriverBonusResult.notEligible).credited, isFalse);
    });

    test('the newest comes first, by date and else by period', () {
      final older = result(DriverBonusResult.paid, key: '2026-W43', at: DateTime(2026, 10, 26));
      final newer = result(DriverBonusResult.paid, key: '2026-W44', at: DateTime(2026, 11, 2));
      expect(DriverBonusResult.newestFirst([older, newer]).first, same(newer));
      final a = result(DriverBonusResult.paid, key: '2026-W43');
      final b = result(DriverBonusResult.paid, key: '2026-W44');
      expect(DriverBonusResult.newestFirst([a, b]).first, same(b));
    });
  });

  test('a period key reads as a week or a month', () {
    expect(DriverBonusPeriod.parse('2026-W45')?.week, 45);
    expect(DriverBonusPeriod.parse('2026-W45')?.month, isNull);
    expect(DriverBonusPeriod.parse('2026-11')?.month, 11);
    expect(DriverBonusPeriod.parse('2026-11')?.year, 2026);
    expect(DriverBonusPeriod.parse('soon'), isNull);
  });

  test('the words of the screen are in the English and French files', () {
    const List<String> keys = [
      'Bonuses',
      'Bronze',
      'Silver',
      'Gold',
      'Your level',
      'Current targets',
      'Past results',
      'This week',
      'This month',
      'Highest target reached',
      'Highest target reached: @amount',
      '@done of @target',
      '@done of @target trips',
      '@target: @amount',
      '@target trips: @amount',
      'Reach this target to earn @amount',
      'Already reached: @amount',
      'Paid',
      'Reduced by the maximum',
      'Not eligible',
      'Target not reached',
      'Paid to your company',
      'Your bonuses are paid to your company.',
      'Could not load your bonuses',
      'No bonus is running in your region right now',
      'Your rating is below the minimum for this bonus.',
      'You cancelled too many trips for this bonus.',
      'This bonus is for a higher level.',
      'You cannot earn this bonus at the moment.',
    ];
    for (final String key in keys) {
      expect(enUS.containsKey(key), isTrue, reason: 'English: $key');
      expect(trFR.containsKey(key), isTrue, reason: 'French: $key');
    }
  });
}
