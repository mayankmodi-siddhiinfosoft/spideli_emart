/// Driver bonuses and levels (client point 104, APP-SPEC-DRIVER-BONUSES). The
/// admin panel's scheduled job works everything out and pays it; the app only
/// reads and shows `driver_bonus_progress/{uid}`, `driver_bonus_results` and
/// `users/{uid}.driverLevel`. Unit tested in test/driver_bonus_test.dart.
library;

import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;

double? _number(Object? value) {
  if (value == null || value is bool) return null;
  final double? d = value is num ? value.toDouble() : double.tryParse(value.toString().trim());
  return d != null && d.isFinite ? d : null;
}

String? _text(Object? value) {
  final String s = (value ?? '').toString().trim();
  return s.isEmpty ? null : s;
}

DateTime? _date(Object? value) {
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  return null;
}

/// `users/{uid}.driverLevel`. Everyone starts Bronze, and a region without
/// bonuses keeps everyone Bronze.
enum DriverLevel {
  bronze('Bronze'),
  silver('Silver'),
  gold('Gold');

  const DriverLevel(this.label);

  /// Its name in the language files.
  final String label;

  static DriverLevel of(Object? value) => switch ((value ?? '').toString().trim().toLowerCase()) {
    'gold' => DriverLevel.gold,
    'silver' => DriverLevel.silver,
    _ => DriverLevel.bronze,
  };
}

/// `reason` on a rule's progress or on a result.
abstract final class DriverBonusReasons {
  static const String rating = 'rating';
  static const String cancellation = 'cancellation';
  static const String level = 'level';
  static const String companyMissing = 'company_missing';
}

abstract final class DriverBonusRules {
  /// `data.type` of the push that tells a bonus was paid.
  static const String paidPushType = 'driver_bonus_paid';

  /// A store's own delivery man has no bonus, level or progress, and a company
  /// owner is not a driver: the bonus of its drivers reaches its wallet.
  static bool showsBonuses({String? vendorId, bool? isOwner}) => (vendorId ?? '').trim().isEmpty && isOwner != true;
}

/// One step of a rule: reaching [target] pays [bonus].
class DriverBonusTier {
  final double target;
  final double bonus;

  const DriverBonusTier({required this.target, required this.bonus});

  static DriverBonusTier? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final double? target = _number(raw['target']), bonus = _number(raw['bonus']);
    return target == null || bonus == null ? null : DriverBonusTier(target: target, bonus: bonus);
  }
}

/// A rule of `driver_bonus_progress/{uid}.rules`: the current week or month.
class DriverRuleProgress {
  final String name;
  final bool weekly;
  final String periodKey;

  /// By the value of the trips, not their number.
  final bool byValue;
  final double done;
  final double? nextTarget;
  final double? nextBonus;

  /// Smallest target first.
  final List<DriverBonusTier> tiers;
  final bool eligible;
  final String? reason;

  const DriverRuleProgress({
    required this.name,
    required this.weekly,
    required this.periodKey,
    required this.byValue,
    required this.done,
    required this.nextTarget,
    required this.nextBonus,
    required this.tiers,
    required this.eligible,
    required this.reason,
  });

  factory DriverRuleProgress.fromJson(Map raw) {
    final Object? tiers = raw['tiers'];
    return DriverRuleProgress(
      name: _text(raw['name']) ?? '',
      weekly: _text(raw['period']) != 'monthly',
      periodKey: _text(raw['periodKey']) ?? '',
      byValue: _text(raw['measure']) == 'value',
      done: _number(raw['done']) ?? 0,
      nextTarget: _number(raw['nextTarget']),
      nextBonus: _number(raw['nextBonus']),
      tiers: tiers is Iterable ? (tiers.map(DriverBonusTier.fromJson).whereType<DriverBonusTier>().toList()..sort((a, b) => a.target.compareTo(b.target))) : const [],
      eligible: raw['eligible'] != false,
      reason: _text(raw['reason']),
    );
  }

