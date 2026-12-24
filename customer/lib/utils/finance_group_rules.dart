/// Spideli Finance: savings goals and tontines, the pure rules the screens
/// use (.claude/FINANCE-APP-CONTRACT.md sections 8-9) and the writes the app
/// makes itself (.claude/FINANCE-DIRECT-FIRESTORE.md 3.6, 3.7): every write
/// is planned here as data ([SavingsWrites], [TontineWrites]) and checked by
/// the security rules; money moves only as ledger postings
/// ([FinanceLedger.plan]). The admin panel does the steps that need a person
/// (group withdrawals and cancellations, disputes, restrictions). Unit tested
/// in test/finance_group_rules_test.dart, test/finance_savings_direct_test.dart
/// and test/finance_tontine_direct_test.dart.
library;

import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/utils/finance_security_rules.dart';
import 'package:get/get.dart';

int _int(dynamic v) => v is num ? v.round() : int.tryParse('${v ?? ''}') ?? 0;

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

List<String> _strings(dynamic v) => v is List ? v.map((e) => e.toString()).where((e) => e.isNotEmpty).toList() : const [];

/// Contribution frequencies (savings schedules and tontines).
abstract final class Frequency {
  static const String weekly = 'weekly';
  static const String biweekly = 'biweekly';
  static const String monthly = 'monthly';
  static const List<String> all = [weekly, biweekly, monthly];

  /// How many times a frequency occurs per month, on average.
  static double perMonth(String? f) => switch (f) {
        weekly => 52 / 12,
        biweekly => 26 / 12,
        monthly => 1,
        _ => 0,
      };

  /// The date after [from] for [f]; monthly keeps the day (clamped to the month end).
  static DateTime next(DateTime from, String f) {
    switch (f) {
      case weekly:
        return from.add(const Duration(days: 7));
      case biweekly:
        return from.add(const Duration(days: 14));
      default:
        final int y = from.month == 12 ? from.year + 1 : from.year;
        final int m = from.month == 12 ? 1 : from.month + 1;
        final int lastDay = DateTime(y, m + 1, 0).day;
        return DateTime(y, m, from.day > lastDay ? lastDay : from.day, from.hour, from.minute);
    }
  }

  static String label(String? f) => switch (f) {
        weekly => 'Every week',
        biweekly => 'Every two weeks',
        monthly => 'Every month',
        _ => 'No schedule',
      };
}

/// The savings settings of a region (`finance_settings/{regionId}_savings`, admin). Null when missing or malformed: the
/// app then says savings goals are not available.
class SavingsConfig {
  final List<String> purposes;
  final List<String> currencies;
  final List<String> frequencies;
  final bool groupGoals;
  final int maxMembers;
  final bool earlyWithdrawal;
  final List<String> paymentMethods;

  /// Spideli's commission on each payout from a goal, in % (F8: the admin's
  /// `commissionPercent`, 0 to 99; absent = 0). Copied onto each new goal.
  final double commissionPercent;

  /// F84 (APP-SPEC-F84-SAVINGS-DEADLINE-COMMISSION): the commission on money
  /// taken out of a goal WITH a deadline before it
  /// (`commissionBeforeDeadlinePercent`) and on or after it
  /// (`commissionAfterDeadlinePercent`), 0 to 99. Null when blank: the single
  /// [commissionPercent] applies. Copied onto a new goal only when it has a
  /// deadline.
  final double? commissionBeforeDeadlinePercent;
  final double? commissionAfterDeadlinePercent;

  const SavingsConfig({
    required this.purposes,
    required this.currencies,
    required this.frequencies,
    required this.groupGoals,
    required this.maxMembers,
    required this.earlyWithdrawal,
    required this.paymentMethods,
    this.commissionPercent = 0.0,
    this.commissionBeforeDeadlinePercent,
    this.commissionAfterDeadlinePercent,
  });

  /// F84: a goal with a deadline gets the deadline rates (the region has one).
  bool get hasDeadlineRates => commissionBeforeDeadlinePercent != null || commissionAfterDeadlinePercent != null;

  static SavingsConfig? parse(Map<String, dynamic>? raw) {
    if (raw == null) return null;
    final purposes = _strings(raw['purposes']);
    final currencies = _strings(raw['currencies']).where((c) => RegExp(r'^[A-Z]{3}$').hasMatch(c)).toList();
    final methods = _strings(raw['paymentMethods']);
    if (purposes.isEmpty || currencies.isEmpty || methods.isEmpty) return null;
    final ew = raw['earlyWithdrawal'];
    return SavingsConfig(
      purposes: purposes,
      currencies: currencies,
      frequencies: _strings(raw['frequencies']).where(Frequency.all.contains).toList(),
      groupGoals: raw['groupGoals'] == true,
      maxMembers: _int(raw['maxMembers']) < 2 ? 2 : _int(raw['maxMembers']),
      earlyWithdrawal: ew is Map ? ew['allowed'] == true : ew == true,
      paymentMethods: methods,
      commissionPercent: TontineCommission.percentOf(raw['commissionPercent']),
      commissionBeforeDeadlinePercent: SavingsRate.optional(raw['commissionBeforeDeadlinePercent']),
      commissionAfterDeadlinePercent: SavingsRate.optional(raw['commissionAfterDeadlinePercent']),
    );
  }
}

/// F84: the commission a payout of a savings goal takes on a given day, and
/// which rule gave it (`commissionRule` of the withdrawal, as the admin's
/// payments record it).
class SavingsRate {
  final double percent;

  /// `before_deadline`, `after_deadline` or `flat` (the goal's single rate:
  /// no deadline, no deadline rates, or the one for that side left blank).
  final String rule;

  const SavingsRate(this.percent, this.rule);

  static const String flat = 'flat';
  static const String beforeDeadline = 'before_deadline';
  static const String afterDeadline = 'after_deadline';

  /// A deadline rate as stored: a number from 0 to 99 (0 is a rate: no
  /// commission on that side); anything else, blank or absent, is null (the
  /// single rate applies). Numbers only, as the security rules read it.
  static double? optional(dynamic v) => v is num && v.isFinite ? TontineCommission.percentOf(v) : null;

  @override
  bool operator ==(Object other) => other is SavingsRate && other.percent == percent && other.rule == rule;

  @override
  int get hashCode => Object.hash(percent, rule);

  @override
  String toString() => 'SavingsRate($percent, $rule)';
}

/// The tontine settings of a region (`finance_settings/{regionId}_tontines`, admin).
class TontineConfig {
  final List<String> currencies;
  final List<String> frequencies;
  final int minMembers;
  final int maxMembers;
  final List<String> payoutOrderMethods;
  final List<String> paymentMethods;
  final List<String> types;
  final double salaryCapFraction;
  final bool groupGuarantorRequired;
  final double commissionContributionPercent;
  final double commissionPayoutPercent;

  /// Spideli's commission on each payout, in % (F21: the admin's
  /// `commissionPercent`, 0 to 99; absent = 0). Copied onto each new tontine.
  final double commissionPercent;

  /// Minimum contribution per currency, minor units.
  final Map<String, int> minContribution;

  /// The late contribution penalty offered at creation (F23).
  final TontinePenaltyConfig penalty;

  /// The automatic payment of contributions offered to the members (F29).
  final TontineAutopayConfig autopay;

  /// F31: the creator sets the pot and the duration (`pot.enabled`); the
  /// longest duration (`pot.maxCycles`, null = no limit); "Restart" offered
  /// on a finished tontine (`restart.enabled`). All off when missing.
  final bool potEnabled;
  final int? potMaxCycles;
  final bool restartEnabled;

  const TontineConfig({
    required this.currencies,
    required this.frequencies,
    required this.minMembers,
    required this.maxMembers,
    required this.payoutOrderMethods,
    required this.paymentMethods,
    required this.minContribution,
    this.types = const ['group', 'professional', 'association'],
    this.salaryCapFraction = 0.3333,
    this.groupGuarantorRequired = true,
    this.commissionContributionPercent = 0.0,
    this.commissionPayoutPercent = 0.0,
    this.commissionPercent = 0.0,
    this.penalty = TontinePenaltyConfig.off,
    this.autopay = TontineAutopayConfig.off,
    this.potEnabled = false,
    this.potMaxCycles,
    this.restartEnabled = false,
  });

  /// F41: whether a loan in a Group tontine asks for a guarantor: the
  /// settings' `group.guarantorRequired` (missing = true). Read on its own:
  /// it holds even when the rest of the settings are incomplete.
  static bool groupGuarantorOf(Map<String, dynamic>? raw) {
    final dynamic grp = raw?['group'];
    return grp is! Map || grp['guarantorRequired'] != false;
  }

  static TontineConfig? parse(Map<String, dynamic>? raw) {
    if (raw == null) return null;
    final currencies = _strings(raw['currencies']).where((c) => RegExp(r'^[A-Z]{3}$').hasMatch(c)).toList();
    final frequencies = _strings(raw['frequencies']).where(Frequency.all.contains).toList();
    final methods = _strings(raw['paymentMethods']);
    final int min = _int(raw['minMembers']);
    final int max = _int(raw['maxMembers']);
    if (currencies.isEmpty || frequencies.isEmpty || methods.isEmpty || min < 2 || max < min) return null;
    final mc = raw['minContribution'];
    final types = _strings(raw['types']).isEmpty ? const ['group', 'professional', 'association'] : _strings(raw['types']);
    final pro = raw['professional'] is Map ? Map<String, dynamic>.from(raw['professional'] as Map) : const <String, dynamic>{};
    final com = raw['commission'] is Map ? Map<String, dynamic>.from(raw['commission'] as Map) : const <String, dynamic>{};
    final double cap = pro['salaryCapFraction'] is num ? (pro['salaryCapFraction'] as num).toDouble() : 0.3333;
    final bool grpGuarantor = groupGuarantorOf(raw);
    final double comContrib = com['contributionPercent'] is num ? (com['contributionPercent'] as num).toDouble() : 0.0;
    final double comPayout = com['payoutPercent'] is num ? (com['payoutPercent'] as num).toDouble() : 0.0;
    return TontineConfig(
      currencies: currencies,
      frequencies: frequencies,
      minMembers: min,
      maxMembers: max,
      payoutOrderMethods: _strings(raw['payoutOrderMethods']).isEmpty ? const ['fixed'] : _strings(raw['payoutOrderMethods']),
      paymentMethods: methods,
      minContribution: mc is Map ? {for (final e in mc.entries) e.key.toString(): _int(e.value)} : const {},
      types: types,
      salaryCapFraction: cap,
      groupGuarantorRequired: grpGuarantor,
      commissionContributionPercent: comContrib,
      commissionPayoutPercent: comPayout,
      commissionPercent: TontineCommission.percentOf(raw['commissionPercent']),
      penalty: TontinePenaltyConfig.parse(raw['penalty']),
      autopay: TontineAutopayConfig.parse(raw['autopay']),
      // Read as the security rules do, so the app never offers what they refuse:
      // only nested `pot.enabled == true`, and a numeric maxCycles below 1 allows no duration.
      potEnabled: raw['pot'] is Map && (raw['pot'] as Map)['enabled'] == true && !_noCycles((raw['pot'] as Map)['maxCycles']),
      potMaxCycles: raw['pot'] is Map ? _maxCycles((raw['pot'] as Map)['maxCycles']) : null,
      restartEnabled: raw['restart'] is Map && (raw['restart'] as Map)['enabled'] == true,
    );
  }

  /// `pot.maxCycles`: a number (rounded down) of at least 1; anything else (missing, text) is no limit.
  static int? _maxCycles(dynamic v) => v is num && v.isFinite && v >= 1 ? v.floor() : null;

  /// A numeric `pot.maxCycles` below 1: the rules accept no duration, so the pot is not offered.
  static bool _noCycles(dynamic v) => v is num && (!v.isFinite || v < 1);

  int minFor(String currency) => minContribution[currency] ?? 1;
}

/// The late contribution penalty a region offers (F23,
/// `finance_settings/{regionId}_tontines.penalty`): whether the creator may
/// set one, the days of grace copied onto each new tontine, and the most they
/// may set per currency (minor units; a currency without one has no limit).
class TontinePenaltyConfig {
  final bool enabled;

  /// 0 to 60; missing = 0.
  final int graceDays;
  final Map<String, int> max;

  const TontinePenaltyConfig({this.enabled = false, this.graceDays = 0, this.max = const {}});

  static const TontinePenaltyConfig off = TontinePenaltyConfig();

  /// Read tolerantly (a hand edit, text numbers): anything missing or
  /// malformed is off, no grace, no limit.
  static TontinePenaltyConfig parse(dynamic raw) {
    if (raw is! Map) return off;
    final dynamic e = raw['enabled'];
    return TontinePenaltyConfig(
      enabled: e == true || e == 1 || '${e ?? ''}'.trim().toLowerCase() == 'true' || '${e ?? ''}'.trim() == '1',
      graceDays: _number(raw['graceDays'])?.clamp(0, 60).toInt() ?? 0,
      max: raw['max'] is Map
          ? {
              for (final m in (raw['max'] as Map).entries)
                if (_number(m.value) case final int v when v >= 0) m.key.toString(): v,
            }
          : const {},
    );
  }

  /// A whole number (or its text), or null.
  static int? _number(dynamic v) {
    final num? n = v is num ? v : num.tryParse('${v ?? ''}'.trim());
    return n == null || !n.isFinite ? null : n.round();
  }

  int? maxFor(String currency) => max[currency];

  /// Why a new tontine cannot have a penalty of [amount] (minor units, 0 =
  /// none), as a reason key; null when it can.
  String? problem(int amount, String currency) {
    if (amount == 0) return null;
    if (amount < 0) return 'amount_out_of_range';
    if (!enabled) return 'penalty_unavailable';
    final int? most = maxFor(currency);
    return most != null && amount > most ? 'penalty_above_max' : null;
  }
}

/// A savings goal as the server stores it (`savings_goals/{id}`).
class SavingsGoal {
  final String id;
  final String name;
  final String purpose;
  final String description;
  final String ownerId;
  final List<String> memberIds;
  final List<String> invitedIds;
  final String currency;
  final int targetAmount;

  /// Funds ACTUALLY deposited (the goal account's balance), never the target.
  final int savedAmount;
  final DateTime? deadline;
  final String status;
  final String? frequency;
  final int scheduleAmount;

  /// The region it was created in (`regionId`): its savings settings apply.
  final String regionId;

  /// Spideli's commission on each payout from the goal, in %, fixed when the
  /// goal was created (F8). A goal without the field (created before F8)
  /// pays none.
  final double commissionPercent;

  /// F84: the region's deadline rates, copied at creation onto a goal with a
  /// deadline (null: not copied; the single rate applies on that side).
  final double? commissionBeforeDeadlinePercent;
  final double? commissionAfterDeadlinePercent;

  const SavingsGoal({
    required this.id,
    required this.name,
    required this.purpose,
    required this.description,
    required this.ownerId,
    required this.memberIds,
    required this.invitedIds,
    required this.currency,
    required this.targetAmount,
    required this.savedAmount,
    required this.deadline,
    required this.status,
    required this.frequency,
    required this.scheduleAmount,
    this.regionId = '',
    this.commissionPercent = 0.0,
    this.commissionBeforeDeadlinePercent,
    this.commissionAfterDeadlinePercent,
  });

  static SavingsGoal fromMap(Map<String, dynamic> m, DateTime? Function(dynamic) toDate) {
    final schedule = m['schedule'] is Map ? Map<String, dynamic>.from(m['schedule'] as Map) : const <String, dynamic>{};
    return SavingsGoal(
      id: m['id']?.toString() ?? '',
      name: m['name']?.toString() ?? '',
      purpose: m['purpose']?.toString() ?? 'other',
      description: m['description']?.toString() ?? '',
      ownerId: m['ownerId']?.toString() ?? '',
      memberIds: _strings(m['memberIds']),
      invitedIds: _strings(m['invitedIds']),
      currency: m['currency']?.toString() ?? '',
      targetAmount: _int(m['targetAmount']),
      savedAmount: _int(m['savedAmount']),
      deadline: toDate(m['deadline']),
      status: m['status']?.toString() ?? 'active',
      frequency: Frequency.all.contains(schedule['frequency']) ? schedule['frequency'].toString() : null,
      scheduleAmount: _int(schedule['amount']),
      regionId: m['regionId']?.toString() ?? '',
      commissionPercent: TontineCommission.percentOf(m['commissionPercent']),
      commissionBeforeDeadlinePercent: SavingsRate.optional(m['commissionBeforeDeadlinePercent']),
      commissionAfterDeadlinePercent: SavingsRate.optional(m['commissionAfterDeadlinePercent']),
    );
  }

  /// F84: the goal carries the deadline rates (it was created with a deadline
  /// in a region that had them). Its deadline is then fixed.
  bool get hasDeadlineRates => deadline != null && (commissionBeforeDeadlinePercent != null || commissionAfterDeadlinePercent != null);

  /// The rate a payout takes at [now] (F84): before the deadline its "before"
  /// rate, on or after it (the deadline is the start of the chosen day) its
  /// "on or after" rate, a blank one the single [commissionPercent]; every
  /// other goal its single rate (F8). The security rules work it out the
  /// same way from the request's time.
  SavingsRate rateAt(DateTime now) {
    final DateTime? d = deadline;
    if (d == null || !hasDeadlineRates) return SavingsRate(commissionPercent, SavingsRate.flat);
    final double? side = now.isBefore(d) ? commissionBeforeDeadlinePercent : commissionAfterDeadlinePercent;
    if (side == null) return SavingsRate(commissionPercent, SavingsRate.flat);
    return SavingsRate(side, now.isBefore(d) ? SavingsRate.beforeDeadline : SavingsRate.afterDeadline);
  }

  /// The rate before the deadline and from it, a blank one the single rate
  /// (only meaningful with [hasDeadlineRates]).
  double get rateBeforeDeadline => commissionBeforeDeadlinePercent ?? commissionPercent;
  double get rateFromDeadline => commissionAfterDeadlinePercent ?? commissionPercent;

  bool get isGroup => memberIds.length > 1 || invitedIds.isNotEmpty;

  /// The owner alone holds money in it (pending invitations do not count):
  /// the owner withdraws and cancels directly. A group goal's withdrawals
  /// and cancellation are decided by the admin.
  bool get isSolo => memberIds.length <= 1;
  bool get isActive => status == 'active';

  /// The goal's ledger account (`financial_accounts/goal_{id}`).
  String get accountId => FinanceLedger.goalAccountId(id);
  int get remaining => targetAmount - savedAmount > 0 ? targetAmount - savedAmount : 0;
  double get progress => targetAmount <= 0 ? 0 : (savedAmount / targetAmount).clamp(0, 1).toDouble();
}

class DatedAmount {
  final DateTime at;
  final int amount;
  const DatedAmount(this.at, this.amount);
}

abstract final class SavingsProjection {
  /// Expected monthly saving: the schedule when there is one, else the
  /// average of the SUCCEEDED contributions since the first one (at least a
  /// one-month window, so one early deposit does not look like a monthly rate).
  static double monthlyRate(SavingsGoal goal, List<DatedAmount> contributions, DateTime now) {
    if (goal.frequency != null && goal.scheduleAmount > 0) return goal.scheduleAmount * Frequency.perMonth(goal.frequency);
    if (contributions.isEmpty) return 0;
    final first = contributions.map((c) => c.at).reduce((a, b) => a.isBefore(b) ? a : b);
    final double months = now.difference(first).inDays / 30.44;
    final int total = contributions.fold(0, (s, c) => s + c.amount);
    return total / (months < 1 ? 1 : months);
  }

  /// When the target would be reached at [monthlyRate]; now when already
  /// reached; null when nothing is being saved.
  static DateTime? projectedCompletion(SavingsGoal goal, double monthlyRate, DateTime now) {
    if (goal.remaining == 0) return now;
    if (monthlyRate <= 0) return null;
    return now.add(Duration(days: (goal.remaining / monthlyRate * 30.44).ceil()));
  }

  /// The monthly amount still needed to reach the target by the deadline
  /// (null without a deadline; the whole remainder when it is this month or past).
  static int? neededMonthly(SavingsGoal goal, DateTime now) {
    final d = goal.deadline;
    if (d == null) return null;
    if (goal.remaining == 0) return 0;
    final int months = (d.year - now.year) * 12 + d.month - now.month;
    return months <= 0 ? goal.remaining : (goal.remaining / months).ceil();
  }

  static bool? onTrack(SavingsGoal goal, DateTime? projected) {
    if (goal.deadline == null || projected == null) return null;
    return !projected.isAfter(goal.deadline!);
  }
}

/// A tontine as the server stores it (`tontines/{id}`).
class Tontine {
  final String id;
  final String name;
  final String description;
  final String rules;
  final String currency;
  final int contributionAmount;
  final String frequency;
  final int membersLimit;
  final String payoutOrderMethod;
  final String status;
  final List<String> adminIds;
  final List<String> memberIds;
  final int currentCycle;
  final DateTime? startDate;
  final DateTime? nextDueAt;

  /// The region it was created in (`regionId`): its tontine settings apply.
  final String regionId;

  /// The type of tontine: "professional" | "association" | "group" (missing/default = "group").
  final String type;

  /// The company / association uid sponsoring this tontine (professional and association only).
  final String? sponsorId;

  /// Spideli's commission on each payout, in %, fixed when the tontine was
  /// created (F21). A tontine without the field (created before 16 Nov
  /// 2026) pays none.
  final double commissionPercent;

  /// Who created it: always an administrator, and the only one who may
  /// change the administrators (F23).
  final String createdBy;

  /// What a member who did not pay a cycle in time owes its beneficiary
  /// (F23, minor units), fixed at creation; 0 (every tontine created
  /// before) = no penalty.
  final int penaltyAmount;

  /// The region's days of grace when it was created (F23).
  final int penaltyGraceDays;

  /// F31: what each member receives (before the commission, minor units)
  /// and the number of cycles, both fixed at creation; 0 for a tontine
  /// without a pot (one cycle per member, as before).
  final int potAmount;
  final int durationCycles;

  /// F31: a restart, the finished tontine it continues, and its round (0 when missing).
  final String? previousTontineId;
  final int round;

  final DateTime? completedAt;

  /// F32: when it was started (no settings change nor deletion after), and
  /// the version of its terms (missing = 1, + 1 at each change of them).
  final DateTime? startedAt;
  final int termsVersion;

  /// F32: deleted by its creator before its first cycle.
  final DateTime? cancelledAt;
  final String cancelReason;

  const Tontine({
    required this.id,
    required this.name,
    required this.description,
    required this.rules,
    required this.currency,
    required this.contributionAmount,
    required this.frequency,
    required this.membersLimit,
    required this.payoutOrderMethod,
    required this.status,
    required this.adminIds,
    required this.memberIds,
    required this.currentCycle,
    required this.startDate,
    required this.nextDueAt,
    this.regionId = '',
    this.type = 'group',
    this.sponsorId,
    this.commissionPercent = 0.0,
    this.createdBy = '',
    this.penaltyAmount = 0,
    this.penaltyGraceDays = 0,
    this.potAmount = 0,
    this.durationCycles = 0,
    this.previousTontineId,
    this.round = 0,
    this.completedAt,
    this.startedAt,
    this.termsVersion = 1,
    this.cancelledAt,
    this.cancelReason = '',
  });

  static Tontine fromMap(Map<String, dynamic> m, DateTime? Function(dynamic) toDate) => Tontine(
        id: m['id']?.toString() ?? '',
        name: m['name']?.toString() ?? '',
        description: m['description']?.toString() ?? '',
        rules: m['rules']?.toString() ?? '',
        currency: m['currency']?.toString() ?? '',
        contributionAmount: _int(m['contributionAmount']),
        frequency: m['frequency']?.toString() ?? Frequency.monthly,
        membersLimit: _int(m['membersLimit']),
        payoutOrderMethod: m['payoutOrderMethod']?.toString() ?? 'fixed',
        status: m['status']?.toString() ?? 'forming',
        adminIds: _strings(m['adminIds']),
        memberIds: _strings(m['memberIds']),
        currentCycle: _int(m['currentCycle']),
        startDate: toDate(m['startDate']),
        nextDueAt: toDate(m['nextDueAt']),
        regionId: m['regionId']?.toString() ?? '',
        type: m['type']?.toString().isNotEmpty == true ? m['type']!.toString() : 'group',
        sponsorId: m['sponsorId']?.toString(),
        commissionPercent: TontineCommission.percentOf(m['commissionPercent']),
        createdBy: m['createdBy']?.toString() ?? '',
        penaltyAmount: max(0, _int(m['penaltyAmount'])),
        penaltyGraceDays: max(0, _int(m['penaltyGraceDays'])),
        potAmount: max(0, _int(m['potAmount'])),
        durationCycles: max(0, _int(m['durationCycles'])),
        previousTontineId: (m['previousTontineId'] ?? '').toString().isEmpty ? null : m['previousTontineId'].toString(),
        round: max(0, _int(m['round'])),
        completedAt: toDate(m['completedAt']),
        startedAt: toDate(m['startedAt']),
        termsVersion: _int(m['termsVersion']) < 1 ? 1 : _int(m['termsVersion']),
        cancelledAt: toDate(m['cancelledAt']),
        cancelReason: (m['cancelReason'] ?? '').toString().trim(),
      );

  /// An administrator: the creator, and the members they designated (F23).
  /// Every administrator does the same things, except changing the
  /// administrators ([isCreator]).
  bool isAdmin(String uid) => adminIds.contains(uid);

  bool isCreator(String uid) => createdBy.isNotEmpty && createdBy == uid;

  /// The penalty a late member owes, or null when it has none (F23).
  TontinePenaltyTerms? get penaltyTerms => TontinePenaltyTerms.of({'penaltyAmount': penaltyAmount, 'penaltyGraceDays': penaltyGraceDays, 'currency': currency});

  /// In a professional tontine, the HR administrator is in adminIds but NOT in memberIds (does not contribute).
  bool isHrAdmin(String uid) => isProfessional && adminIds.contains(uid) && !memberIds.contains(uid);

  bool get isProfessional => type == 'professional';
  bool get isAssociation => type == 'association';
  bool get isGroup => type == 'group' || type.isEmpty;

  /// The pot's ledger account (`financial_accounts/tontine_{id}`).
  String get potAccountId => FinanceLedger.tontineAccountId(id);

  /// A tontine with a pot and a duration (F31); without, everything works as before.
  bool get hasPot => potAmount > 0 && durationCycles > 0;

  /// What each beneficiary receives per cycle: the pot (F31), else what the members pay.
  int get potPerCycle => hasPot ? potAmount : contributionAmount * memberIds.length;

  /// The number of cycles: the duration (F31), else one per member.
  int get cycleCount => hasPot ? durationCycles : memberIds.length;

  /// Client point 69: a pot with fewer places than cycles, so the payout
  /// order is repeated and each member receives the pot [turnsEach] times.
  bool get repeatsTurns => hasPot && TontinePlan.repeats(membersLimit, durationCycles);

  /// How many times each member receives the pot (1 unless [repeatsTurns]).
  int get turnsEach => hasPot ? TontinePlan.turns(membersLimit, durationCycles) : 1;

  bool get isForming => status == 'forming';
  bool get isActive => status == 'active';
  bool get isCompleted => status == 'completed';
  bool get isCancelled => status == 'cancelled';

  /// F32: the settings its creator may change, as stored (to compare with a change).
  Map<String, dynamic> get storedSettings => {
        'name': name,
        'description': description,
        if (hasPot) ...{'potAmount': potAmount, 'durationCycles': durationCycles},
        'contributionAmount': contributionAmount,
        'frequency': frequency,
        'startDate': startDate,
        'payoutOrderMethod': payoutOrderMethod,
        'penaltyAmount': penaltyAmount,
        'rules': rules,
        'membersLimit': membersLimit,
      };

  /// F32: its creator may still modify or delete it: forming and never started.
  bool editableBy(String uid) => isCreator(uid) && isForming && startedAt == null;

  /// The full schedule: one date per cycle ([cycleCount]), from [startDate].
  List<DateTime> schedule() {
    final start = startDate;
    if (start == null || cycleCount <= 0) return const [];
    final out = <DateTime>[start];
    while (out.length < cycleCount) {
      out.add(Frequency.next(out.last, frequency));
    }
    return out;
  }

  static String statusLabel(String? s) => const {
        'forming': 'Forming',
        'active': 'Active',
        'completed': 'Completed',
        'suspended': 'Suspended',
        'cancelled': 'Deleted',
      }[s] ??
      (s ?? '-');

  static String typeLabel(String? t) => switch (t) {
        'professional' => 'Professional',
        'association' => 'Association',
        _ => 'Group',
      };
}

/// Admin actions the app offers (the security rules re-check every one).
/// Spideli's commission on a tontine payout (F21,
/// APP-SPEC-F21-TONTINE-COMMISSION section 3), as the admin's payout takes it.
abstract final class TontineCommission {
  /// A stored percentage: a number (or numeric text) from 0 to 99; anything
  /// else, blank or absent, is 0.
  static double percentOf(dynamic v) {
    final double? d = v is num ? v.toDouble() : double.tryParse('${v ?? ''}'.trim());
    if (d == null || !d.isFinite || d <= 0) return 0.0;
    return d > 99 ? 99.0 : d;
  }

  /// The split of a cycle that collected [gross] (minor units):
  /// commission = round(gross x [percent] / 100), never all of it (the
  /// member always receives something); paid = gross - commission.
  static ({int gross, int commission, int paid}) split(int gross, double percent) {
    final double pct = percentOf(percent);
    int commission = gross <= 0 || pct <= 0 ? 0 : (gross * pct / 100).round();
    if (commission > gross - 1) commission = gross - 1;
    if (commission < 0) commission = 0;
    return (gross: gross, commission: commission, paid: gross - commission);
  }

  /// A payout record's split: once paid, what it stored (`amount` received,
  /// `grossAmount`, `commission`; a payout made before F21 has neither, so
  /// all of it was received); awaiting approval, its `amount` is what the
  /// cycle collected and the commission is still to come off at [percent].
  static ({int gross, int commission, int paid}) ofPayout(Map<String, dynamic> payout, double percent) {
    final int amount = _int(payout['amount']);
    if (payout['status'] != 'paid') return split(amount, percent);
    final int commission = _int(payout['commission']);
    return (gross: payout['grossAmount'] == null ? amount + commission : _int(payout['grossAmount']), commission: commission, paid: amount);
  }

  /// "2", "2.5", "0.25", "0.125": the percentage without trailing zeros;
  /// in French with a decimal comma ("0,5", seen with F84's rates).
  static String label(double percent) {
    final String s = percentOf(percent).toStringAsFixed(4);
    final String t = s.contains('.') ? s.replaceFirst(RegExp(r'\.?0+$'), '') : s;
    return Get.locale?.languageCode == 'fr' ? t.replaceAll('.', ',') : t;
  }
}

/// The penalty a tontine's members agree to (F23): `penaltyAmount` (minor
/// units), `penaltyGraceDays` and the currency of `tontines/{id}`, copied onto
/// each invitation (an invitee may not be able to read the tontine).
class TontinePenaltyTerms {
  final int amount;
  final int graceDays;
  final String currency;