  /// No next target: the highest one is reached.
  bool get allReached => nextTarget == null || nextTarget! <= 0;

  /// How far along the next target, 0 to 1.
  double get ratio => allReached ? 1 : (done / nextTarget!).clamp(0.0, 1.0);

  /// The bonus of the highest target reached so far; null when none is.
  double? get reachedBonus {
    double? bonus;
    for (final DriverBonusTier tier in tiers) {
      if (done >= tier.target) bonus = tier.bonus;
    }
    return bonus;
  }
}

/// `driver_bonus_progress/{uid}`, refreshed by the job. Empty when the region
/// has no bonus running.
class DriverBonusProgress {
  final String? regionId;
  final DateTime? updatedAt;
  final List<DriverRuleProgress> rules;

  const DriverBonusProgress({this.regionId, this.updatedAt, this.rules = const []});

  static const DriverBonusProgress empty = DriverBonusProgress();

  factory DriverBonusProgress.fromJson(Map<String, dynamic>? json) {
    if (json == null) return empty;
    final Object? rules = json['rules'];
    return DriverBonusProgress(
      regionId: _text(json['regionId']),
      updatedAt: _date(json['updatedAt']),
      rules: rules is Iterable ? rules.whereType<Map>().map(DriverRuleProgress.fromJson).toList() : const [],
    );
  }
}

/// `driver_bonus_results/{driverId}_{ruleId}_{periodKey}`: a period that ended.
class DriverBonusResult {
  static const String paid = 'paid';
  static const String capped = 'capped';
  static const String notReached = 'not_reached';
  static const String notEligible = 'not_eligible';

  final String ruleName;
  final String? regionId;
  final String periodKey;
  final double trips;
  final double value;
  final double bonus;
  final String status;
  final String? reason;
  final bool paidToCompany;
  final DateTime? createdAt;

  const DriverBonusResult({
    required this.ruleName,
    required this.regionId,
    required this.periodKey,
    required this.trips,
    required this.value,
    required this.bonus,
    required this.status,
    required this.reason,
    required this.paidToCompany,
    required this.createdAt,
  });

  factory DriverBonusResult.fromJson(Map<String, dynamic> json) => DriverBonusResult(
    ruleName: _text(json['ruleName']) ?? '',
    regionId: _text(json['regionId']),
    periodKey: _text(json['periodKey']) ?? '',
    trips: _number(json['trips']) ?? 0,
    value: _number(json['value']) ?? 0,
    bonus: _number(json['bonus']) ?? 0,
    status: _text(json['status']) ?? notReached,
    reason: _text(json['reason']),
    paidToCompany: json['paidToCompany'] == true,
    createdAt: _date(json['createdAt']),
  );

  /// Money reached a wallet: a bonus cut by the maximum per period still pays
  /// what is left.
  bool get credited => bonus > 0 && (status == paid || status == capped);

  /// The newest period first. [periodKey] sorts when a date is missing.
  static List<DriverBonusResult> newestFirst(Iterable<DriverBonusResult> results) {
    final List<DriverBonusResult> list = results.toList();
    list.sort((a, b) {
      final DateTime? x = a.createdAt, y = b.createdAt;
      if (x != null && y != null && x != y) return y.compareTo(x);
      return b.periodKey.compareTo(a.periodKey);
    });
    return list;
  }
}

/// A period key split up: `2026-W45` has a [week], `2026-11` a [month]; null
/// when the key is neither.
class DriverBonusPeriod {
  final int year;
  final int? week;
  final int? month;

  const DriverBonusPeriod({required this.year, this.week, this.month});

  static DriverBonusPeriod? parse(String key) {
    final RegExpMatch? m = RegExp(r'^(\d{4})-(W?)(\d{1,2})$').firstMatch(key.trim());
    if (m == null) return null;
    final int year = int.parse(m.group(1)!), number = int.parse(m.group(3)!);
    return m.group(2)!.isEmpty ? DriverBonusPeriod(year: year, month: number) : DriverBonusPeriod(year: year, week: number);
  }
}