  const TontinePenaltyTerms({required this.amount, required this.graceDays, required this.currency});

  /// Of a stored tontine or invitation; null without a penalty.
  static TontinePenaltyTerms? of(Map<String, dynamic>? m) {
    final int amount = _int(m?['penaltyAmount']);
    if (m == null || amount <= 0) return null;
    return TontinePenaltyTerms(amount: amount, graceDays: max(0, _int(m['penaltyGraceDays'])), currency: m['currency']?.toString() ?? '');
  }

  /// The days after the due date from which an unpaid contribution is late:
  /// the daily job decides at dueDate + (1 + grace) days (spec 3.4).
  int get lateAfterDays => 1 + graceDays;

  /// The sentence shown before joining (translation key with `@days` and
  /// `@amount`).
  static const String notice =
      'A member who has not paid @days after the due date pays a penalty of @amount to the member receiving that cycle. No penalty if nobody paid.';
}

/// A late contribution penalty (`tontine_penalties/{cycleId}_{uid}`, F23):
/// recorded by the admin's daily job (`owed`), paid by the member in the app
/// (`paid`) or cancelled by the panel (`waived`).
class TontinePenalty {
  final String id;
  final String tontineId;
  final String tontineName;
  final int cycleNumber;
  final String userId;

  /// The member who was to receive the cycle: the penalty is theirs, all of
  /// it (F31: with several beneficiaries, one penalty each, its share).
  final String beneficiaryUserId;
  final String regionId;
  final String currency;
  final int amount;
  final String status;
  final DateTime? dueDate;
  final DateTime? createdAt;
  final DateTime? paidAt;
  final String reference;
  final String waivedReason;

  const TontinePenalty({
    required this.id,
    required this.tontineId,
    required this.tontineName,
    required this.cycleNumber,
    required this.userId,
    required this.beneficiaryUserId,
    required this.regionId,
    required this.currency,
    required this.amount,
    required this.status,
    this.dueDate,
    this.createdAt,
    this.paidAt,
    this.reference = '',
    this.waivedReason = '',
  });

  static TontinePenalty fromMap(Map<String, dynamic> m, DateTime? Function(dynamic) toDate) => TontinePenalty(
        id: m['id']?.toString() ?? '',
        tontineId: m['tontineId']?.toString() ?? '',
        tontineName: m['tontineName']?.toString() ?? '',
        cycleNumber: _int(m['cycleNumber']),
        userId: m['userId']?.toString() ?? '',
        beneficiaryUserId: m['beneficiaryUserId']?.toString() ?? '',
        regionId: m['regionId']?.toString() ?? '',
        currency: m['currency']?.toString() ?? '',
        amount: _int(m['amount']),
        status: m['status']?.toString() ?? '',
        dueDate: toDate(m['dueDate']),
        createdAt: toDate(m['createdAt']),
        paidAt: toDate(m['paidAt']),
        reference: m['reference']?.toString() ?? '',
        waivedReason: (m['waivedReason'] ?? '').toString().trim(),
      );

  bool get isOwed => status == 'owed';
  bool get isWaived => status == 'waived';

  /// The status chip's key: owed stands out, a waived one reads as cancelled.
  String get chip => isOwed ? 'overdue' : (isWaived ? 'cancelled' : status);

  /// F31: the penalties still owed for one late contribution, shared
  /// between the cycle's beneficiaries (`{cycleId}_{uid}_{beneficiaryUid}`),
  /// together; every other one alone. In the order of [all].
  static List<List<TontinePenalty>> grouped(Iterable<TontinePenalty> all) {
    final out = <String, List<TontinePenalty>>{};
    for (final p in all) {
      out.putIfAbsent(p.isOwed ? 'owed:${p.tontineId}:${p.cycleNumber}:${p.userId}' : 'one:${p.id}', () => []).add(p);
    }
    return out.values.toList();
  }

  /// Client point 69: a penalty the member would owe to themself (they were
  /// the cycle's beneficiary). The app never asks for it: the rules of
  /// paying refuse it ([TontineWrites.penaltyBlocker]), so it is not shown.
  bool get isOwnBeneficiary => beneficiaryUserId.isNotEmpty && beneficiaryUserId == userId;

  /// The penalties shown to a member: never one to themself ([isOwnBeneficiary]).
  static List<TontinePenalty> payableTo(Iterable<TontinePenalty> all) => [for (final p in all) if (!p.isOwnBeneficiary) p];

  /// Those still owed first, then the newest first.
  static List<TontinePenalty> sorted(Iterable<TontinePenalty> all) => all.toList()
    ..sort((a, b) {
      if (a.isOwed != b.isOwed) return a.isOwed ? -1 : 1;
      return (b.createdAt ?? b.dueDate ?? DateTime(0)).compareTo(a.createdAt ?? a.dueDate ?? DateTime(0));
    });
}

abstract final class TontineActions {
  /// Inviting: an admin, while the tontine is forming (the members, amount
  /// and order are fixed once it starts), below its size.
  static bool canInvite(Tontine t, String uid, int activeAndInvited) => t.isAdmin(uid) && t.isForming && activeAndInvited < t.membersLimit;

  /// The members who take part: active and in `memberIds`. A professional
  /// tontine's HR administrator has an active membership but is not a member
  /// (F12): no seat, no payout position, no contribution.
  static List<Map<String, dynamic>> contributing(Tontine t, List<Map<String, dynamic>> members) =>
      members.where((m) => m['status'] == 'active' && t.memberIds.contains(m['userId'])).toList();

  /// The administrators who are not members (a professional tontine's HR administrator).
  static List<Map<String, dynamic>> staff(Tontine t, List<Map<String, dynamic>> members) =>
      members.where((m) => m['status'] == 'active' && t.isHrAdmin(m['userId']?.toString() ?? '')).toList();

  /// The seats of [Tontine.membersLimit] taken: the members and the people invited.
  static int seatsTaken(Tontine t, List<Map<String, dynamic>> members) =>
      members.where((m) => m['status'] == 'invited' || (m['status'] == 'active' && t.memberIds.contains(m['userId']))).length;

  /// Start: an admin, while forming, with enough members and a complete payout order.
  static String? startBlocker(Tontine t, String uid, TontineConfig cfg, List<String> payoutOrder) {
    if (!t.isAdmin(uid)) return 'Only an administrator of the tontine can start it.';
    if (!t.isForming) return 'This tontine has already started.';
    if (t.memberIds.length < cfg.minMembers) return 'More members are needed to start.';
    // Client point 69: fewer places than cycles only in whole rounds (a tontine stored otherwise,
    // which the app and the rules never create, would start with no cycle), and every place taken
    // (key with @n = the places).
    if (t.repeatsTurns && t.durationCycles % t.membersLimit != 0) return TontinePlan.cyclesNotMultiple;
    if (t.repeatsTurns && t.memberIds.length != t.membersLimit) return TontinePlan.allMembersNeeded;
    // F31: every cycle pays somebody (key with @n).
    if (t.hasPot && !t.repeatsTurns && t.memberIds.length < t.durationCycles) return TontinePlan.tooFewMembers;
    if (t.hasPot && TontinePlan.tooMany(t.memberIds.length, t.durationCycles)) return TontinePlan.tooManyPerCycle;
    if (t.payoutOrderMethod == 'fixed' && (payoutOrder.length != t.memberIds.length || !t.memberIds.every(payoutOrder.contains))) {
      return 'Set the payout order for every member first.';
    }
    return null;
  }
}

/// F31 (APP-SPEC-F31 section 4): the plan of a tontine with a pot. Over
/// `members` in payout order and `duration` cycles, cycle k pays
/// n(k) = floor(members x k / duration) - floor(members x (k - 1) / duration)
/// members: everybody receives exactly once and the fund (the pot account)
/// is never negative and ends at 0.
/// Client point 69: with fewer places (`membersLimit`) than cycles, the
/// duration is a whole number of rounds of the members ([repeats]): cycle k
/// pays order[(k - 1) mod members], each member receives the pot
/// duration / members times ([turns]) and pays pot / members a cycle, so the
/// fund is 0 after every cycle. Every place must be taken before the start.
abstract final class TontinePlan {
  /// The start refusal (key, @n = the duration).
  static const String tooFewMembers = 'At least @n members are needed for @n cycles';

  /// Client point 69: the start refusal while a place is empty, when the
  /// places are fewer than the cycles (key, @n = the places).
  static const String allMembersNeeded = 'All @n members must have joined before the tontine starts.';

  /// Client point 69: each member receives the pot several times (key, @k).
  static const String turnsText = 'Each member receives the pot @k times.';

  /// Client point 69: the refusals of a plan with fewer places than cycles
  /// (keys). [cyclesNotMultiple] in the spec's words (F69 §4.3, 23 Dec 2026;
  /// @m = the places, @list = [exampleDurations], "3, 6, 9 or 12").
  static const String cyclesNotMultiple = 'With more cycles than members, the duration must be a multiple of the number of members (e.g. @m members: @list cycles).';
  static const String notDivisibleByMembers = 'The pot must be divisible by the number of members.';

  /// F69 §4.4: the plan under the amount when the order is repeated (key:
  /// @m places, @d cycles, @r rounds, @amount the pot each member receives).
  /// Always plural: at least 2 places, 4 cycles and 2 rounds.
  static const String roundsPlan = '@m members · @d cycles · @r rounds: each member receives @amount @r times';

  /// F69 §4.3: the durations [members] places allow once they are fewer
  /// than the cycles, for the refusal's example: the first four multiples of
  /// [members] up to [maxCycles] (3 members: 3, 6, 9, 12); [members] when
  /// none fits.
  static List<int> exampleDurations(int members, {int? maxCycles}) {
    if (members <= 0) return const [];
    final List<int> out = [
      for (int k = 1; k <= 4; k++)
        if (maxCycles == null || members * k <= maxCycles) members * k,
    ];
    return out.isEmpty ? [members] : out;
  }

  /// Client point 69: the only administrator receives several times, and
  /// nobody else may approve their payouts ([TontineWrites.waitsForSpideli]) (key, @k).
  static const String soleAdminTurns =
      'You are the only administrator: Spideli approves each of your @k payouts. Make another member an administrator so that they can approve them.';

  /// The start refusal when a member of `memberIds` has no active membership (key).
  static const String inactiveMember = 'Every member must be active before the tontine starts.';

  /// The most members one cycle may pay (closing a cycle reads each of its payouts).
  static const int maxPerCycle = 6;

  /// The refusal when a cycle would pay more than [maxPerCycle] (key, @most).
  static const String tooManyPerCycle = 'At most @most members can receive in one cycle: choose more cycles or fewer members.';

  /// Whether [members] over [duration] cycles pay more than [maxPerCycle] in a cycle (ceil(members / duration)).
  static bool tooMany(int members, int duration) => duration > 0 && (members + duration - 1) ~/ duration > maxPerCycle;

  /// Client point 69: whether [members] places are fewer than the
  /// [duration] cycles, so the payout order is repeated.
  static bool repeats(int members, int duration) => members > 0 && members < duration;

  /// Client point 69: how many times each member receives the pot:
  /// duration / members when the order is repeated a whole number of times, else 1.
  static int turns(int members, int duration) => repeats(members, duration) && duration % members == 0 ? duration ~/ members : 1;

  /// What the pot is divided by for the contribution: the places when they
  /// are fewer than the cycles (client point 69), else the cycles.
  static int divisor(int members, int duration) => repeats(members, duration) ? members : duration;

  /// n(k) for k = 1..[duration]; empty unless both are positive. With fewer
  /// members than cycles (client point 69): one a cycle when [duration] is a
  /// multiple of [members], else empty (no plan).
  static List<int> counts(int members, int duration) {
    if (members <= 0 || duration <= 0) return const [];
    if (repeats(members, duration)) return duration % members == 0 ? List<int>.filled(duration, 1) : const [];
    return [for (int k = 1; k <= duration; k++) members * k ~/ duration - members * (k - 1) ~/ duration];
  }

  /// The beneficiaries of each cycle: [order] taken in turn by [counts].
  /// With fewer members than cycles (client point 69), one a cycle, the same
  /// order every round: cycle k pays order[(k - 1) mod members].
  static List<List<String>> beneficiaries(List<String> order, int duration) {
    if (repeats(order.length, duration)) {
      if (duration % order.length != 0) return const [];
      return [
        for (int k = 0; k < duration; k++) [order[k % order.length]],
      ];
    }
    final out = <List<String>>[];
    int from = 0;
    for (final n in counts(order.length, duration)) {
      out.add(order.sublist(from, from + n));
      from += n;
    }
    return out;
  }

  /// The fund after each cycle: k x members x contribution -
  /// floor(members x k / duration) x pot; with fewer members than cycles
  /// (client point 69) one pot a cycle, so k x pot.
  static List<int> fundAfter(int members, int duration, int contribution, int pot) => [
        if (members > 0 && duration > 0)
          for (int k = 1; k <= duration; k++) k * members * contribution - (repeats(members, duration) ? k : members * k ~/ duration) * pot,
      ];

  /// The contribution of [pot] over [duration] cycles, or null when it is not
  /// a whole amount (minor units). Client point 69: with [members] places
  /// fewer than the cycles, the pot is shared by the places (pot / members),
  /// and there is none unless [duration] is a multiple of [members].
  static int? contribution(int pot, int duration, {int? members}) {
    if (pot <= 0 || duration <= 0) return null;
    final int places = members ?? duration;
    if (repeats(places, duration) && duration % places != 0) return null;
    final int by = divisor(places, duration);
    return pot % by == 0 ? pot ~/ by : null;
  }

  /// The nearest pots around [pot] that [duration] divides (the lower one
  /// only when its contribution is at least [min]). Client point 69: pass
  /// [divisor] (the places when fewer than the cycles).
  static List<int> nearestPots(int pot, int duration, {int min = 1}) {
    if (pot <= 0 || duration <= 0 || pot % duration == 0) return const [];
    final int lower = pot - pot % duration;
    // The upper one too gives at least the minimum.
    final int upper = max(lower + duration, min * duration);
    return [if (lower > 0 && lower ~/ duration >= min) lower, upper];
  }

  /// The cycle (1..) whose [plan] pays [uid], or null.
  static int? cycleOf(String uid, List<List<String>> plan) {
    for (final (i, b) in plan.indexed) {
      if (b.contains(uid)) return i + 1;
    }
    return null;
  }

  /// Why [pot] over [duration] cycles with up to [membersLimit] members
  /// cannot be created in [currency], as a reason code, or null.
  static String? problem({required int pot, required int duration, required int membersLimit, required TontineConfig cfg, required String currency}) {
    if (pot <= 0 || duration <= 0) return 'pot_missing';
    final int? max = cfg.potMaxCycles;
    if (max != null && duration > max) return 'pot_too_long';
    return shareProblem(pot: pot, duration: duration, membersLimit: membersLimit, cfg: cfg, currency: currency);
  }

  /// What [problem] checks of how the pot is shared between [membersLimit]
  /// places and [duration] cycles (both positive), as a reason code, or
  /// null. Client point 69: fewer places than cycles is allowed when the
  /// cycles are a multiple of the places and the places divide the pot.
  static String? shareProblem({required int pot, required int duration, required int membersLimit, required TontineConfig cfg, required String currency}) {
    final bool repeated = repeats(membersLimit, duration);
    if (repeated && duration % membersLimit != 0) return 'pot_cycles_not_multiple';
    final int? each = contribution(pot, duration, members: membersLimit);
    if (each == null) return repeated ? 'pot_not_divisible_by_members' : 'pot_not_whole';
    if (each < cfg.minFor(currency)) return 'pot_below_minimum';
    if (tooMany(membersLimit, duration)) return 'pot_too_many_per_cycle';
    return null;
  }

  /// The text of a [problem] (keys: @max cycles, @min contribution, @n cycles, @most per cycle;
  /// @m places and @list durations, FinanceGroupService.multipleParams).
  static String message(String code) => switch (code) {
        'pot_too_long' => 'At most @max cycles.',
        'pot_not_whole' => 'The pot must be divisible by the number of cycles.',
        'pot_below_minimum' => 'The contribution is below the minimum of @min.',
        'pot_members_below_duration' => 'At least @n members are needed for @n cycles',
        'pot_cycles_not_multiple' => cyclesNotMultiple,
        'pot_not_divisible_by_members' => notDivisibleByMembers,
        'pot_too_many_per_cycle' => tooManyPerCycle,
        _ => 'Enter the pot and the number of cycles.',
      };
}

/// F32: the user's tontines as the lists show them: a deleted one leaves
/// them, and only its creator finds it again under "Deleted".
abstract final class TontineLists {
  static ({List<Tontine> shown, List<Tontine> deleted}) of(List<Tontine> all, String uid) => (
        shown: [for (final t in all) if (!t.isCancelled) t],
        deleted: [for (final t in all) if (t.isCancelled && t.isCreator(uid)) t],
      );
}

/// F32: the texts of a change or a deletion (keys).
abstract final class TontineChangeText {
  static const String stale = 'The terms of this tontine changed: check them before joining.';
  static const String seats = 'At least @n places are needed: the members and the people invited.';
  static const String potNotEmpty = 'There is money in the pot of this tontine: it cannot be deleted.';
  static const String termsPush = '@creator changed @tontine: @changes. Accept again to take part.';
  static const String updatedPush = '@creator changed @tontine: @changes.';
  static const String cancelledPush = '@creator deleted @tontine before its first cycle.';
  static const String deleted = 'This tontine was deleted by its creator';

  /// The name of a setting ([TontineWrites.editable]).
  static String label(String field) => switch (field) {
        'name' => 'Name',
        'description' => 'Description',
        'potAmount' => 'Pot',
        'durationCycles' => 'Duration',
        'contributionAmount' => 'Contribution',
        'frequency' => 'Frequency',
        'startDate' => 'First contribution date',
        'payoutOrderMethod' => 'Who receives the pot first',
        'penaltyAmount' => 'Penalty for a late contribution',
        'membersLimit' => 'Number of members',
        _ => 'Rules',
      };
}

/// F31 (spec 5.6): restarting a finished tontine as a new one, linked to it.
abstract final class TontineRestart {
  /// Refused: the tontine has a restart already (key).
  static const String already = 'This tontine has already been restarted.';

  /// What an invitation to a restart compares with the finished tontine
  /// (fields of the tontine and of the invitation, same names).
  static const List<String> compared = [
    'potAmount',
    'durationCycles',
    'contributionAmount',
    'frequency',
    'membersLimit',
    'payoutOrderMethod',
    'penaltyAmount',
    'commissionPercent',
    'rules',
  ];

  /// "Restart this tontine": its creator, once it is completed, where its
  /// region offers it (an older tontine without a region cannot: the new one
  /// keeps its region), and only while no tontine continues it ([restarted]).
  static bool offered(Tontine t, String uid, TontineConfig? cfg, {required bool restarted}) =>
      t.isCompleted && t.isCreator(uid) && t.regionId.isNotEmpty && cfg?.restartEnabled == true && !restarted;

  /// The round of the new tontine: the finished one's (1 when missing) + 1.
  static int nextRound(Tontine old) => (old.round < 1 ? 1 : old.round) + 1;

  /// The terms in [compared] whose value differs between [before] (the
  /// finished tontine) and [after] (the invitation): missing reads as 0 or ''.
  static List<String> changed(Map<String, dynamic> before, Map<String, dynamic> after) {
    Object norm(String k, dynamic v) => switch (k) {
          'frequency' || 'payoutOrderMethod' || 'rules' => (v ?? '').toString().trim(),
          'commissionPercent' => TontineCommission.percentOf(v),
          _ => _int(v),
        };
    return [for (final k in compared) if (norm(k, before[k]) != norm(k, after[k])) k];
  }
}

/// The automatic payment of contributions a region offers (F29,
/// `finance_settings/{regionId}_tontines.autopay`): whether members may
/// authorize it, and the earliest day before the due date they may choose.
class TontineAutopayConfig {
  static const int defaultMaxDays = 7;

  final bool enabled;

  /// 0 to 30; missing = 7.
  final int maxDaysBefore;

  const TontineAutopayConfig({this.enabled = false, this.maxDaysBefore = defaultMaxDays});

  static const TontineAutopayConfig off = TontineAutopayConfig();

  /// Read tolerantly (a hand edit, text numbers): anything missing or
  /// malformed is off, 7 days.
  static TontineAutopayConfig parse(dynamic raw) {
    if (raw is! Map) return off;
    final dynamic e = raw['enabled'];
    final dynamic d = raw['maxDaysBefore'];
    final num? days = d is num ? d : num.tryParse('${d ?? ''}'.trim());
    // Below 0, no day can be chosen: the rules refuse every authorization.
    final bool noDay = days != null && days < 0;
    return TontineAutopayConfig(
      enabled: !noDay && (e == true || e == 1 || '${e ?? ''}'.trim().toLowerCase() == 'true' || '${e ?? ''}'.trim() == '1'),
      // Rounded down: the rules compare with the number as it is saved.
      maxDaysBefore: days == null || !days.isFinite ? defaultMaxDays : days.clamp(0, 30).floor(),
    );
  }
}

/// A member's authorization of the automatic payment of their contribution
/// (`tontine_autopay/{tontineId}_{uid}`, F29): written by the member; the
/// admin's daily job pays and alone writes the `last*` fields.
class TontineAutopay {
  final String id;
  final String tontineId;
  final String tontineName;
  final bool enabled;
  final int daysBefore;

  /// The contribution authorized, minor units.
  final int amount;
  final String currency;

  /// The pocket that pays; null: the Finance wallet.
  final String? pocketId;
  final String pocketName;
  final DateTime? consentAt;

  /// `paid` | `failed`, or '' before the first try.
  final String lastResult;
  final String lastReason;
  final String lastCycleId;
  final DateTime? lastAttemptAt;
  final DateTime? lastPaidAt;

  const TontineAutopay({
    required this.id,
    required this.tontineId,
    required this.tontineName,
    required this.enabled,
    required this.daysBefore,
    required this.amount,
    required this.currency,
    this.pocketId,
    this.pocketName = '',
    this.consentAt,
    this.lastResult = '',
    this.lastReason = '',
    this.lastCycleId = '',
    this.lastAttemptAt,
    this.lastPaidAt,
  });

  static TontineAutopay fromMap(Map<String, dynamic> m, DateTime? Function(dynamic) toDate) {
    final Object? s = m['source'];
    final Map source = s is Map ? s : const {};
    return TontineAutopay(
      id: m['id']?.toString() ?? '',
      tontineId: m['tontineId']?.toString() ?? '',
      tontineName: m['tontineName']?.toString() ?? '',
      enabled: m['enabled'] == true,
      daysBefore: max(0, _int(m['daysBefore'])),
      amount: _int(m['amount']),
      currency: m['currency']?.toString() ?? '',
      pocketId: source['type'] == 'pocket' ? (source['pocketId'] ?? '').toString() : null,
      pocketName: (source['pocketName'] ?? '').toString().trim(),
      consentAt: toDate(m['consentAt']),
      lastResult: m['lastResult']?.toString() ?? '',
      lastReason: m['lastReason']?.toString() ?? '',
      lastCycleId: m['lastCycleId']?.toString() ?? '',
      lastAttemptAt: toDate(m['lastAttemptAt']),
      lastPaidAt: toDate(m['lastPaidAt']),
    );
  }

  /// The last try failed and the failure still counts: a consent given since
  /// answered it, and so did the contribution of its cycle ([settled]: the
  /// cycles the member has paid) or the end of that cycle ([collectingId]:
  /// the one that collects now, null when none does).
  bool failing({required String? collectingId, Set<String> settled = const {}}) {
    if (lastResult != 'failed') return false;
    final DateTime? tried = lastAttemptAt, agreed = consentAt;
    if (tried != null && agreed != null && tried.isBefore(agreed)) return false;
    return lastCycleId.isEmpty || (lastCycleId == collectingId && !settled.contains(lastCycleId));
  }

  /// The contribution is no longer what was authorized (spec 5.5): the job
  /// refuses it until the member authorizes the new one.
  bool needsNewConsent(Tontine t, {required String? collectingId, Set<String> settled = const {}}) =>
      amount != t.contributionAmount || currency != t.currency || (lastReason == 'amount_changed' && failing(collectingId: collectingId, settled: settled));
}

/// The checks, dates and writes of the automatic payment of contributions (F29).
abstract final class TontineAutopayRules {
  static const String collection = 'tontine_autopay';

  static String id(String tontineId, String uid) => '${tontineId}_$uid';

  /// The sentence the member accepts (translation key, spec 5.3); the text
  /// shown, in their language, is the one saved.
  static const String consent =
      'I authorize Spideli Finance to take @amount from @account @days day(s) before each due date to pay my contribution to @tontine, until I stop it. If there is not enough money, it will be tried again every day until the due date.';

  static const int consentMax = 2000;

  /// What an automatic contribution's line in the history reads (key).
  static const String historyTitle = 'Automatic contribution: @tontine';
  static const String _historyPrefix = 'Automatic contribution:';

  /// Why a payment could not be made (the job's `lastReason`), as a key.
  static String reason(String? code) => switch (code) {
        'insufficient_funds' => 'There was not enough money in the account. It is tried again every day until the due date.',
        'amount_changed' => 'The contribution of the tontine changed. Authorize the new amount.',
        'currency_changed' => 'The currency of the tontine changed. Authorize the automatic payment again.',
        'account_missing' => 'The account was not found. Choose another account.',
        'account_not_active' || 'account_closed' || 'pocket_closed' || 'pocket_unavailable' => 'The account is not active. Choose another account.',
        'account_not_own' || 'account_not_yours' || 'account_wrong_currency' => 'This account cannot pay this contribution. Choose another account.',
        _ => 'The contribution could not be paid automatically. You can pay it yourself.',
      };

  /// The refusals of [blocker], as keys; null for another reason.
  static String? refusal(String reason) => switch (reason) {
        'autopay_unavailable' => 'Automatic payment is not offered in this region now.',
        'autopay_unverified' => 'Verify your identity to save, pay and withdraw.',
        'autopay_days' => 'This number of days is no longer allowed. Choose another one.',
        'autopay_changed' => 'The contribution of the tontine changed. Check the new amount and authorize it again.',
        _ => null,
      };

  /// What paying by hand says when the contribution exists and is not paid yet.
  static const String pendingContribution = 'Your contribution to this cycle is already being confirmed.';

  /// Why [uid] cannot authorize [amount] [daysBefore] days before each due
  /// date, or null: an active member of a tontine that forms or runs, where
  /// its region offers it, for exactly the contribution. [member]: their own
  /// member document.
  static String? blocker({
    required Tontine t,
    required String uid,
    required Map<String, dynamic>? member,
    required TontineAutopayConfig config,
    required int daysBefore,
    required int amount,
    required String currency,
  }) {
    if (!t.memberIds.contains(uid) || member?['status'] != 'active') return 'permission_denied';
    if (!t.isForming && !t.isActive) return 'invalid_state';
    if (!config.enabled) return 'autopay_unavailable';
    if (daysBefore < 0 || daysBefore > config.maxDaysBefore) return 'autopay_days';
    if (amount <= 0 || amount != t.contributionAmount || currency != t.currency) return 'autopay_changed';
    return null;
  }

  /// Whether the automatic payment of [uid] has lost its reason (spec 5.7):
  /// the tontine ended or is gone, or they are no longer in it. [tontine] null
  /// with [readable] false: the rules no longer let them read it. A
  /// restricted member still pays; a suspended tontine may resume.
  static bool ended({required Tontine? tontine, required bool readable, required Map<String, dynamic>? member, required String uid}) {
    final String status = (member?['status'] ?? '').toString();
    if (const {'removed', 'declined', 'left'}.contains(status)) return true;
    if (!readable) return member == null || (status != 'active' && status != 'restricted');
    if (tontine == null) return true;
    if (const {'completed', 'cancelled', 'closed'}.contains(tontine.status)) return true;
    return !tontine.memberIds.contains(uid) && status != 'restricted';
  }

  /// The due date of the next contribution the job can pay: the collecting
  /// cycle the member has not paid ([settled]: the cycles they have, or which
  /// is being confirmed), whose penalties are not decided yet and which the
  /// job has not given up on, else the next cycle. A tontine still forming: its first date, while it is to come.
  static DateTime? nextDue(Tontine t, List<Map<String, dynamic>> cycles, Set<String> settled, DateTime? Function(dynamic) toDate, DateTime now) {
    if (t.isForming) {
      final DateTime? start = t.startDate;
      return start != null && _day(start).isAfter(_day(now)) ? _day(start) : null;
    }
    if (!t.isActive) return null;
    final list = [...cycles]..sort((a, b) => _int(a['number']).compareTo(_int(b['number'])));
    for (final (i, c) in list.indexed) {
      final bool collecting = c['status'] == 'collecting';
      if (!collecting && c['status'] != 'upcoming') continue;
      if (collecting && (settled.contains(c['id']) || c['penaltyCheckedAt'] != null)) continue;
      final DateTime? due = toDate(c['dueDate']);
      if (due == null) continue;
      // It opened when the cycle before it was paid out.
      if (collecting && givenUp(t, due, i == 0 ? null : toDate(list[i - 1]['paidAt']), now)) continue;
      return due;
    }
    return null;
  }

  /// The job stops trying one day after the time of the penalties (the due
  /// date + 1 day + the days of grace); a cycle that [opened] after its due
  /// date counts from then.
  static bool givenUp(Tontine t, DateTime due, DateTime? opened, DateTime now) {
    final DateTime from = opened != null && opened.isAfter(due) ? opened : due;
    return now.isAfter(DateTime(from.year, from.month, from.day + 2 + t.penaltyGraceDays, from.hour, from.minute));
  }

  /// The day the payment for [due] is made, [daysBefore] days before it. One
  /// already [reached] is tried from the next daily run (06:00): never a day
  /// in the past.
  static ({DateTime day, bool reached}) nextPayment(DateTime due, int daysBefore, DateTime now) {
    final DateTime day = DateTime(due.year, due.month, due.day - daysBefore);
    final DateTime today = _day(now);
    if (day.isAfter(today)) return (day: day, reached: false);
    return (day: now.hour < 6 ? today : DateTime(today.year, today.month, today.day + 1), reached: true);
  }

  /// The tontine's name when the ledger transaction [tx] is a contribution
  /// the job paid (its own mark, its description, or [known] from the
  /// contribution it pays); null for any other.
  static String? automaticName(Map<String, dynamic> tx, {bool known = false}) {
    if (tx['type'] != 'tontine_contribution') return null;
    final String d = (tx['description'] ?? '').toString().trim();
    final bool prefixed = d.toLowerCase().startsWith(_historyPrefix.toLowerCase());
    if (!known && !prefixed && tx['autopay'] != true) return null;
    return prefixed ? d.substring(_historyPrefix.length).trim() : d;
  }

  /// The contribution a ledger transaction pays, or ''.
  static String contributionIdOf(Map<String, dynamic> tx) {
    final Object? s = tx['source'];
    return tx['type'] == 'tontine_contribution' && s is Map ? (s['id'] ?? '').toString() : '';
  }

  /// The account that pays: the wallet, or a pocket.
  static Map<String, dynamic> source({String? pocketId, String pocketName = ''}) => pocketId == null
      ? {'type': 'wallet'}
      : {
          'type': 'pocket',
          'pocketId': pocketId,
          'accountId': FinanceLedger.pocketAccountId(pocketId),
          'pocketName': pocketName.length > 100 ? pocketName.substring(0, 100) : pocketName,
        };

  /// The authorization (spec 3.2), or a change of it ([exists]): a new
  /// consent, never the job's `last*` fields nor `createdAt`.
  static List<FinanceWrite> authorize({
    required bool exists,
    required Tontine t,
    required String uid,
    required String regionId,
    required int daysBefore,
    required int amount,
    required String currency,
    required Map<String, dynamic> source,
    required String consentText,
  }) {
    final String docId = id(t.id, uid);
    final terms = <String, dynamic>{
      'tontineName': t.name,
      'regionId': regionId,
      'enabled': true,
      'daysBefore': daysBefore,
      'amount': amount,
      'currency': currency,
      'source': source,
      'consentText': consentText,
      'consentAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    };
    return [
      if (exists)
        FinanceWrite('$collection/$docId', 'update', terms)
      else
        FinanceWrite('$collection/$docId', 'create', {
          'id': docId,
          'tontineId': t.id,
          'userId': uid,
          ...terms,
          'createdAt': FieldValue.serverTimestamp(),
        }),
    ];
  }

  /// Stopped: the document is kept.
  static FinanceWrite stop(String docId) => FinanceWrite('$collection/$docId', 'update', {
        'enabled': false,
        'updatedAt': FieldValue.serverTimestamp(),
      });
}

/// One cycle's contributions, for the group view (who paid, who has not).
class CycleSummary {
  final int paid;
  final int pending;
  final int overdue;
  final int collected;
  final int expected;
  final Map<String, String> statusByMember;

  const CycleSummary({required this.paid, required this.pending, required this.overdue, required this.collected, required this.expected, required this.statusByMember});

  /// [contributions]: `tontine_contributions` of the cycle; a member with
  /// none is pending (overdue once [dueDate] has passed).
  static CycleSummary of(List<Map<String, dynamic>> contributions, List<String> memberIds, int contributionAmount, DateTime? dueDate, DateTime now) {
    final Map<String, String> byMember = {};
    int collected = 0;
    for (final c in contributions) {
      final String uid = c['userId']?.toString() ?? '';
      final String status = c['status']?.toString() ?? 'pending';
      if (!memberIds.contains(uid)) continue;
      if (status == 'paid') collected += _int(c['amount']);
      // A paid contribution wins over an older failed / pending one.
      if (byMember[uid] != 'paid') byMember[uid] = status;
    }
    final bool late = dueDate != null && now.isAfter(dueDate);
    for (final uid in memberIds) {
      final s = byMember[uid];
      if (s == null || s == 'pending' || s == 'failed') byMember[uid] = late ? 'overdue' : (s ?? 'pending');
    }
    int count(String s) => byMember.values.where((v) => v == s).length;
    return CycleSummary(
      paid: count('paid'),
      pending: count('pending') + count('failed'),
      overdue: count('overdue'),
      collected: collected,
      expected: contributionAmount * memberIds.length,
      statusByMember: byMember,
    );
  }
}

/// Labels (translation keys) of the server's statuses.
abstract final class GroupLabels {
  static String purpose(String? p) => const {
        'real_estate': 'Real estate',
        'education': 'Education',
        'travel': 'Travel',
        'healthcare': 'Healthcare',
        'business': 'Business project',
        'other': 'Other',
      }[p] ??
      _humanize(p);

  static String contribution(String? s) => const {
        'pending': 'Awaiting payment',
        'processing': 'Processing',
        'succeeded': 'Received',
        'paid': 'Paid',
        'failed': 'Failed',
        'overdue': 'Overdue',
        'refunded': 'Refunded',
      }[s] ??
      _humanize(s);

  static String withdrawal(String? s) => const {
        'requested': 'Requested',
        'processing': 'Processing',
        'completed': 'Completed',
        'rejected': 'Rejected',
      }[s] ??
      _humanize(s);

  static String member(String? s) => const {
        'invited': 'Invited',
        'active': 'Member',
        'declined': 'Declined',
        'removed': 'Removed',
        'restricted': 'Restricted',
      }[s] ??
      _humanize(s);

  static String cycle(String? s) => const {
        'upcoming': 'Upcoming',
        'collecting': 'Collecting',
        'payout_pending': 'Payout pending',
        'paid': 'Paid out',
        'closed': 'Closed',
      }[s] ??
      _humanize(s);

  static String payout(String? s) => const {
        'pending_approval': 'Awaiting approval',
        'approved': 'Approved',
        'paid': 'Paid',
        'failed': 'Failed',
      }[s] ??
      _humanize(s);

  /// A late contribution penalty (F23).
  static String penalty(String? s) => const {
        'owed': 'Owed',
        'paid': 'Paid',
        'waived': 'Cancelled',
      }[s] ??
      _humanize(s);

  static String dispute(String? s) => const {
        'open': 'Open',
        'under_review': 'Under review',
        'resolved': 'Resolved',
        'rejected': 'Rejected',
      }[s] ??
      _humanize(s);

  static String method(String? m) => const {
        'wallet': 'Spideli Finance wallet',
        'mobile_money': 'Mobile Money',
        'wave': 'Wave',
      }[m] ??
      _humanize(m);

  static String _humanize(String? id) {
    final s = (id ?? '').replaceAll('_', ' ').trim();
    return s.isEmpty ? '-' : s[0].toUpperCase() + s.substring(1);
  }
}

/// One month of a savings goal: added, withdrawn, and saved at its end.
class SavingsMonth {
  final DateTime month;
  final int added;
  final int withdrawn;
  final int savedAtEnd;

  const SavingsMonth(this.month, this.added, this.withdrawn, this.savedAtEnd);
}

/// The goal's progress over time (the chart of the goal screen).
abstract final class SavingsProgress {
  /// Month by month, from the first movement in [added] / [withdrawn] (at
  /// most the last [months]) to [now]: what was added and withdrawn, and
  /// what was saved at the end of each month. The balance is anchored on
  /// [savedAmount] (the goal's balance now) and walked back, so it stays
  /// right when the oldest movements are not loaded. Empty without any
  /// movement.
  static List<SavingsMonth> monthly(List<DatedAmount> added, List<DatedAmount> withdrawn, int savedAmount, DateTime now, {int months = 12}) {
    if (added.isEmpty && withdrawn.isEmpty) return const [];
    int key(DateTime d) => d.year * 12 + d.month - 1;
    final int last = key(now);
    final int first = [...added, ...withdrawn].map((x) => key(x.at)).reduce(min);
    final int start = max(first, last - months + 1);
    final Map<int, int> inBy = {};
    final Map<int, int> outBy = {};
    for (final x in added) {
      final k = key(x.at);
      if (k <= last) inBy[k] = (inBy[k] ?? 0) + x.amount;
    }
    for (final x in withdrawn) {
      final k = key(x.at);
      if (k <= last) outBy[k] = (outBy[k] ?? 0) + x.amount;
    }
    final out = <SavingsMonth>[];
    int balance = savedAmount;
    for (int k = last; k >= start; k--) {
      out.add(SavingsMonth(DateTime(k ~/ 12, k % 12 + 1), inBy[k] ?? 0, outBy[k] ?? 0, balance < 0 ? 0 : balance));
      balance = balance - (inBy[k] ?? 0) + (outBy[k] ?? 0);
    }
    return out.reversed.toList();
  }
}

/// What the app writes for savings goals (.claude/FINANCE-DIRECT-FIRESTORE.md
/// 3.6). Each plan is the whole batch; each blocker is the `FinanceErrors`
/// key of why the user cannot do it now (null when they can).
abstract final class SavingsWrites {
  static Timestamp _ts(DateTime d) => Timestamp.fromDate(_day(d));

  // ── Checks ────────────────────────────────────────────────────────────

  static String? inviteBlocker(SavingsGoal g, SavingsConfig cfg, String uid, String inviteeUid) {
    if (g.ownerId != uid) return 'permission_denied';
    if (!g.isActive) return 'invalid_state';
    if (!cfg.groupGoals) return 'invalid_state';
    if (inviteeUid == uid) return 'invite_self';
    if (g.memberIds.contains(inviteeUid) || g.invitedIds.contains(inviteeUid)) return 'already_member';
    if (g.memberIds.length + g.invitedIds.length >= cfg.maxMembers) return 'group_full';
    return null;
  }

  static String? respondBlocker(SavingsGoal g, SavingsConfig? cfg, String uid, bool accept) {
    if (!g.invitedIds.contains(uid)) return 'invalid_state';
    if (accept && !g.isActive) return 'invalid_state';
    if (accept && cfg != null && g.memberIds.length >= cfg.maxMembers) return 'group_full';
    return null;
  }

  static String? contributeBlocker(SavingsGoal g, String uid, int amount) {
    if (!g.memberIds.contains(uid)) return 'permission_denied';
    if (!g.isActive) return 'invalid_state';
    if (amount <= 0) return 'amount_out_of_range';
    return null;
  }

  /// A solo goal's owner withdraws directly; a group goal's member asks.
  /// Early (before the target) only when the configuration allows it.
  static String? withdrawBlocker(SavingsGoal g, SavingsConfig? cfg, String uid, int amount) {
    if (!g.memberIds.contains(uid)) return 'permission_denied';
    if (g.isSolo && g.ownerId != uid) return 'permission_denied';
    if (!g.isActive) return 'invalid_state';
    if (amount <= 0) return 'amount_out_of_range';
    if (amount > g.savedAmount) return 'insufficient_funds';
    if (g.remaining > 0 && cfg?.earlyWithdrawal != true) return 'withdrawal_not_allowed';
    return null;
  }

  static String? cancelBlocker(SavingsGoal g, String uid) {
    if (g.ownerId != uid) return 'permission_denied';
    if (!g.isActive) return 'invalid_state';
    return null;
  }

  // ── Plans ─────────────────────────────────────────────────────────────

  /// The goal (`active`, nothing saved; the creator is owner and only
  /// member; [invitedIds] are the accounts found by email) and its empty
  /// ledger account `goal_{goalId}`.
  static List<FinanceWrite> create({
    required String goalId,
    required String uid,
    required String name,
    required String purpose,
    required String description,
    required int targetAmount,
    required String currency,
    DateTime? deadline,
    String? frequency,
    int? scheduleAmount,
    List<String> invitedIds = const [],
    double commissionPercent = 0.0,
    double? commissionBeforeDeadlinePercent,
    double? commissionAfterDeadlinePercent,
  }) {
    final String account = FinanceLedger.goalAccountId(goalId);
    return [
      FinanceWrite('savings_goals/$goalId', 'create', {
        'id': goalId,
        'ownerId': uid,
        'memberIds': [uid],
        'invitedIds': invitedIds.where((i) => i != uid).toSet().toList(),
        'name': name,
        'purpose': purpose,
        'description': description,
        'currency': currency,
        'targetAmount': targetAmount,
        'savedAmount': 0,
        if (deadline != null) 'deadline': _ts(deadline),
        if (frequency != null && (scheduleAmount ?? 0) > 0) 'schedule': {'frequency': frequency, 'amount': scheduleAmount},
        'status': 'active',
        'accountId': account,
        // Fixed for the goal's life: a later change of the setting never
        // alters a goal already running (F8).
        'commissionPercent': TontineCommission.percentOf(commissionPercent),
        // F84: the deadline rates, only on a goal with a deadline (a blank
        // one is left out: the single rate applies on that side). Fixed too.
        if (deadline != null && commissionBeforeDeadlinePercent != null)
          'commissionBeforeDeadlinePercent': TontineCommission.percentOf(commissionBeforeDeadlinePercent),
        if (deadline != null && commissionAfterDeadlinePercent != null)
          'commissionAfterDeadlinePercent': TontineCommission.percentOf(commissionAfterDeadlinePercent),
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      }),
      FinanceWrite('financial_accounts/$account', 'create', {
        ...FinanceLedger.poolFields('savings_goal', goalId, currency, memberIds: [uid]),
        'id': account,
        'balance': 0,
        'normalSide': 'credit',
        'status': 'active',
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      }),
    ];
  }

  /// The owner's changes: name, description, deadline, schedule (cleared with [clearSchedule]).
  /// F84: never the deadline of a goal with deadline rates ([SavingsGoal.hasDeadlineRates]):
  /// the service refuses it, and so do the rules.
  static List<FinanceWrite> update(String goalId, {String? name, String? description, DateTime? deadline, String? frequency, int? scheduleAmount, bool clearSchedule = false}) => [
        FinanceWrite('savings_goals/$goalId', 'update', {
          'name': ?name,
          'description': ?description,
          if (deadline != null) 'deadline': _ts(deadline),
          if (clearSchedule) 'schedule': FieldValue.delete(),
          if (!clearSchedule && frequency != null && (scheduleAmount ?? 0) > 0) 'schedule': {'frequency': frequency, 'amount': scheduleAmount},
          'updatedAt': FieldValue.serverTimestamp(),
        }),
      ];

  static List<FinanceWrite> invite(String goalId, String inviteeUid) => [
        FinanceWrite('savings_goals/$goalId', 'update', {
          'invitedIds': FieldValue.arrayUnion([inviteeUid]),
          'updatedAt': FieldValue.serverTimestamp(),
        }),
      ];

  /// The invitee leaves `invitedIds`, and joins `memberIds` on [accept].
  static List<FinanceWrite> respond(String goalId, String uid, bool accept) => [
        FinanceWrite('savings_goals/$goalId', 'update', {
          'invitedIds': FieldValue.arrayRemove([uid]),
          if (accept) 'memberIds': FieldValue.arrayUnion([uid]),
          'updatedAt': FieldValue.serverTimestamp(),
        }),
      ];

  /// A member's contribution: `savings_contributions/{contributionId}`
  /// (`succeeded`, create-only: a retry finds it), the posting
  /// `wallet or platform (gateway) -> goal_{id}` (`savings_contribution`),
  /// and `savedAmount` += amount (with `lastTxId`, the posting that moved it).
  static FinancePosting contribute({
    required SavingsGoal goal,
    required String contributionId,
    required String uid,
    required int amount,
    required String walletId,
    required FinanceFunding funding,
    Map<String, dynamic>? fundingSource,
    String? txId,
    String? reference,
  }) {
    final p = FinanceLedger.plan(
      type: 'savings_contribution',
      currency: goal.currency,
      // The wallet, or the pocket [walletId] names (F17); a gateway pays into the goal directly.
      from: funding.isWalletMoney ? walletId : FinanceLedger.platformId(goal.currency),
      to: goal.accountId,
      amount: amount,
      userIds: [uid],
      sourceKind: 'savings_contributions',
      sourceId: contributionId,
      createdBy: uid,
      funding: funding,
      description: goal.name,
      txId: txId,
      reference: reference,
    );
    return FinancePosting(p.txId, p.reference, [
      FinanceWrite('savings_contributions/$contributionId', 'create', {
        'id': contributionId,
        'goalId': goal.id,
        'userId': uid,
        'amount': amount,
        'currency': goal.currency,
        'status': 'succeeded',
        'reference': p.reference,
        'txId': p.txId,
        'funding': funding.kind,
        if (funding.isGateway) 'gateway': funding.toMap(),
        'fundingSource': ?fundingSource,
        'createdAt': FieldValue.serverTimestamp(),
      }),
      ...p.writes,
      FinanceWrite('savings_goals/${goal.id}', 'update', {
        'savedAmount': FieldValue.increment(amount),
        'lastTxId': p.txId,
        'updatedAt': FieldValue.serverTimestamp(),
      }),
    ]);
  }

  /// A withdrawal of [amount]. Solo goal: `completed` at once, with the
  /// posting `goal_{id} -> the owner's wallet` (`savings_withdrawal`; the
  /// wallet is created when [walletExists] is false) and `savedAmount` -=
  /// amount. Group goal: `requested`, no money moves: the admin decides by
  /// the group's rules and posts it (`completed`) or refuses (`rejected`).
  static FinancePosting withdraw({
    required SavingsGoal goal,
    required String withdrawalId,
    required String uid,
    required int amount,
    required String walletId,
    required bool walletExists,
    String reason = '',
    String? txId,
    String? reference,
    DateTime? now,
  }) {
    final record = <String, dynamic>{
      'id': withdrawalId,
      'goalId': goal.id,
      'userId': uid,
      'amount': amount,
      'currency': goal.currency,
      'destination': {'method': 'wallet', 'accountId': walletId},
      if (reason.trim().isNotEmpty) 'reason': reason.trim(),
      'createdAt': FieldValue.serverTimestamp(),
    };
    if (!goal.isSolo) {
      return FinancePosting('', '', [
        FinanceWrite('savings_withdrawals/$withdrawalId', 'create', {...record, 'status': 'requested'}),
      ]);
    }
    // Spideli's commission at the goal's own rate (F8; F84: the rate of the
    // day on a goal with deadline rates) comes off what leaves the goal, as a
    // third line to platform_{CUR}; the goal and the member's share fall by
    // the whole amount.
    final SavingsRate rate = goal.rateAt(now ?? DateTime.now());
    final split = TontineCommission.split(amount, rate.percent);
    final p = FinanceLedger.plan(
      type: 'savings_withdrawal',
      currency: goal.currency,
      from: goal.accountId,
      to: walletId,
      amount: split.paid,
      fee: split.commission,
      newAccounts: walletExists ? const {} : {walletId: FinanceLedger.walletFields(uid, goal.currency)},
      userIds: [uid],
      sourceKind: 'savings_withdrawals',
      sourceId: withdrawalId,
      createdBy: uid,
      description: goal.name,
      txId: txId,
      reference: reference,
    );
    return FinancePosting(p.txId, p.reference, [
      FinanceWrite('savings_withdrawals/$withdrawalId', 'create', {
        ...record,
        'status': 'completed',
        'paidAmount': split.paid,
        'commission': split.commission,
        // F84: the rate used, as the admin's payments record it; only on a
        // goal with deadline rates (the records of every other goal stay as
        // before F84).
        if (goal.hasDeadlineRates) ...{'commissionPercent': rate.percent, 'commissionRule': rate.rule},
        'reference': p.reference,
        'txId': p.txId,
        'completedAt': FieldValue.serverTimestamp(),
      }),
      ...p.writes,
      FinanceWrite('savings_goals/${goal.id}', 'update', {
        'savedAmount': FieldValue.increment(-amount),
        'lastTxId': p.txId,
        'updatedAt': FieldValue.serverTimestamp(),
      }),
    ]);
  }

  /// The owner cancels. Solo goal: the whole balance ([goal.savedAmount])
  /// goes back to the owner's wallet (`savings_withdrawal`, source the goal)
  /// and the goal is `cancelled`. Group goal: `cancellation_requested`; the
  /// admin returns the funds and closes it.
  static FinancePosting cancel({required SavingsGoal goal, required String uid, required String walletId, required bool walletExists, String? txId, String? reference, DateTime? now}) {
    if (!goal.isSolo) {
      return FinancePosting('', '', [
        FinanceWrite('savings_goals/${goal.id}', 'update', {
          'status': 'cancellation_requested',
          'cancellationRequestedBy': uid,
          'cancellationRequestedAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        }),
      ]);
    }
    final int balance = goal.savedAmount;
    if (balance <= 0) {
      return FinancePosting('', '', [
        FinanceWrite('savings_goals/${goal.id}', 'update', {
          'status': 'cancelled',
          'cancelledAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        }),
      ]);
    }
    // F84: the rate of the day on a goal with deadline rates.
    final split = TontineCommission.split(balance, goal.rateAt(now ?? DateTime.now()).percent);
    final p = FinanceLedger.plan(
      type: 'savings_withdrawal',
      currency: goal.currency,
      from: goal.accountId,
      to: walletId,
      amount: split.paid,
      fee: split.commission,
      newAccounts: walletExists ? const {} : {walletId: FinanceLedger.walletFields(uid, goal.currency)},
      userIds: [uid],
      sourceKind: 'savings_goals',
      sourceId: goal.id,
      createdBy: uid,
      description: goal.name,
      txId: txId,
      reference: reference,
    );
    return FinancePosting(p.txId, p.reference, [
      ...p.writes,
      FinanceWrite('savings_goals/${goal.id}', 'update', {
        'status': 'cancelled',
        'savedAmount': FieldValue.increment(-balance),
        'lastTxId': p.txId,
        'cancelledAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      }),
    ]);
  }
}

/// What the app writes for tontines (.claude/FINANCE-DIRECT-FIRESTORE.md
/// 3.7). Ids are deterministic where a document must exist once: member
/// `{tontineId}_{uid}`, cycle `{tontineId}_{n}`, contribution
/// `{cycleId}_{uid}`, payout `{cycleId}`.
abstract final class TontineWrites {
  static String memberId(String tontineId, String uid) => '${tontineId}_$uid';
  static String cycleId(String tontineId, int number) => '${tontineId}_$number';
  static String contributionId(String cycleId, String uid) => '${cycleId}_$uid';
  static String payoutId(String cycleId) => cycleId;

  /// F31: with a pot, one payout per beneficiary of the cycle.
  static String potPayoutId(String cycleId, String uid) => '${cycleId}_$uid';

  /// F31: a restart's id, `{previousTontineId}_r{round}` (the security rules
  /// require it): one restart per finished tontine and round.
  static String restartId(String previousTontineId, int round) => '${previousTontineId}_r$round';

  /// The beneficiaries of a cycle (F31: `beneficiaryUserIds`; an older cycle: its one beneficiary).
  static List<String> beneficiariesOf(Map<String, dynamic> cycle) {
    final ids = _strings(cycle['beneficiaryUserIds']);
    final String one = (cycle['beneficiaryUserId'] ?? '').toString();
    return ids.isNotEmpty ? ids : [if (one.isNotEmpty) one];
  }

  static Timestamp _ts(DateTime d) => Timestamp.fromDate(_day(d));

  // ── Checks ────────────────────────────────────────────────────────────

  /// A contribution [c] whose payment has started and is not confirmed yet:
  /// `processing`, or `pending` with a payment attached (a pending record
  /// without one is only a contribution still to pay).
  static bool contributionStarted(Map<String, dynamic> c) {
    final String status = c['status']?.toString() ?? '';
    if (status == 'processing') return true;
    return status == 'pending' && ((c['paymentId'] ?? '').toString().isNotEmpty || (c['reference'] ?? '').toString().isNotEmpty);
  }

  /// Joining or creating: refused while the user is restricted for tontines.
  static String? restrictionBlocker(Map<String, dynamic>? user) => FinanceRestriction.blocks(user, FinanceRestriction.tontines) ? 'finance_restricted' : null;

  /// [members]: the tontine's member documents.
  static String? inviteBlocker(Tontine t, String uid, String inviteeUid, List<Map<String, dynamic>> members) {
    if (!t.isAdmin(uid)) return 'permission_denied';
    if (!t.isForming) return 'invalid_state';
    if (inviteeUid == uid) return 'invite_self';
    final existing = members.where((m) => m['userId'] == inviteeUid).firstOrNull;
    final String status = existing?['status']?.toString() ?? '';
    if (status == 'active' || status == 'invited') return 'already_member';
    if (status == 'restricted' || status == 'removed') return 'permission_denied';
    if (TontineActions.seatsTaken(t, members) >= t.membersLimit) return 'group_full';
    return null;
  }

  /// Paying [cycle] (the cycle document): an active member of an active
  /// tontine, while the cycle collects.
  static String? contributeBlocker(Tontine t, Map<String, dynamic> cycle, String uid) {
    if (!t.memberIds.contains(uid)) return 'permission_denied';
    if (!t.isActive || cycle['status'] != 'collecting' || cycle['tontineId'] != t.id) return 'invalid_state';
    return null;
  }

  /// Who may approve [payout]: an admin, while it awaits approval, never
  /// the beneficiary for their own payout (another admin approves it; when
  /// they are the only admin, Spideli does: `payout_self_approval`).
  static String? approveBlocker(Tontine t, Map<String, dynamic> payout, String uid) {
    if (!t.isAdmin(uid)) return 'permission_denied';
    if (payout['status'] != 'pending_approval' || payout['tontineId'] != t.id) return 'invalid_state';
    if (payout['beneficiaryUserId'] == uid) return 'payout_self_approval';
    return null;
  }

  /// Whether the beneficiary of [payout] is the tontine's only admin (the
  /// payout then waits for Spideli's approval).
  static bool waitsForSpideli(Tontine t, Map<String, dynamic> payout) => t.adminIds.length <= 1 && t.adminIds.contains(payout['beneficiaryUserId']);

  /// Why [uid] cannot make [memberUid] an administrator ([admin]) or remove
  /// that role (F23), or null: the tontine's creator only, never for
  /// themselves (they always stay one), and only an active member ([members]:
  /// the tontine's member documents) can be made one.
  static String? adminBlocker(Tontine t, String uid, String memberUid, bool admin, List<Map<String, dynamic>> members) {
    if (!t.isCreator(uid)) return 'tontine_creator_only';
    if (memberUid.isEmpty) return 'invalid_state';
    if (t.isCreator(memberUid)) return 'tontine_creator_admin';
    final bool active = t.memberIds.contains(memberUid) && members.any((m) => m['userId'] == memberUid && m['status'] == 'active');
    if (!active) return 'tontine_member_inactive';
    return null;
  }

  /// Why [uid] cannot remove the member [memberUid], or null: any
  /// administrator can, except that removing an administrator changes the
  /// administrators (the creator only), and nobody removes the creator (F23).
  static String? removeBlocker(Tontine t, String uid, String memberUid) {
    if (!t.isAdmin(uid)) return 'permission_denied';
    if (memberUid == uid) return 'cannot_remove_self';
    if (t.isCreator(memberUid)) return 'tontine_creator_admin';
    if (t.isAdmin(memberUid) && !t.isCreator(uid)) return 'tontine_creator_only';
    // F31: the amounts were agreed for the members of the plan; nobody leaves a started tontine with a pot.
    if (t.hasPot && !t.isForming) return 'invalid_state';
    return null;
  }

  /// F31: why [payout] of [cycle] cannot be paid from a pot holding
  /// [potBalance] now, or null. As [approveBlocker] first.
  static String? potApproveBlocker(Tontine t, Map<String, dynamic> cycle, Map<String, dynamic> payout, String uid, int potBalance) {
    final String? who = approveBlocker(t, payout, uid);
    if (who != null) return who;
    if (!beneficiariesOf(cycle).contains(payout['beneficiaryUserId']) || payout['cycleId'] != cycle['id']) return 'invalid_state';
    if (cycle['status'] != 'payout_pending' || _int(cycle['collectedAmount']) < _int(cycle['expectedAmount'])) return 'invalid_state';
    if (_int(cycle['number']) != t.currentCycle || !t.isActive) return 'invalid_state';
    if (potBalance < t.potAmount) return 'insufficient_funds';
    return null;
  }

  /// F31: the cycle closes with the payout [payoutId] when every other payout of it ([payouts], as stored) is paid.
  static bool lastOfCycle(Map<String, dynamic> cycle, String payoutId, Map<String, Map<String, dynamic>?> payouts) => [
        for (final uid in beneficiariesOf(cycle))
          if (potPayoutId('${cycle['id']}', uid) != payoutId) payouts[potPayoutId('${cycle['id']}', uid)]?['status'],
      ].every((s) => s == 'paid');

  /// Why [uid] cannot pay [penalty] (`tontine_penalties/{id}` as stored now),
  /// or null: their own, still owed. Payable whatever became of the cycle or
  /// the tontine.
  static String? penaltyBlocker(Map<String, dynamic>? penalty, String uid) {
    if (penalty == null) return 'invalid_state';
    if (uid.isEmpty || penalty['userId'] != uid) return 'permission_denied';
    switch (penalty['status']) {
      case 'paid':
        return 'penalty_paid';
      case 'waived':
        return 'penalty_cancelled';
      case 'owed':
        break;
      default:
        return 'invalid_state';
    }
    final String beneficiary = (penalty['beneficiaryUserId'] ?? '').toString();
    final bool complete = _int(penalty['amount']) > 0 && (penalty['currency'] ?? '').toString().isNotEmpty && beneficiary.isNotEmpty && beneficiary != uid;
    return complete ? null : 'invalid_state';
  }

  /// Why [wallet] (the member's Finance wallet as stored now, null when they
  /// have none) cannot pay [amount], or null.
  static String? penaltyWalletBlocker(Map<String, dynamic>? wallet, {required String uid, required String currency, required int amount}) {
    if (wallet == null) return 'finance_wallet_insufficient';
    if (wallet['userId'] != uid || wallet['currency'] != currency || (wallet['kind'] ?? 'wallet') != 'wallet') return 'invalid_state';
    if (wallet['status'] != 'active') return 'finance_wallet_inactive';
    final Object? balance = wallet['balance'];
    return balance is num && balance >= amount ? null : 'finance_wallet_insufficient';
  }

  // ── Plans ─────────────────────────────────────────────────────────────

  /// The tontine (`forming`; the creator is its admin; in a professional tontine,
  /// the HR admin is in adminIds but not in memberIds; otherwise admin and first member),
  /// the creator's member document and the empty pot account `tontine_{tontineId}`.
  static List<FinanceWrite> create({
    required String tontineId,
    required String uid,
    required String displayName,
    required String email,
    required String name,
    required String description,
    required String rules,
    required int contributionAmount,
    required String currency,
    required String frequency,
    required int membersLimit,
    required String payoutOrderMethod,
    required DateTime startDate,
    String type = 'group',
    String? sponsorId,
    double commissionPercent = 0.0,
    int penaltyAmount = 0,
    int penaltyGraceDays = 0,
    int potAmount = 0,
    int durationCycles = 0,
    String? previousTontineId,
    int round = 0,
  }) {
    // Client point 69: with fewer places than cycles, the places share the pot, and the cycles are a multiple of them.
    assert(
        (potAmount > 0) == (durationCycles > 0) &&
            (potAmount == 0 ||
                (potAmount == contributionAmount * TontinePlan.divisor(membersLimit, durationCycles) &&
                    (!TontinePlan.repeats(membersLimit, durationCycles) || durationCycles % membersLimit == 0))),
        'pot = contribution x min(places, duration)');
    final String pot = FinanceLedger.tontineAccountId(tontineId);
    final bool isProfessional = type == 'professional';
    return [
      FinanceWrite('tontines/$tontineId', 'create', {
        'id': tontineId,
        'name': name,
        'description': description,
        'rules': rules,
        'currency': currency,
        'contributionAmount': contributionAmount,
        'frequency': frequency,
        'membersLimit': membersLimit,
        'payoutOrderMethod': payoutOrderMethod,
        'startDate': _ts(startDate),
        'status': 'forming',
        'type': type,
        if (sponsorId != null && sponsorId.isNotEmpty) 'sponsorId': sponsorId,
        'adminIds': [uid],
        'memberIds': isProfessional ? <String>[] : [uid],
        'currentCycle': 0,
        'potAccountId': pot,
        // Fixed for the tontine's life: a later change of the setting never
        // alters a tontine already running (F21).
        'commissionPercent': TontineCommission.percentOf(commissionPercent),
        // The late contribution penalty (F23; 0 = none) and the region's days
        // of grace: fixed too, the members agreed to them.
        'penaltyAmount': penaltyAmount,
        'penaltyGraceDays': penaltyGraceDays,
        // F31: the pot and the duration (both or neither), and a restart's link; never written again.
        if (potAmount > 0 && durationCycles > 0) ...{
          'potAmount': potAmount,
          'durationCycles': durationCycles,
        },
        if (previousTontineId != null && previousTontineId.isNotEmpty) ...{
          'previousTontineId': previousTontineId,
          'round': round,
        },
        'createdBy': uid,
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      }),
      FinanceWrite('tontine_members/${memberId(tontineId, uid)}', 'create', {
        'id': memberId(tontineId, uid),
        'tontineId': tontineId,
        'tontineName': name,
        'userId': uid,
        'displayName': displayName,
        'email': email,
        'role': 'admin',
        'status': 'active',
        if (!isProfessional) 'payoutPosition': 1,
        if (sponsorId != null && sponsorId.isNotEmpty) 'sponsoredBy': sponsorId,
        'joinedAt': FieldValue.serverTimestamp(),
        'createdAt': FieldValue.serverTimestamp(),
      }),
      FinanceWrite('financial_accounts/$pot', 'create', {
        ...FinanceLedger.poolFields('tontine_pot', tontineId, currency),
        'id': pot,
        'balance': 0,
        'normalSide': 'credit',
        'status': 'active',
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      }),
    ];
  }

  /// The invitee's member document, `invited`, carrying the terms so the
  /// invitee can read them before joining (they cannot read the tontine).
  /// [again]: the document exists (a declined invitation): it is updated.
  static List<FinanceWrite> invite({
    required Tontine t,
    required String inviterUid,
    required String inviterName,
    required String inviteeUid,
    required String inviteeName,
    required String inviteeEmail,
    bool again = false,
    String? sponsorId,
  }) {
    final String? effectiveSponsor = sponsorId ?? t.sponsorId;
    return [
      FinanceWrite('tontine_members/${memberId(t.id, inviteeUid)}', again ? 'update' : 'create', {
        'id': memberId(t.id, inviteeUid),
        'tontineId': t.id,
        'tontineName': t.name,
        'userId': inviteeUid,
        'displayName': inviteeName,
        'email': inviteeEmail,
        'role': 'member',
        'status': 'invited',
        'invitedBy': inviterUid,
        'invitedByName': inviterName,
        if (effectiveSponsor != null && effectiveSponsor.isNotEmpty) 'sponsoredBy': effectiveSponsor,
        // Invited again: every term of the older copy is replaced (F32).
        ...inviteTerms(t, refresh: again),
        if (again) 'reinvitedAt': FieldValue.delete(),
        'invitedAt': FieldValue.serverTimestamp(),
        if (!again) 'createdAt': FieldValue.serverTimestamp(),
      }),
    ];
  }

  /// The terms an invitation copies from [t] (the invitee cannot read the
  /// tontine). [refresh] (F32, an invitation renewed after a change of the
  /// terms): the penalty is always written, so an older copy cannot stay.
  static Map<String, dynamic> inviteTerms(Tontine t, {bool refresh = false}) => {
        // F36: the tontine's region, whose switch decides whether the invitee
        // may join (the security rules read the tontine's): the invitee's
        // app asks the same switch. A tontine without a region has none.
        if (t.regionId.isNotEmpty) 'regionId': t.regionId,
        'tontineName': t.name,
        'contributionAmount': t.contributionAmount,
        'currency': t.currency,
        'frequency': t.frequency,
        'membersLimit': t.membersLimit,
        if (t.startDate != null) 'startDate': _ts(t.startDate!),
        'rules': t.rules,
        'payoutOrderMethod': t.payoutOrderMethod,
        // What Spideli takes of each payout.
        'commissionPercent': t.commissionPercent,
        // ...and the penalty terms they agree to (F23), as the tontine has them.
        if (refresh || t.penaltyAmount > 0 || t.penaltyGraceDays > 0) ...{
          'penaltyAmount': t.penaltyAmount,
          'penaltyGraceDays': t.penaltyGraceDays,
        },
        // F31: the pot and the duration, shown before accepting; a restart
        // names the finished tontine so the invitee sees what changed.
        if (t.hasPot) ...{
          'potAmount': t.potAmount,
          'durationCycles': t.durationCycles,
        },
        if (t.previousTontineId != null) ...{
          'previousTontineId': t.previousTontineId,
          'round': t.round,
        },
        // F32: the version of the terms accepted (missing = 1).
        if (t.termsVersion > 1) 'termsVersion': t.termsVersion,
      };

  /// The invitee's answer: own member document `active` (and `memberIds`
  /// += self) or `declined`.
  static List<FinanceWrite> respond(String tontineId, String uid, bool accept) => [
        FinanceWrite('tontine_members/${memberId(tontineId, uid)}', 'update', {
          'status': accept ? 'active' : 'declined',
          'respondedAt': FieldValue.serverTimestamp(),
          if (accept) 'joinedAt': FieldValue.serverTimestamp(),
        }),
        if (accept)
          FinanceWrite('tontines/$tontineId', 'update', {
            'memberIds': FieldValue.arrayUnion([uid]),
            'updatedAt': FieldValue.serverTimestamp(),
          }),
      ];

  // ── F32: modify or delete before the first cycle ──────────────────────

  /// The refusal once the tontine has started (key).
  static const String startedText = 'This tontine has started: it can no longer be changed';

  /// The settings the creator may change, in the order they are shown.
  /// Every one but the name and the description is a term: the members
  /// accept again when one changes.
  static const List<String> editable = [
    'name',
    'description',
    'potAmount',
    'durationCycles',
    'contributionAmount',
    'frequency',
    'startDate',
    'payoutOrderMethod',
    'penaltyAmount',
    'rules',
    'membersLimit',
  ];

  static bool isTerm(String field) => field != 'name' && field != 'description';

  /// Why [uid] cannot modify or delete [t] now, or null: its creator only,
  /// while forming and never started.
  static String? editBlocker(Tontine t, String uid) {
    if (!t.isCreator(uid)) return 'tontine_creator_only';
    if (!t.isForming || t.startedAt != null) return 'invalid_state';
    return null;
  }

  /// Why a change of [t] to [next] cannot be saved under the region's
  /// settings [cfg] (the creation checks, on the changed values only, as
  /// the security rules do), as a reason code (`pot_*`: [TontinePlan.message]),
  /// or null. A setting kept as it was stays allowed.
  static String? changeProblem(TontineConfig? cfg, Tontine t, Map<String, dynamic> next) {
    if (cfg == null) return 'invalid_state';
    final changed = {for (final c in changesOf(t.storedSettings, next)) c['field'] as String};
    T value<T>(String f, T stored) => next.containsKey(f) ? next[f] as T : stored;
    final int limit = value('membersLimit', t.membersLimit);
    if (changed.contains('frequency') && !cfg.frequencies.contains(next['frequency'])) return 'invalid_state';
    if (changed.contains('payoutOrderMethod') && !cfg.payoutOrderMethods.contains(next['payoutOrderMethod'])) return 'invalid_state';
    if (changed.contains('membersLimit') && (limit < cfg.minMembers || limit > cfg.maxMembers)) return 'invalid_state';
    if (changed.contains('contributionAmount') && value('contributionAmount', t.contributionAmount) < cfg.minFor(t.currency)) return 'below_minimum';
    if (t.hasPot) {
      final int pot = value('potAmount', t.potAmount), duration = value('durationCycles', t.durationCycles);
      if (changed.contains('potAmount') || changed.contains('durationCycles')) {
        if (!cfg.potEnabled) return 'invalid_state';
        final String? p = TontinePlan.problem(pot: pot, duration: duration, membersLimit: limit, cfg: cfg, currency: t.currency);
        if (p != null) return p;
        if (TontinePlan.contribution(pot, duration, members: limit) != value('contributionAmount', t.contributionAmount)) return 'pot_not_whole';
      } else if (changed.contains('membersLimit')) {
        // Client point 69: fewer places than cycles share the pot (pot / places), in whole rounds;
        // across the duration the contribution changes with the places (a change of the terms).
        final bool repeated = TontinePlan.repeats(limit, duration);
        if (repeated && duration % limit != 0) return 'pot_cycles_not_multiple';
        final int? each = TontinePlan.contribution(pot, duration, members: limit);
        if (each == null) return repeated ? 'pot_not_divisible_by_members' : 'pot_not_whole';
        if (each != value('contributionAmount', t.contributionAmount)) return 'pot_not_whole';
        if (TontinePlan.tooMany(limit, duration)) return 'pot_too_many_per_cycle';
      }
    }
    if (changed.contains('penaltyAmount')) return cfg.penalty.problem(value('penaltyAmount', t.penaltyAmount), t.currency);
    return null;
  }

  /// The seats taken now: the members and the open invitations.
  static int seatsNow(Tontine t, List<Map<String, dynamic>> members) => TontineActions.seatsTaken(t, members);

  /// A stored value as compared and recorded: whole numbers for amounts,
  /// the day for the start date, text otherwise; null when absent.
  static Object? _value(String field, dynamic v) {
    if (v == null) return null;
    return switch (field) {
      'potAmount' || 'durationCycles' || 'contributionAmount' || 'penaltyAmount' || 'membersLimit' => _int(v),
      'startDate' => v is Timestamp ? _ts(v.toDate()) : (v is DateTime ? _ts(v) : null),
      _ => v.toString().trim(),
    };
  }

  /// Whether two values of [field] differ (an absent amount counts as 0, an absent text as '').
  static bool _differs(String field, Object? a, Object? b) {
    if (field == 'startDate') return a != b;
    final Object zero = a is String || b is String ? '' : 0;
    return (a ?? zero) != (b ?? zero);
  }

  /// The changes of [next] (field -> new value; [editable] fields only,
  /// `startDate` a DateTime) against [before] (`tontines/{id}` as stored):
  /// `[{field, from, to}]`, from/to null when absent.
  static List<Map<String, dynamic>> changesOf(Map<String, dynamic> before, Map<String, dynamic> next) => [
        for (final f in editable)
          if (next.containsKey(f) && _differs(f, _value(f, before[f]), _value(f, next[f]))) {'field': f, 'from': _value(f, before[f]), 'to': _value(f, next[f])},
      ];

  /// The creator's change of [before] (`tontines/{id}` as stored, with `id`):
  /// the tontine (only the changed settings; a change of the terms also
  /// bumps `termsVersion` and leaves only the creator in `memberIds`), one
  /// `tontine_changes/{changeId}`, and, when the terms changed, every member
  /// document but the creator's that is `active` or `invited` ([members])
  /// invited again with the new terms. Nothing when nothing changed.
  static ({List<FinanceWrite> writes, List<Map<String, dynamic>> changes, bool terms, List<String> reinvited}) modify({
    required Map<String, dynamic> before,
    required Map<String, dynamic> next,
    required List<Map<String, dynamic>> members,
    required String uid,
    required String changeId,
    DateTime? Function(dynamic)? toDate,
  }) {
    final changes = changesOf(before, next);
    if (changes.isEmpty) return (writes: const [], changes: const [], terms: false, reinvited: const []);
    final String id = before['id'].toString();
    final bool terms = changes.any((c) => isTerm(c['field'] as String));
    final int version = (_int(before['termsVersion']) < 1 ? 1 : _int(before['termsVersion'])) + (terms ? 1 : 0);
    final List<String> memberIds = _strings(before['memberIds']);
    final update = <String, dynamic>{
      for (final c in changes) c['field'] as String: c['to'],
      'updatedAt': FieldValue.serverTimestamp(),
      if (terms) ...{
        'termsVersion': version,
        // The others are members again once they accept the new terms; the
        // administrators they made stop being ones (only the creator stays).
        'memberIds': [if (memberIds.contains(uid)) uid],
        'adminIds': [uid],
      },
    };
    final after = Tontine.fromMap({...before, ...update, 'termsVersion': version}, toDate ?? (v) => v is Timestamp ? v.toDate() : null);
    final reinvited = <String>[
      if (terms)
        for (final m in members)
          if (m['userId'] != uid && (m['status'] == 'active' || m['status'] == 'invited') && (m['userId'] ?? '').toString().isNotEmpty) m['userId'].toString(),
    ];
    return (
      writes: [
        FinanceWrite('tontines/$id', 'update', update),
        FinanceWrite('tontine_changes/$changeId', 'create', {
          'id': changeId,
          'tontineId': id,
          'changedBy': uid,
          'createdAt': FieldValue.serverTimestamp(),
          'termsChanged': terms,
          'changes': changes,
        }),
        for (final m in reinvited)
          FinanceWrite('tontine_members/${memberId(id, m)}', 'update', {
            'status': 'invited',
            'role': 'member',
            'reinvitedAt': FieldValue.serverTimestamp(),
            // The days of grace never change and are never written on a change.
            ...{...inviteTerms(after, refresh: true)}..remove('penaltyGraceDays'),
            // The start date exactly as stored (never this phone's midnight).
            if ((update['startDate'] ?? before['startDate']) != null) 'startDate': update['startDate'] ?? before['startDate'],
            'termsVersion': version,
          }),
      ],
      changes: changes,
      terms: terms,
      reinvited: reinvited,
    );
  }

  /// The creator deletes [t] before its first cycle: kept, `cancelled`, and
  /// its open invitations `removed` ([members]: its member documents).
  /// Nothing is deleted.
  static List<FinanceWrite> cancel({required Tontine t, required String uid, required List<Map<String, dynamic>> members, String reason = ''}) {
    // Cut by characters, never inside one.
    final String why = String.fromCharCodes(reason.trim().runes.take(500)).trim();
    return [
      FinanceWrite('tontines/${t.id}', 'update', {
        'status': 'cancelled',
        'cancelledAt': FieldValue.serverTimestamp(),
        'cancelledBy': uid,
        if (why.isNotEmpty) 'cancelReason': why,
        'updatedAt': FieldValue.serverTimestamp(),
      }),
      for (final m in members)
        if (m['status'] == 'invited' && (m['userId'] ?? '').toString().isNotEmpty)
          FinanceWrite('tontine_members/${memberId(t.id, m['userId'].toString())}', 'update', {
            'status': 'removed',
            'updatedAt': FieldValue.serverTimestamp(),
          }),
    ];
  }

  /// The payout order (fixed): each active member's `payoutPosition`.
  static List<FinanceWrite> payoutOrder(String tontineId, List<String> order) => [
        for (final (i, uid) in order.indexed)
          FinanceWrite('tontine_members/${memberId(tontineId, uid)}', 'update', {
            'payoutPosition': i + 1,
          }),
      ];

  /// A random payout order (drawn on the device when a `random` tontine starts).
  static List<String> draw(List<String> memberIds, [Random? random]) => [...memberIds]..shuffle(random ?? Random.secure());

  /// The first due date: the agreed start date, or today when it has passed.
  static DateTime firstDue(Tontine t, DateTime now) {
    final DateTime today = _day(now);
    final DateTime? start = t.startDate == null ? null : _day(t.startDate!);
    return start == null || start.isBefore(today) ? today : start;
  }

  /// Start: `active`, cycle 1, and one cycle per member in [order] (the
  /// beneficiaries, first to last): `{tontineId}_{n}` with its due date,
  /// beneficiary, expected pot (`contributionAmount` × members) and nothing
  /// collected; the first `collecting`, the others `upcoming`. [drawn]: the
  /// order was drawn on the device and is saved on the member documents.
  ///
  /// F31, with a pot: one cycle per [Tontine.durationCycles] instead, each
  /// with its `beneficiaryUserIds` ([TontinePlan] over [order], the active
  /// members) and the first of them as `beneficiaryUserId`. Client point 69:
  /// with fewer places than cycles, every place taken, [order] again every
  /// round (cycle k pays order[(k - 1) mod members]).
  static List<FinanceWrite> start({required Tontine t, required List<String> order, required DateTime now, bool drawn = false}) {
    final DateTime first = firstDue(t, now);
    final bool moved = t.startDate == null || !_day(t.startDate!).isAtSameMomentAs(first);
    final List<List<String>> plan = t.hasPot ? TontinePlan.beneficiaries(order, t.durationCycles) : [for (final uid in order) [uid]];
    assert(!t.hasPot || order.length >= t.durationCycles || (order.length == t.membersLimit && t.durationCycles % order.length == 0), 'every cycle pays somebody');
    final dates = <DateTime>[first];
    while (dates.length < plan.length) {
      dates.add(Frequency.next(dates.last, t.frequency));
    }
    final int expected = t.contributionAmount * order.length;
    return [
      if (drawn) ...payoutOrder(t.id, order),
      FinanceWrite('tontines/${t.id}', 'update', {
        'status': 'active',
        'currentCycle': 1,
        'nextDueAt': _ts(first),
        if (moved) 'startDate': _ts(first),
        'startedAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      }),
      for (final (i, ids) in plan.indexed)
        FinanceWrite('tontine_cycles/${cycleId(t.id, i + 1)}', 'create', {
          'id': cycleId(t.id, i + 1),
          'tontineId': t.id,
          'number': i + 1,
          'dueDate': _ts(dates[i]),
          'beneficiaryUserId': ids.first,
          if (t.hasPot) 'beneficiaryUserIds': ids,
          'expectedAmount': expected,
          'collectedAmount': 0,
          'currency': t.currency,
          'status': i == 0 ? 'collecting' : 'upcoming',
          'createdAt': FieldValue.serverTimestamp(),
        }),
    ];
  }

  /// A member's contribution to the collecting [cycle]: the contribution
  /// `{cycleId}_{uid}` (`paid`, create-only: once per cycle and member), the
  /// posting `wallet or platform (gateway) -> tontine_{id}`
  /// (`tontine_contribution`) and `collectedAmount` += amount. The
  /// contribution that completes the pot also sets the cycle
  /// `payout_pending` and creates its payout `{cycleId}` (`pending_approval`),
  /// unless it is there already ([payoutExists]: the daily job made it, F29).
  /// F31, with a pot: one payout `{cycleId}_{uid}` of the pot per beneficiary
  /// of the cycle, except those in [existingPayouts] (their ids).
  static FinancePosting contribute({
    required Tontine t,
    required Map<String, dynamic> cycle,
    required String uid,
    required String walletId,
    required FinanceFunding funding,
    Map<String, dynamic>? fundingSource,
    bool payoutExists = false,
    Set<String> existingPayouts = const {},
    String? txId,
    String? reference,
  }) {
    final String cid = cycle['id'].toString();
    final int number = _int(cycle['number']);
    final int amount = t.contributionAmount;
    final int expected = _int(cycle['expectedAmount']);
    final bool completes = expected > 0 && _int(cycle['collectedAmount']) + amount >= expected;
    final String id = contributionId(cid, uid);
    final p = FinanceLedger.plan(
      type: 'tontine_contribution',
      currency: t.currency,
      // The wallet, or the pocket [walletId] names (F17); a gateway pays into the pot directly.
      from: funding.isWalletMoney ? walletId : FinanceLedger.platformId(t.currency),
      to: t.potAccountId,
      amount: amount,
      userIds: [uid],
      sourceKind: 'tontine_contributions',
      sourceId: id,
      createdBy: uid,
      funding: funding,
      description: t.name,
      txId: txId,
      reference: reference,
    );
    return FinancePosting(p.txId, p.reference, [
      FinanceWrite('tontine_contributions/$id', 'create', {
        'id': id,
        'tontineId': t.id,
        'cycleId': cid,
        'cycleNumber': number,
        'userId': uid,
        'amount': amount,
        'currency': t.currency,
        'status': 'paid',
        'reference': p.reference,
        'txId': p.txId,
        'funding': funding.kind,
        if (funding.isGateway) 'gateway': funding.toMap(),
        'fundingSource': ?fundingSource,
        'paidAt': FieldValue.serverTimestamp(),
        'createdAt': FieldValue.serverTimestamp(),
      }),
      ...p.writes,
      FinanceWrite('tontine_cycles/$cid', 'update', {
        'collectedAmount': FieldValue.increment(amount),
        if (completes) 'status': 'payout_pending',
        'lastTxId': p.txId,
        'updatedAt': FieldValue.serverTimestamp(),
      }),
      if (completes && t.hasPot)
        for (final b in beneficiariesOf(cycle))
          if (!existingPayouts.contains(potPayoutId(cid, b)))
            FinanceWrite('tontine_payouts/${potPayoutId(cid, b)}', 'create', {
              'id': potPayoutId(cid, b),
              'tontineId': t.id,
              'cycleId': cid,
              'cycleNumber': number,
              'beneficiaryUserId': b,
              'amount': t.potAmount,
              'currency': t.currency,
              'status': 'pending_approval',
              'createdAt': FieldValue.serverTimestamp(),
            }),
      if (completes && !t.hasPot && !payoutExists)
        FinanceWrite('tontine_payouts/${payoutId(cid)}', 'create', {
          'id': payoutId(cid),
          'tontineId': t.id,
          'cycleId': cid,
          'cycleNumber': number,
          'beneficiaryUserId': cycle['beneficiaryUserId'],
          'amount': expected,
          'currency': t.currency,
          'status': 'pending_approval',
          'createdAt': FieldValue.serverTimestamp(),
        }),
    ]);
  }

  /// An admin approves [payout]: the posting `tontine_{id} -> the
  /// beneficiary's wallet` (`tontine_payout`; the wallet is created when
  /// [walletExists] is false), with Spideli's commission at the tontine's own
  /// `commissionPercent` credited to `platform_{currency}` in the same posting
  /// (F21: the pot is debited what it collected), the payout `paid` with
  /// `amount` what the member received, its cycle `paid`, and the
  /// next cycle `collecting` with `currentCycle` + 1 — or, after the last
  /// cycle, the tontine `completed`.
  ///
  /// F31, with a pot: the pot is debited [Tontine.potAmount] (never what the
  /// cycle collected), and the cycle closes (paid, the next one opens) only
  /// with its last payout: [closesCycle] false leaves both as they are.
  static FinancePosting approvePayout({
    required Tontine t,
    required Map<String, dynamic> payout,
    required Map<String, dynamic>? nextCycle,
    required String approverUid,
    required String walletId,
    required bool walletExists,
    bool closesCycle = true,
    String? txId,
    String? reference,
  }) {
    final String pid = payout['id'].toString();
    final String cid = (payout['cycleId'] ?? pid).toString();
    final String beneficiary = payout['beneficiaryUserId'].toString();
    final int number = _int(payout['cycleNumber']);
    // Awaiting approval, the payout's amount is what the cycle collected (F31: the pot).
    final split = TontineCommission.split(t.hasPot ? t.potAmount : _int(payout['amount']), t.commissionPercent);
    final p = FinanceLedger.plan(
      type: 'tontine_payout',
      currency: t.currency,
      from: t.potAccountId,
      to: walletId,
      amount: split.paid,
      fee: split.commission,
      newAccounts: walletExists ? const {} : {walletId: FinanceLedger.walletFields(beneficiary, t.currency)},
      userIds: [beneficiary],
      sourceKind: 'tontine_payouts',
      sourceId: pid,
      createdBy: approverUid,
      description: t.name,
      txId: txId,
      reference: reference,
    );
    return FinancePosting(p.txId, p.reference, [
      ...p.writes,
      FinanceWrite('tontine_payouts/$pid', 'update', {
        'status': 'paid',
        'amount': split.paid,
        'grossAmount': split.gross,
        'commission': split.commission,
        'commissionPercent': t.commissionPercent,
        'txId': p.txId,
        'reference': p.reference,
        'approvedBy': approverUid,
        'approvedAt': FieldValue.serverTimestamp(),
        'paidAt': FieldValue.serverTimestamp(),
      }),
      if (closesCycle)
        FinanceWrite('tontine_cycles/$cid', 'update', {
          'status': 'paid',
          'paidAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        }),
      if (closesCycle && nextCycle != null) ...[
        FinanceWrite('tontine_cycles/${nextCycle['id']}', 'update', {
          'status': 'collecting',
          'updatedAt': FieldValue.serverTimestamp(),
        }),
        FinanceWrite('tontines/${t.id}', 'update', {
          'currentCycle': number + 1,
          if (nextCycle['dueDate'] != null) 'nextDueAt': nextCycle['dueDate'],
          'updatedAt': FieldValue.serverTimestamp(),
        }),
      ] else if (closesCycle)
        FinanceWrite('tontines/${t.id}', 'update', {
          'status': 'completed',
          'nextDueAt': FieldValue.delete(),
          'completedAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        }),
    ]);
  }

  /// An association administrator removes a member (`removed`). One who was an
  /// administrator ([admin]) stops being one in the same write (F23).
  static List<FinanceWrite> removeMember(String tontineId, String uid, {bool admin = false}) => [
        FinanceWrite('tontine_members/${memberId(tontineId, uid)}', 'update', {
          'status': 'removed',
          if (admin) 'role': 'member',
          'removedAt': FieldValue.serverTimestamp(),
        }),
        FinanceWrite('tontines/$tontineId', 'update', {
          'memberIds': FieldValue.arrayRemove([uid]),
          if (admin) 'adminIds': FieldValue.arrayRemove([uid]),
          'updatedAt': FieldValue.serverTimestamp(),
        }),
      ];

  /// The creator makes [uid] an administrator ([admin]) or removes that role
  /// (F23): `adminIds` and the member document's role, in one write.
  static List<FinanceWrite> setAdmin(String tontineId, String uid, bool admin) => [
        FinanceWrite('tontines/$tontineId', 'update', {
          'adminIds': admin ? FieldValue.arrayUnion([uid]) : FieldValue.arrayRemove([uid]),
          'updatedAt': FieldValue.serverTimestamp(),
        }),
        FinanceWrite('tontine_members/${memberId(tontineId, uid)}', 'update', {
          'role': admin ? 'admin' : 'member',
        }),
      ];

  /// The member pays their [penalty] (F23): the posting `member's wallet ->
  /// beneficiary's wallet` (`tontine_penalty`, all of it: no commission; the
  /// beneficiary's wallet is created when [beneficiaryWalletExists] is false)
  /// and the penalty `paid`. Nothing of the tontine itself moves (its pot,
  /// the cycle's collectedAmount, the payout). The posting has the spec's own
  /// shape: no `funding` and `createdBy: "user:{uid}"`.
  static FinancePosting payPenalty({
    required TontinePenalty penalty,
    required String walletId,
    required String beneficiaryWalletId,
    required bool beneficiaryWalletExists,
    String? txId,
    String? reference,
  }) {
    final p = FinanceLedger.plan(
      type: 'tontine_penalty',
      currency: penalty.currency,
      from: walletId,
      to: beneficiaryWalletId,
      amount: penalty.amount,
      newAccounts: beneficiaryWalletExists ? const {} : {beneficiaryWalletId: FinanceLedger.walletFields(penalty.beneficiaryUserId, penalty.currency)},
      userIds: [penalty.userId, penalty.beneficiaryUserId],
      sourceKind: 'tontine_penalties',
      sourceId: penalty.id,
      createdBy: 'user:${penalty.userId}',
      description: 'Tontine penalty: ${penalty.tontineName} #${penalty.cycleNumber}',
      txId: txId,
      reference: reference,
    );
    return FinancePosting(p.txId, p.reference, [
      for (final w in p.writes)
        w.path.startsWith('ledger_transactions/')
            ? FinanceWrite(w.path, w.op, {
                for (final e in w.data.entries)
                  if (e.key != 'funding') e.key: e.value,
                if (penalty.regionId.isNotEmpty) 'regionId': penalty.regionId,
              })
            : w,
      FinanceWrite('tontine_penalties/${penalty.id}', 'update', {
        'status': 'paid',
        'txId': p.txId,
        'reference': p.reference,
        'paidAt': FieldValue.serverTimestamp(),
      }),
    ]);
  }

  /// A dispute raised by an active member (`open`), for the admins.
  static List<FinanceWrite> dispute({
    required String disputeId,
    required String tontineId,
    required String uid,
    required String subject,
    required String description,
    String? againstUserId,
  }) =>
      [
        FinanceWrite('tontine_disputes/$disputeId', 'create', {
          'id': disputeId,
          'tontineId': tontineId,
          'raisedBy': uid,
          if (againstUserId != null && againstUserId.isNotEmpty) 'againstUserId': againstUserId,
          'subject': subject,
          'description': description,
          'status': 'open',
          'createdAt': FieldValue.serverTimestamp(),
        }),
      ];
}

/// Salary declared and confirmed for professional tontines (`member_salaries/{tontineId}_{uid}`).
class MemberSalary {
  final String tontineId;
  final String userId;
  final int monthlySalary;
  final String currency;
  final DateTime? declaredAt;
  final String? confirmedBy;
  final DateTime? confirmedAt;

  const MemberSalary({
    required this.tontineId,
    required this.userId,
    required this.monthlySalary,
    required this.currency,
    required this.declaredAt,
    this.confirmedBy,
    this.confirmedAt,
  });

  bool get isConfirmed => confirmedBy != null && confirmedAt != null;
  int get salaryCap => (monthlySalary / 3).floor();
  int get loanCap => salaryCap;

  static MemberSalary fromMap(Map<String, dynamic> m, DateTime? Function(dynamic) toDate) => MemberSalary(
        tontineId: m['tontineId']?.toString() ?? '',
        userId: m['userId']?.toString() ?? '',
        monthlySalary: _int(m['monthlySalary']),
        currency: m['currency']?.toString() ?? '',
        declaredAt: toDate(m['declaredAt']),
        confirmedBy: m['confirmedBy']?.toString(),
        confirmedAt: toDate(m['confirmedAt']),
      );
}

abstract final class SalaryWrites {
  static String salaryId(String tontineId, String uid) => '${tontineId}_$uid';

  static List<FinanceWrite> declare({
    required String tontineId,
    required String uid,
    required int monthlySalary,
    required String currency,
  }) =>
      [
        FinanceWrite('member_salaries/${salaryId(tontineId, uid)}', 'set', {
          'tontineId': tontineId,
          'userId': uid,
          'monthlySalary': monthlySalary,
          'currency': currency,
          'declaredAt': FieldValue.serverTimestamp(),
          'confirmedBy': null,
          'confirmedAt': null,
        }),
      ];

  static List<FinanceWrite> confirm({
    required String tontineId,
    required String uid,
    required String adminUid,
  }) =>
      [
        FinanceWrite('member_salaries/${salaryId(tontineId, uid)}', 'update', {
          'confirmedBy': adminUid,
          'confirmedAt': FieldValue.serverTimestamp(),
        }),
      ];
}

/// A member blacklisted in a tontine due to unpaid debt (`tontine_blacklist/{tontineId}_{uid}`).
class TontineBlacklistEntry {
  final String tontineId;
  final String userId;
  final String displayName;
  final String loanId;
  final DateTime? since;

  const TontineBlacklistEntry({
    required this.tontineId,
    required this.userId,
    required this.displayName,
    required this.loanId,
    required this.since,
  });

  static TontineBlacklistEntry fromMap(Map<String, dynamic> m, DateTime? Function(dynamic) toDate) => TontineBlacklistEntry(
        tontineId: m['tontineId']?.toString() ?? '',
        userId: m['userId']?.toString() ?? '',
        displayName: m['displayName']?.toString() ?? '',
        loanId: m['loanId']?.toString() ?? '',
        since: toDate(m['since']),
      );
}

